import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:dartalyzer/dartalyzer.dart';
import 'package:dartalyzer/src/cli/dartalyzer_cli.dart';
import 'package:path/path.dart' as p;

/// Represents summary statistics for a set of timing samples (in microseconds).
class BenchmarkMetric {
  final String name;
  final List<int> samplesUs;

  BenchmarkMetric(this.name, this.samplesUs);

  int get count => samplesUs.length;
  double get minMs => samplesUs.reduce(min) / 1000.0;
  double get maxMs => samplesUs.reduce(max) / 1000.0;
  double get meanMs => (samplesUs.reduce((a, b) => a + b) / count) / 1000.0;

  double get medianMs {
    final sorted = List<int>.from(samplesUs)..sort();
    final mid = sorted.length ~/ 2;
    if (sorted.length.isOdd) {
      return sorted[mid] / 1000.0;
    }
    return ((sorted[mid - 1] + sorted[mid]) / 2.0) / 1000.0;
  }

  double get stdDevMs {
    if (count <= 1) return 0.0;
    final avg = meanMs;
    final sumSquares = samplesUs
        .map((s) => pow((s / 1000.0) - avg, 2))
        .reduce((a, b) => a + b);
    return sqrt(sumSquares / (count - 1));
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    'count': count,
    'mean_ms': double.parse(meanMs.toStringAsFixed(3)),
    'median_ms': double.parse(medianMs.toStringAsFixed(3)),
    'min_ms': double.parse(minMs.toStringAsFixed(3)),
    'max_ms': double.parse(maxMs.toStringAsFixed(3)),
    'std_dev_ms': double.parse(stdDevMs.toStringAsFixed(3)),
  };
}

/// Visitor used for on-demand syntactic analysis in the direct file access test.
class _AstDirectFinder extends RecursiveAstVisitor<void> {
  final String targetSymbol;
  int declarationsFound = 0;
  int invocationsFound = 0;

  _AstDirectFinder(this.targetSymbol);

  @override
  void visitClassDeclaration(ClassDeclaration node) {
    final name =
        node.declaredFragment?.element.name ?? node.namePart.toSource();
    if (name == targetSymbol) declarationsFound++;
    super.visitClassDeclaration(node);
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    final name = node.name.lexeme;
    if (name == targetSymbol) declarationsFound++;
    super.visitMethodDeclaration(node);
  }

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    final name = node.name.lexeme;
    if (name == targetSymbol) declarationsFound++;
    super.visitFunctionDeclaration(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (node.methodName.name == targetSymbol) invocationsFound++;
    super.visitMethodInvocation(node);
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    final typeName = node.constructorName.type.toSource();
    if (typeName.contains(targetSymbol)) invocationsFound++;
    super.visitInstanceCreationExpression(node);
  }
}

/// In-memory stdout mock to silently capture CLI execution in benchmark.
class _SilentStdout implements Stdout {
  @override
  Encoding encoding = utf8;
  @override
  void write(Object? object) {}
  @override
  void writeln([Object? object = '']) {}
  @override
  void writeAll(Iterable objects, [String separator = '']) {}
  @override
  void writeCharCode(int charCode) {}
  @override
  void add(List<int> data) {}
  @override
  void addError(Object error, [StackTrace? stackTrace]) {}
  @override
  Future addStream(Stream<List<int>> stream) async {
    await for (final _ in stream) {}
  }

  @override
  Future flush() async {}
  @override
  Future close() async {}
  @override
  Future get done => Future.value();
  @override
  bool get hasTerminal => false;
  @override
  IOSink get nonBlocking => this;
  @override
  bool get supportsAnsiEscapes => false;
  @override
  int get terminalColumns => 80;
  @override
  int get terminalLines => 25;
  @override
  String get lineTerminator => '\n';
  @override
  set lineTerminator(String _) {}
}

void main(List<String> args) async {
  final targetProject = args.isNotEmpty ? args.first : Directory.current.path;
  print('================================================================');
  print('   DARTALYZER PERFORMANCE RACE: DIRECT FILE ACCESS vs. CLI INDEX');
  print('   Target: $targetProject');
  print('================================================================\n');

  final benchmark = CliVsDirectBenchmark(targetProject);
  final report = await benchmark.run();

  print(report.toConsoleTable());

  final jsonOut = File(
    p.join(targetProject, '.dart_tool', 'dartalyzer_benchmark_results.json'),
  );
  jsonOut.parent.createSync(recursive: true);
  jsonOut.writeAsStringSync(
    const JsonEncoder.withIndent('  ').convert(report.toJson()),
  );
  print('\nDetailed JSON results written to: ${jsonOut.path}');
}

class BenchmarkReport {
  final String targetProject;
  final int fileCount;
  final int totalBytes;
  final List<BenchmarkMetric> directMetrics;
  final List<BenchmarkMetric> indexedMetrics;
  final List<BenchmarkMetric> cliSubprocessMetrics;
  final Map<String, dynamic> amortization;

  BenchmarkReport({
    required this.targetProject,
    required this.fileCount,
    required this.totalBytes,
    required this.directMetrics,
    required this.indexedMetrics,
    required this.cliSubprocessMetrics,
    required this.amortization,
  });

  Map<String, dynamic> toJson() => {
    'target_project': targetProject,
    'file_count': fileCount,
    'total_bytes': totalBytes,
    'direct_file_access': directMetrics.map((m) => m.toJson()).toList(),
    'indexed_access_in_process': indexedMetrics.map((m) => m.toJson()).toList(),
    'cli_subprocess': cliSubprocessMetrics.map((m) => m.toJson()).toList(),
    'amortization': amortization,
  };

  String toConsoleTable() {
    final buffer = StringBuffer();
    buffer.writeln('Codebase Statistics:');
    buffer.writeln('  Source Files: $fileCount .dart files');
    buffer.writeln(
      '  Source Size:  ${(totalBytes / 1024).toStringAsFixed(1)} KB\n',
    );

    void printTable(String title, List<BenchmarkMetric> metrics) {
      buffer.writeln('─── $title ───');
      buffer.writeln(
        '${'Operation'.padRight(42)} | ${'Mean (ms)'.padLeft(10)} | ${'Median (ms)'.padLeft(12)} | ${'Min (ms)'.padLeft(9)} | ${'Max (ms)'.padLeft(9)}',
      );
      buffer.writeln(
        '${''.padRight(42, '─')}─┼─${''.padRight(10, '─')}─┼─${''.padRight(12, '─')}─┼─${''.padRight(9, '─')}─┼─${''.padRight(9, '─')}',
      );
      for (final m in metrics) {
        buffer.writeln(
          '${m.name.padRight(42)} | ${m.meanMs.toStringAsFixed(3).padLeft(10)} | ${m.medianMs.toStringAsFixed(3).padLeft(12)} | ${m.minMs.toStringAsFixed(3).padLeft(9)} | ${m.maxMs.toStringAsFixed(3).padLeft(9)}',
        );
      }
      buffer.writeln();
    }

    printTable('1. Direct File Access (No Index)', directMetrics);
    printTable(
      '2. Index-Based Access (In-Process Coordinator / Index)',
      indexedMetrics,
    );
    printTable(
      '3. CLI Subprocess Access (`dart run bin/dartalyzer.dart`)',
      cliSubprocessMetrics,
    );

    buffer.writeln('─── 4. Amortization & Break-Even Analysis ───');
    final breakEvenExact = amortization['break_even_exact_queries'];
    final breakEvenFts = amortization['break_even_fts_queries'];
    buffer.writeln(
      'Upfront Indexing Cost:         ${amortization['indexing_cost_ms']} ms',
    );
    buffer.writeln(
      'Direct AST Symbol Lookup:      ${amortization['direct_ast_symbol_lookup_ms']} ms / query',
    );
    buffer.writeln(
      'Index Symbol Lookup:           ${amortization['index_symbol_lookup_ms']} ms / query',
    );
    buffer.writeln('Break-Even (Symbol Lookup):    $breakEvenExact queries');
    buffer.writeln(
      'Direct Text Regex Grep:        ${amortization['direct_regex_search_ms']} ms / query',
    );
    buffer.writeln(
      'Index FTS5 Lexical Search:     ${amortization['index_fts_search_ms']} ms / query',
    );
    buffer.writeln('Break-Even (Lexical Search):   $breakEvenFts queries');
    buffer.writeln(
      'Speedup Factor (Warm Query):   ${amortization['speedup_factor']}x faster',
    );

    return buffer.toString();
  }
}

class CliVsDirectBenchmark {
  final String projectPath;
  static const int iterations = 10;
  static const int warmups = 3;

  static const List<String> searchTerms = [
    'DartalyzerCoordinator',
    'SymbolId',
    'FTS5',
    'reconcile',
    'DartedCommand',
  ];

  static const List<String> symbolNames = [
    'DartalyzerCoordinator',
    'DartalyzerIndex',
    'SymbolId',
    'DartedCommand',
    'CliTestHarness',
  ];

  CliVsDirectBenchmark(this.projectPath);

  Future<BenchmarkReport> run() async {
    print('Stage 1: Discovering project files...');
    final files = _discoverDartFiles();
    final totalBytes = files.fold<int>(0, (sum, f) => sum + f.lengthSync());
    print(
      'Discovered ${files.length} Dart files totaling ${(totalBytes / 1024).toStringAsFixed(1)} KB.\n',
    );

    print('Stage 2: Benchmarking Direct File Access (No Index)...');
    final directMetrics = await _benchmarkDirectAccess(files);

    print('Stage 3: Benchmarking Index-Based Access (In-Process)...');
    final indexedMetrics = await _benchmarkIndexedAccess();

    print('Stage 4: Benchmarking CLI Subprocess Access...');
    final cliSubprocessMetrics = await _benchmarkCliSubprocess();

    print('Stage 5: Calculating Amortization Break-Even...');
    final amortization = _computeAmortization(directMetrics, indexedMetrics);

    return BenchmarkReport(
      targetProject: projectPath,
      fileCount: files.length,
      totalBytes: totalBytes,
      directMetrics: directMetrics,
      indexedMetrics: indexedMetrics,
      cliSubprocessMetrics: cliSubprocessMetrics,
      amortization: amortization,
    );
  }

  List<File> _discoverDartFiles() {
    final root = Directory(projectPath);
    final dartFiles = <File>[];
    for (final entity in root.listSync(recursive: true, followLinks: false)) {
      if (entity is! File) continue;
      final path = entity.path;
      if (!path.endsWith('.dart')) continue;
      // Skip hidden and build directories
      if (path.contains('/.') || path.contains(r'\.')) {
        if (!path.contains('/.dartalyzer/')) continue;
      }
      dartFiles.add(entity);
    }
    return dartFiles;
  }

  Future<List<BenchmarkMetric>> _benchmarkDirectAccess(List<File> files) async {
    final fileDiscoverySamples = <int>[];
    final fileReadSamples = <int>[];
    final regexSearchSamples = <int>[];
    final astParseSamples = <int>[];
    final astSymbolSearchSamples = <int>[];

    // Warm-up
    for (var i = 0; i < warmups; i++) {
      _discoverDartFiles();
      for (final f in files) {
        f.readAsStringSync();
      }
    }

    for (var i = 0; i < iterations; i++) {
      // 1. File discovery
      final swDiscovery = Stopwatch()..start();
      final discovered = _discoverDartFiles();
      swDiscovery.stop();
      fileDiscoverySamples.add(swDiscovery.elapsedMicroseconds);

      // 2. File read (read all files to memory)
      final contents = <String, String>{};
      final swRead = Stopwatch()..start();
      for (final f in discovered) {
        contents[f.path] = f.readAsStringSync();
      }
      swRead.stop();
      fileReadSamples.add(swRead.elapsedMicroseconds);

      // 3. Regex/substring search across all files
      final swRegex = Stopwatch()..start();
      var hits = 0;
      for (final term in searchTerms) {
        final regex = RegExp(RegExp.escape(term));
        for (final text in contents.values) {
          hits += regex.allMatches(text).length;
        }
      }
      swRegex.stop();
      if (hits < 0) print(hits);
      // Average per search term
      regexSearchSamples.add(swRegex.elapsedMicroseconds ~/ searchTerms.length);

      // 4. On-demand AST Parse of all files
      final swAst = Stopwatch()..start();
      final units = <CompilationUnit>[];
      for (final entry in contents.entries) {
        try {
          final res = parseString(
            content: entry.value,
            path: entry.key,
            throwIfDiagnostics: false,
          );
          units.add(res.unit);
        } catch (_) {}
      }
      swAst.stop();
      astParseSamples.add(swAst.elapsedMicroseconds);

      // 5. On-demand AST Symbol & Call Search
      final swAstSearch = Stopwatch()..start();
      var foundSymbols = 0;
      for (final sym in symbolNames) {
        final finder = _AstDirectFinder(sym);
        for (final unit in units) {
          unit.accept(finder);
        }
        foundSymbols += finder.declarationsFound + finder.invocationsFound;
      }
      swAstSearch.stop();
      if (foundSymbols < 0) print(foundSymbols);
      // Combined AST parse + search cost per symbol lookup
      final totalPerSymbol =
          (swAst.elapsedMicroseconds + swAstSearch.elapsedMicroseconds) ~/
          symbolNames.length;
      astSymbolSearchSamples.add(totalPerSymbol);
    }

    return [
      BenchmarkMetric(
        'Direct: File Discovery (listSync)',
        fileDiscoverySamples,
      ),
      BenchmarkMetric(
        'Direct: Full File Reading (readAsString)',
        fileReadSamples,
      ),
      BenchmarkMetric('Direct: Text Regex Grep (per term)', regexSearchSamples),
      BenchmarkMetric('Direct: Full AST Parse (all files)', astParseSamples),
      BenchmarkMetric(
        'Direct: AST Symbol Search (parse + traverse)',
        astSymbolSearchSamples,
      ),
    ];
  }

  Future<List<BenchmarkMetric>> _benchmarkIndexedAccess() async {
    final indexingSamples = <int>[];
    final coordinatorOpenSamples = <int>[];
    final symbolLookupSamples = <int>[];
    final ftsSearchSamples = <int>[];
    final relationshipSamples = <int>[];
    final statsSamples = <int>[];

    // Measure cold indexing time
    for (var i = 0; i < 5; i++) {
      final coordinator = await DartalyzerCoordinator.open(projectPath);
      final sw = Stopwatch()..start();
      await coordinator.index(force: true);
      sw.stop();
      indexingSamples.add(sw.elapsedMicroseconds);
      await coordinator.close();
    }

    // Measure query performance on warm index
    final coordinator = await DartalyzerCoordinator.open(projectPath);
    final index = await coordinator.openIndex();

    // Warm-up queries
    for (var i = 0; i < warmups; i++) {
      for (final s in symbolNames) {
        await index.findByName(s);
      }
      for (final t in searchTerms) {
        await index.searchLexical(t, limit: 10);
      }
    }

    for (var i = 0; i < iterations; i++) {
      // 1. Coordinator open / index connect
      final swOpen = Stopwatch()..start();
      final tempCoord = await DartalyzerCoordinator.open(projectPath);
      final tempIndex = await tempCoord.openIndex();
      await tempIndex.close();
      await tempCoord.close();
      swOpen.stop();
      coordinatorOpenSamples.add(swOpen.elapsedMicroseconds);

      // 2. Exact symbol lookup by name
      final swSym = Stopwatch()..start();
      for (final s in symbolNames) {
        await index.findByName(s);
      }
      swSym.stop();
      symbolLookupSamples.add(swSym.elapsedMicroseconds ~/ symbolNames.length);

      // 3. FTS5 lexical BM25 search
      final swFts = Stopwatch()..start();
      for (final t in searchTerms) {
        await index.searchLexical(t, limit: 10);
      }
      swFts.stop();
      ftsSearchSamples.add(swFts.elapsedMicroseconds ~/ searchTerms.length);

      // 4. Relationship traversal (callers, callees, hierarchy)
      final swRel = Stopwatch()..start();
      for (final s in symbolNames) {
        final matches = await index.findByName(s);
        for (final m in matches) {
          await index.getCallers(m.id);
          await index.getCallees(m.id);
          await index.getSuperclass(m.id);
          await index.getSubclasses(m.id);
          await index.getImplementations(m.id);
        }
      }
      swRel.stop();
      relationshipSamples.add(swRel.elapsedMicroseconds ~/ symbolNames.length);

      // 5. Index statistics
      final swStats = Stopwatch()..start();
      await index.getStatistics();
      swStats.stop();
      statsSamples.add(swStats.elapsedMicroseconds);
    }

    await index.close();
    await coordinator.close();

    return [
      BenchmarkMetric(
        'Index: Cold Indexing (`coordinator.index`)',
        indexingSamples,
      ),
      BenchmarkMetric(
        'Index: Connection Open (`openIndex`)',
        coordinatorOpenSamples,
      ),
      BenchmarkMetric(
        'Index: Symbol Lookup (`findByName`)',
        symbolLookupSamples,
      ),
      BenchmarkMetric('Index: FTS5 Lexical Search (BM25)', ftsSearchSamples),
      BenchmarkMetric(
        'Index: Relationship Traversal (callers/callees)',
        relationshipSamples,
      ),
      BenchmarkMetric(
        'Index: Stats Inspection (`getStatistics`)',
        statsSamples,
      ),
    ];
  }

  Future<List<BenchmarkMetric>> _benchmarkCliSubprocess() async {
    final cliHelpSamples = <int>[];
    final cliQuerySearchSamples = <int>[];
    final cliQuerySymbolSamples = <int>[];
    final cliInProcessSearchSamples = <int>[];

    // 1. In-Process CLI execution (DartalyzerCli.execute)
    final silent = _SilentStdout();
    for (var i = 0; i < iterations; i++) {
      final swInProc = Stopwatch()..start();
      await IOOverrides.runZoned(
        () => DartalyzerCli.execute([
          'query',
          'search',
          'Coordinator',
          '-p',
          projectPath,
          '-j',
        ]),
        stdout: () => silent,
        stderr: () => silent,
      );
      swInProc.stop();
      cliInProcessSearchSamples.add(swInProc.elapsedMicroseconds);
    }

    // 2. Subprocess execution (dart run bin/dartalyzer.dart ...)
    // Run 3 iterations for subprocess to avoid excessive latency
    for (var i = 0; i < 3; i++) {
      // --help
      final swHelp = Stopwatch()..start();
      await Process.run(Platform.resolvedExecutable, [
        'run',
        'bin/dartalyzer.dart',
        '--help',
      ]);
      swHelp.stop();
      cliHelpSamples.add(swHelp.elapsedMicroseconds);

      // query search
      final swSearch = Stopwatch()..start();
      await Process.run(Platform.resolvedExecutable, [
        'run',
        'bin/dartalyzer.dart',
        'query',
        'search',
        'Coordinator',
        '-p',
        projectPath,
        '-j',
      ]);
      swSearch.stop();
      cliQuerySearchSamples.add(swSearch.elapsedMicroseconds);

      // query symbol
      final swSymbol = Stopwatch()..start();
      await Process.run(Platform.resolvedExecutable, [
        'run',
        'bin/dartalyzer.dart',
        'query',
        'symbol',
        'DartalyzerCoordinator',
        '-p',
        projectPath,
        '-j',
      ]);
      swSymbol.stop();
      cliQuerySymbolSamples.add(swSymbol.elapsedMicroseconds);
    }

    return [
      BenchmarkMetric(
        'CLI (In-Process): `query search -j`',
        cliInProcessSearchSamples,
      ),
      BenchmarkMetric(
        'CLI (Subprocess): Entrypoint `--help` (VM startup)',
        cliHelpSamples,
      ),
      BenchmarkMetric(
        'CLI (Subprocess): `query search -j`',
        cliQuerySearchSamples,
      ),
      BenchmarkMetric(
        'CLI (Subprocess): `query symbol -j`',
        cliQuerySymbolSamples,
      ),
    ];
  }

  Map<String, dynamic> _computeAmortization(
    List<BenchmarkMetric> direct,
    List<BenchmarkMetric> indexed,
  ) {
    final indexingMetric = indexed.firstWhere(
      (m) => m.name.contains('Cold Indexing'),
    );
    final directAstMetric = direct.firstWhere(
      (m) => m.name.contains('AST Symbol Search'),
    );
    final indexSymMetric = indexed.firstWhere(
      (m) => m.name.contains('Symbol Lookup'),
    );

    final directRegexMetric = direct.firstWhere(
      (m) => m.name.contains('Text Regex Grep'),
    );
    final indexFtsMetric = indexed.firstWhere(
      (m) => m.name.contains('FTS5 Lexical Search'),
    );

    final indexingCostMs = indexingMetric.meanMs;
    final directAstMs = directAstMetric.meanMs;
    final indexSymMs = indexSymMetric.meanMs;

    final directRegexMs = directRegexMetric.meanMs;
    final indexFtsMs = indexFtsMetric.meanMs;

    // Break-even queries for semantic symbol search:
    // N * directAstMs = indexingCostMs + N * indexSymMs
    // N = indexingCostMs / (directAstMs - indexSymMs)
    final diffAst = max(0.001, directAstMs - indexSymMs);
    final breakEvenExact = (indexingCostMs / diffAst).ceil();

    final diffRegex = max(0.001, directRegexMs - indexFtsMs);
    final breakEvenFts = (indexingCostMs / diffRegex).ceil();

    final speedupFactor = indexSymMs > 0
        ? (directAstMs / indexSymMs).toStringAsFixed(1)
        : '∞';

    return {
      'indexing_cost_ms': double.parse(indexingCostMs.toStringAsFixed(2)),
      'direct_ast_symbol_lookup_ms': double.parse(
        directAstMs.toStringAsFixed(3),
      ),
      'index_symbol_lookup_ms': double.parse(indexSymMs.toStringAsFixed(3)),
      'break_even_exact_queries': breakEvenExact,
      'direct_regex_search_ms': double.parse(directRegexMs.toStringAsFixed(3)),
      'index_fts_search_ms': double.parse(indexFtsMs.toStringAsFixed(3)),
      'break_even_fts_queries': breakEvenFts,
      'speedup_factor': speedupFactor,
    };
  }
}
