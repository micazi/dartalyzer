import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:dartalyzer/dartalyzer.dart';
import 'package:dartalyzer/src/engines/index_engine/database/database_connection_manager.dart';
import 'package:path/path.dart' as p;

import 'support/large_project_generator.dart';

Map<String, double> _summarizeMs(List<double> samples) {
  final sorted = [...samples]..sort();
  final minVal = sorted.first;
  final maxVal = sorted.last;
  final medianVal = sorted.length.isOdd
      ? sorted[sorted.length ~/ 2]
      : (sorted[sorted.length ~/ 2 - 1] + sorted[sorted.length ~/ 2]) / 2.0;
  final p95Index = math.min(
    sorted.length - 1,
    ((sorted.length - 1) * 0.95).ceil(),
  );
  final p95Val = sorted[p95Index];
  return {
    'min_ms': double.parse(minVal.toStringAsFixed(2)),
    'median_ms': double.parse(medianVal.toStringAsFixed(2)),
    'p95_ms': double.parse(p95Val.toStringAsFixed(2)),
    'max_ms': double.parse(maxVal.toStringAsFixed(2)),
  };
}

String? _argValue(List<String> args, String name) {
  for (var i = 0; i < args.length; i++) {
    if (args[i] == name && i + 1 < args.length) {
      return args[i + 1];
    }
    if (args[i].startsWith('$name=')) {
      return args[i].substring(name.length + 1);
    }
  }
  return null;
}

Future<void> main(List<String> args) async {
  final fileCount = int.tryParse(_argValue(args, '--files') ?? '') ?? 1000;
  final locPerFile =
      int.tryParse(_argValue(args, '--loc-per-file') ?? '') ?? 110;
  final iterations = int.tryParse(_argValue(args, '--iterations') ?? '') ?? 5;
  final budgetMs = int.tryParse(_argValue(args, '--budget-ms') ?? '') ?? 500;
  final isJson = args.contains('--json');
  final enforceBudget = args.contains('--enforce-budget');
  final keepTemp = args.contains('--keep-temp');

  final tempDir = Directory.systemTemp.createTempSync('dartalyzer_scale_100k_');
  DartalyzerCoordinator? coordinator;

  try {
    final genSw = Stopwatch()..start();
    final info = LargeProjectGenerator.generate(
      rootPath: tempDir.path,
      fileCount: fileCount,
      locPerFile: locPerFile,
    );
    genSw.stop();

    coordinator = await DartalyzerCoordinator.open(info.rootPath);

    // 1. Cold index build
    final coldSw = Stopwatch()..start();
    final coldResult = await coordinator.index();
    coldSw.stop();
    if (!coldResult.isSuccess) {
      throw StateError('Cold index failed: ${coldResult.errorMessage}');
    }

    final dbFile = File(
      DatabaseConnectionManager.resolveDatabasePath(info.rootPath),
    );
    final dbSizeBytes = dbFile.lengthSync();
    final dbSizeMb = double.parse(
      (dbSizeBytes / (1024 * 1024)).toStringAsFixed(2),
    );

    final index = await coordinator.openIndex();
    late final IndexStatistics stats;
    late final double findByNameAvgMs;
    late final double searchLexicalAvgMs;
    late final double getCallersAvgMs;
    try {
      stats = await index.getStatistics();

      // Warm-up queries
      await index.findByName('TargetService');
      await index.searchLexical('TargetService');
      final computeScoreSyms = await index.findByName('computeScore');
      final computeScoreId = computeScoreSyms.first.id;
      await index.getCallers(computeScoreId);

      const qIters = 20;
      final findSw = Stopwatch()..start();
      for (var i = 0; i < qIters; i++) {
        await index.findByName('TargetService');
      }
      findSw.stop();
      findByNameAvgMs = double.parse(
        ((findSw.elapsedMicroseconds / qIters) / 1000.0).toStringAsFixed(3),
      );

      final ftsSw = Stopwatch()..start();
      for (var i = 0; i < qIters; i++) {
        await index.searchLexical('TargetService');
      }
      ftsSw.stop();
      searchLexicalAvgMs = double.parse(
        ((ftsSw.elapsedMicroseconds / qIters) / 1000.0).toStringAsFixed(3),
      );

      final callersSw = Stopwatch()..start();
      for (var i = 0; i < qIters; i++) {
        await index.getCallers(computeScoreId);
      }
      callersSw.stop();
      getCallersAvgMs = double.parse(
        ((callersSw.elapsedMicroseconds / qIters) / 1000.0).toStringAsFixed(3),
      );
    } finally {
      await index.close();
    }

    // 2. Warm no-op reconcile
    final noopSw = Stopwatch()..start();
    final noopResult = await coordinator.reconcile();
    noopSw.stop();
    if (!noopResult.isSuccess) {
      throw StateError('No-op reconcile failed: ${noopResult.errorMessage}');
    }
    final noopMs = double.parse(
      (noopSw.elapsedMicroseconds / 1000.0).toStringAsFixed(2),
    );

    // 3. Local-body incremental reconcile WITH pathHints
    final localFile = File(p.join(info.rootPath, info.localEditRelativePath));
    final localWithHintsSamples = <double>[];
    for (var i = 0; i < iterations; i++) {
      localFile.writeAsStringSync(
        LargeProjectGenerator.buildEditedEntityBody(
          originalContent: localFile.readAsStringSync(),
          iteration: i + 1,
        ),
      );
      final sw = Stopwatch()..start();
      final res = await coordinator.reconcile(
        pathHints: [info.localEditRelativePath],
      );
      sw.stop();
      if (!res.isSuccess ||
          !res.updatedFiles.contains(info.localEditRelativePath)) {
        throw StateError(
          'Local hinted reconcile failed on iter $i: ${res.errorMessage}',
        );
      }
      localWithHintsSamples.add(sw.elapsedMicroseconds / 1000.0);
    }

    // 4. Local-body incremental reconcile WITHOUT pathHints (full-scan)
    final localFullScanSamples = <double>[];
    for (var i = 0; i < iterations; i++) {
      localFile.writeAsStringSync(
        LargeProjectGenerator.buildEditedEntityBody(
          originalContent: localFile.readAsStringSync(),
          iteration: i + 100,
        ),
      );
      final sw = Stopwatch()..start();
      final res = await coordinator.reconcile();
      sw.stop();
      if (!res.isSuccess ||
          !res.updatedFiles.contains(info.localEditRelativePath)) {
        throw StateError(
          'Local full-scan reconcile failed on iter $i: ${res.errorMessage}',
        );
      }
      localFullScanSamples.add(sw.elapsedMicroseconds / 1000.0);
    }

    // 5. Public-signature incremental reconcile (DependentScope)
    final targetFile = File(
      p.join(info.rootPath, info.dependentTargetRelativePath),
    );
    final dependentSamples = <double>[];
    var lastDependentUpdatedCount = 0;
    for (var i = 0; i < iterations; i++) {
      targetFile.writeAsStringSync(
        LargeProjectGenerator.buildTargetServiceWithSignatureEdit(
          iteration: i + 1,
          locPerFile: locPerFile,
        ),
      );
      final sw = Stopwatch()..start();
      final res = await coordinator.reconcile(
        pathHints: [info.dependentTargetRelativePath],
      );
      sw.stop();
      if (!res.isSuccess ||
          !res.updatedFiles.contains(info.dependentTargetRelativePath)) {
        throw StateError(
          'Dependent reconcile failed on iter $i: ${res.errorMessage}',
        );
      }
      lastDependentUpdatedCount = res.updatedFiles.length;
      dependentSamples.add(sw.elapsedMicroseconds / 1000.0);
    }

    final localWithHintsStats = _summarizeMs(localWithHintsSamples);
    final localFullScanStats = _summarizeMs(localFullScanSamples);
    final dependentStats = _summarizeMs(dependentSamples);

    final budgetPassed =
        localWithHintsStats['median_ms']! < budgetMs &&
        dependentStats['median_ms']! < budgetMs;

    final payload = {
      'project': {
        'root_path': info.rootPath,
        'files': info.fileCount,
        'total_lines': info.totalLines,
        'generation_ms': genSw.elapsedMilliseconds,
      },
      'cold_index': {
        'elapsed_ms': coldSw.elapsedMilliseconds,
        'db_size_bytes': dbSizeBytes,
        'db_size_mb': dbSizeMb,
        'stats': {
          'files': stats.fileCount,
          'symbols': stats.symbolCount,
          'relationships': stats.relationshipCount,
          'diagnostics': stats.diagnosticCount,
        },
      },
      'warm_queries': {
        'find_by_name_avg_ms': findByNameAvgMs,
        'search_lexical_avg_ms': searchLexicalAvgMs,
        'get_callers_avg_ms': getCallersAvgMs,
      },
      'reconcile': {
        'budget_ms': budgetMs,
        'noop_ms': noopMs,
        'local_with_hints': localWithHintsStats,
        'local_full_scan': localFullScanStats,
        'dependent_signature': {
          ...dependentStats,
          'updated_files_count': lastDependentUpdatedCount,
        },
        'budget_passed': budgetPassed,
      },
    };

    if (isJson) {
      stdout.writeln(const JsonEncoder.withIndent('  ').convert(payload));
    } else {
      stdout.writeln('=== Dartalyzer 100k+ LOC Scale Benchmark ===');
      stdout.writeln(
        'Project: ${info.fileCount} files, ${info.totalLines} LOC '
        '(generated in ${genSw.elapsedMilliseconds} ms)',
      );
      stdout.writeln(
        'Cold Index: ${coldSw.elapsedMilliseconds} ms | DB: $dbSizeMb MB | '
        'Symbols: ${stats.symbolCount} | Relationships: ${stats.relationshipCount} | '
        'Diagnostics: ${stats.diagnosticCount}',
      );
      stdout.writeln(
        'Warm Queries (avg): findByName=$findByNameAvgMs ms, '
        'searchLexical=$searchLexicalAvgMs ms, getCallers=$getCallersAvgMs ms',
      );
      stdout.writeln('No-op Reconcile: $noopMs ms');
      stdout.writeln('Local Reconcile (with pathHints): $localWithHintsStats');
      stdout.writeln('Local Reconcile (full-scan):      $localFullScanStats');
      stdout.writeln(
        'Dependent Reconcile ($lastDependentUpdatedCount files): '
        '$dependentStats',
      );
      stdout.writeln(
        'Budget (< $budgetMs ms): ${budgetPassed ? "PASSED" : "FAILED"}',
      );
    }

    if (enforceBudget && !budgetPassed) {
      exitCode = 1;
    }
  } finally {
    await coordinator?.close();
    if (!keepTemp && tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  }
}
