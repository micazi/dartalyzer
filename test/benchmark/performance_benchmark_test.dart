import 'dart:io';

import 'package:dartalyzer/dartalyzer.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('Performance Benchmark Test Suite — Latency Budgets & Amortization', () {
    late Directory tempDir;
    late String rootPath;
    late DartalyzerCoordinator coordinator;

    setUpAll(() async {
      tempDir = Directory.systemTemp.createTempSync(
        'dartalyzer_perf_benchmark_test_',
      );
      rootPath = tempDir.path;

      // Create a small multi-file Dart project fixture
      File(p.join(rootPath, 'pubspec.yaml')).writeAsStringSync('''
name: perf_benchmark_sample
description: A benchmark test fixture for Dartalyzer.
version: 1.0.0
environment:
  sdk: ">=3.0.0 <4.0.0"
''');

      final libDir = Directory(p.join(rootPath, 'lib'))..createSync();
      File(p.join(libDir.path, 'math_service.dart')).writeAsStringSync('''
/// Mathematical utilities and calculator service.
class MathService {
  final double scale;
  MathService({this.scale = 1.0});

  double multiply(double a, double b) => a * b * scale;
  double divide(double a, double b) => a / (b * scale);
  double add(double a, double b) => (a + b) * scale;
}
''');

      File(p.join(libDir.path, 'app_controller.dart')).writeAsStringSync('''
import 'math_service.dart';

class AppController {
  final MathService service;
  AppController(this.service);

  double computeResult(double x, double y) {
    final step1 = service.add(x, y);
    final step2 = service.multiply(step1, 2.0);
    return step2;
  }
}
''');

      coordinator = await DartalyzerCoordinator.open(rootPath);
      await coordinator.index();
    });

    tearDownAll(() async {
      await coordinator.close();
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    });

    test(
      '1. SQLite symbol lookup latency is under 1.0 ms budget (warm)',
      () async {
        final index = await coordinator.openIndex();
        try {
          // Warm-up query
          await index.findByName('MathService');

          final stopwatch = Stopwatch()..start();
          const iterations = 50;
          for (var i = 0; i < iterations; i++) {
            final results = await index.findByName('MathService');
            expect(results, isNotEmpty);
          }
          stopwatch.stop();

          final avgMicros = stopwatch.elapsedMicroseconds / iterations;
          final avgMs = avgMicros / 1000.0;

          // Warm lookup must execute in < 1.0 ms (typically ~0.04 ms)
          expect(
            avgMs,
            lessThan(1.0),
            reason:
                'Average symbol lookup latency ($avgMs ms) exceeded 1.0 ms budget',
          );
        } finally {
          await index.close();
        }
      },
    );

    test('2. FTS5 BM25 lexical search latency is under 5.0 ms budget', () async {
      final index = await coordinator.openIndex();
      try {
        // Warm-up query
        await index.searchLexical('multiply');

        final stopwatch = Stopwatch()..start();
        const iterations = 20;
        for (var i = 0; i < iterations; i++) {
          final hits = await index.searchLexical('multiply');
          expect(hits, isNotEmpty);
        }
        stopwatch.stop();

        final avgMs = (stopwatch.elapsedMicroseconds / iterations) / 1000.0;

        // FTS5 BM25 search must execute in < 5.0 ms (typically ~0.25 ms)
        expect(
          avgMs,
          lessThan(5.0),
          reason:
              'Average FTS5 search latency ($avgMs ms) exceeded 5.0 ms budget',
        );
      } finally {
        await index.close();
      }
    });

    test(
      '3. Relationship graph traversal latency is under 2.0 ms budget',
      () async {
        final index = await coordinator.openIndex();
        try {
          final multiplySymbols = await index.findByName('multiply');
          expect(multiplySymbols, isNotEmpty);
          final multiplyId = multiplySymbols.first.id;

          // Warm-up
          await index.getCallers(multiplyId);

          final stopwatch = Stopwatch()..start();
          const iterations = 20;
          for (var i = 0; i < iterations; i++) {
            final callers = await index.getCallers(multiplyId);
            expect(callers, isNotEmpty);
          }
          stopwatch.stop();

          final avgMs = (stopwatch.elapsedMicroseconds / iterations) / 1000.0;

          // Inbound caller traversal must execute in < 2.0 ms (typically ~0.15 ms)
          expect(
            avgMs,
            lessThan(2.0),
            reason:
                'Average caller traversal latency ($avgMs ms) exceeded 2.0 ms budget',
          );
        } finally {
          await index.close();
        }
      },
    );

    test(
      '4. Clean incremental reconciliation on unchanged project is under 50 ms (warm)',
      () async {
        // Warm-up clean reconciliation
        await coordinator.reconcile();

        final stopwatch = Stopwatch()..start();
        const iterations = 5;
        for (var i = 0; i < iterations; i++) {
          final result = await coordinator.reconcile();
          expect(result.isSuccess, isTrue);
          expect(result.updatedFiles, isEmpty);
        }
        stopwatch.stop();

        final avgMs = (stopwatch.elapsedMicroseconds / iterations) / 1000.0;

        expect(
          avgMs,
          lessThan(50.0),
          reason:
              'Average clean reconciliation took $avgMs ms; budget is 50.0 ms',
        );
      },
    );

    test(
      '5. Incremental reconciliation on modified file is under 150 ms',
      () async {
        // Modify file with internal change
        final mathFile = File(p.join(rootPath, 'lib', 'math_service.dart'));
        mathFile.writeAsStringSync('''
class MathService {
  final double scale;
  MathService({this.scale = 1.0});

  double multiply(double a, double b) => a * b * scale;
  double divide(double a, double b) => a / (b * scale);
  double add(double a, double b) => (a + b) * scale;
  double subtract(double a, double b) => (a - b) * scale;
}
''');

        final stopwatch = Stopwatch()..start();
        final result = await coordinator.reconcile();
        stopwatch.stop();

        expect(result.isSuccess, isTrue);
        expect(result.updatedFiles, contains('lib/math_service.dart'));
        final elapsedMs = stopwatch.elapsedMilliseconds;

        expect(
          elapsedMs,
          lessThan(150),
          reason:
              'Single-file reconciliation took $elapsedMs ms; budget is 150 ms',
        );
      },
    );
  });
}
