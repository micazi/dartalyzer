import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dartalyzer/dartalyzer.dart';
import 'package:path/path.dart' as p;

import 'support/large_project_generator.dart';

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

double _median(List<double> values) {
  final sorted = [...values]..sort();
  if (sorted.isEmpty) return 0.0;
  return sorted.length.isOdd
      ? sorted[sorted.length ~/ 2]
      : (sorted[sorted.length ~/ 2 - 1] + sorted[sorted.length ~/ 2]) / 2.0;
}

double _bytesToMb(int bytes) =>
    double.parse((bytes / (1024 * 1024)).toStringAsFixed(2));

Future<void> main(List<String> args) async {
  final fileCount = int.tryParse(_argValue(args, '--files') ?? '') ?? 100;
  final locPerFile =
      int.tryParse(_argValue(args, '--loc-per-file') ?? '') ?? 60;
  final durationSeconds =
      int.tryParse(_argValue(args, '--duration-seconds') ?? '') ?? 30;
  final editIntervalMs =
      int.tryParse(_argValue(args, '--edit-interval-ms') ?? '') ?? 250;
  final warmupCycles =
      int.tryParse(_argValue(args, '--warmup-cycles') ?? '') ?? 10;
  final maxPostWarmupGrowthMb =
      double.tryParse(_argValue(args, '--max-post-warmup-growth-mb') ?? '') ??
      64.0;
  final isJson = args.contains('--json');
  final enforceBudget = args.contains('--enforce-budget');

  final tempDir = Directory.systemTemp.createTempSync('dartalyzer_watch_mem_');
  DartalyzerCoordinator? coordinator;
  ReactiveSession? session;
  StreamSubscription<ReactiveEvent>? eventSub;

  try {
    final info = LargeProjectGenerator.generate(
      rootPath: tempDir.path,
      fileCount: fileCount,
      locPerFile: locPerFile,
      moduleCount: 10,
    );

    coordinator = await DartalyzerCoordinator.open(info.rootPath);
    final buildRes = await coordinator.index();
    if (!buildRes.isSuccess) {
      throw StateError('Initial index failed: ${buildRes.errorMessage}');
    }

    final initialRssMb = _bytesToMb(ProcessInfo.currentRss);
    session = await coordinator.watch(
      debounceDuration: const Duration(milliseconds: 50),
    );

    var commitWaiter = Completer<void>();
    eventSub = session.events.listen((event) {
      if (event is IndexCommittedEvent && !commitWaiter.isCompleted) {
        commitWaiter.complete();
      } else if (event is ReconciliationFailedEvent &&
          !commitWaiter.isCompleted) {
        commitWaiter.completeError(StateError(event.error));
      }
    });

    final totalSw = Stopwatch()..start();
    final minCycles = warmupCycles + 15;
    final rssSamplesMb = <double>[];
    var cycle = 0;

    while (totalSw.elapsed.inSeconds < durationSeconds || cycle < minCycles) {
      final relPath =
          info.editablePoolRelativePaths[cycle %
              info.editablePoolRelativePaths.length];
      final targetFile = File(p.join(info.rootPath, relPath));

      commitWaiter = Completer<void>();
      targetFile.writeAsStringSync(
        LargeProjectGenerator.buildEditedEntityBody(
          originalContent: targetFile.readAsStringSync(),
          iteration: cycle + 1,
        ),
      );

      await commitWaiter.future.timeout(
        const Duration(seconds: 15),
        onTimeout: () {
          throw TimeoutException(
            'Timed out waiting for IndexCommittedEvent on cycle $cycle ($relPath)',
          );
        },
      );

      cycle++;
      rssSamplesMb.add(_bytesToMb(ProcessInfo.currentRss));

      if (editIntervalMs > 0) {
        await Future<void>.delayed(Duration(milliseconds: editIntervalMs));
      }
    }
    totalSw.stop();

    final postWarmup = rssSamplesMb.length > warmupCycles
        ? rssSamplesMb.sublist(warmupCycles)
        : rssSamplesMb;
    final firstWindowCount = postWarmup.length >= 5 ? 5 : postWarmup.length;
    final lastWindowCount = postWarmup.length >= 5 ? 5 : postWarmup.length;

    final warmupBaselineRssMb = double.parse(
      _median(postWarmup.take(firstWindowCount).toList()).toStringAsFixed(2),
    );
    final finalRssMb = double.parse(
      _median(
        postWarmup.skip(postWarmup.length - lastWindowCount).toList(),
      ).toStringAsFixed(2),
    );
    final peakRssMb = _bytesToMb(ProcessInfo.maxRss);
    final postWarmupDeltaMb = double.parse(
      (finalRssMb - warmupBaselineRssMb).toStringAsFixed(2),
    );
    final measuredCyclesPostWarmup = postWarmup.length;
    final growthPerCycleKb = measuredCyclesPostWarmup > 0
        ? double.parse(
            ((postWarmupDeltaMb * 1024) / measuredCyclesPostWarmup)
                .toStringAsFixed(2),
          )
        : 0.0;

    final budgetPassed = postWarmupDeltaMb <= maxPostWarmupGrowthMb;

    final payload = {
      'project': {'files': info.fileCount, 'total_lines': info.totalLines},
      'session': {
        'elapsed_seconds': double.parse(
          (totalSw.elapsedMilliseconds / 1000.0).toStringAsFixed(2),
        ),
        'total_cycles': cycle,
        'warmup_cycles': warmupCycles,
        'edit_interval_ms': editIntervalMs,
      },
      'memory_mb': {
        'initial_rss_mb': initialRssMb,
        'warmup_baseline_rss_mb': warmupBaselineRssMb,
        'final_rss_mb': finalRssMb,
        'peak_rss_mb': peakRssMb,
        'post_warmup_delta_mb': postWarmupDeltaMb,
        'growth_per_cycle_kb': growthPerCycleKb,
        'max_allowed_growth_mb': maxPostWarmupGrowthMb,
      },
      'budget_passed': budgetPassed,
    };

    if (isJson) {
      stdout.writeln(const JsonEncoder.withIndent('  ').convert(payload));
    } else {
      stdout.writeln('=== Dartalyzer Sustained Watch Memory Profiler ===');
      stdout.writeln(
        'Project: ${info.fileCount} files, ${info.totalLines} LOC | '
        'Cycles: $cycle in ${(totalSw.elapsedMilliseconds / 1000.0).toStringAsFixed(1)}s',
      );
      stdout.writeln(
        'RSS (MB): initial=$initialRssMb, warmup_median=$warmupBaselineRssMb, '
        'final_median=$finalRssMb, peak=$peakRssMb',
      );
      stdout.writeln(
        'Post-Warmup Delta: $postWarmupDeltaMb MB ($growthPerCycleKb KB/cycle) | '
        'Budget (<= $maxPostWarmupGrowthMb MB): '
        '${budgetPassed ? "PASSED" : "FAILED"}',
      );
    }

    if (enforceBudget && !budgetPassed) {
      exitCode = 1;
    }
  } finally {
    await eventSub?.cancel();
    await session?.close();
    await coordinator?.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  }
}
