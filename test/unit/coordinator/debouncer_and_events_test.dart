import 'dart:async';

import 'package:dartalyzer/dartalyzer.dart';
import 'package:dartalyzer/src/coordinator/queue/debouncer.dart';
import 'package:test/test.dart';

void main() {
  group('Debouncer', () {
    test('coalesces burst events into a single callback', () async {
      final batches = <Set<String>>[];
      final completer = Completer<void>();

      final debouncer = Debouncer(
        duration: const Duration(milliseconds: 30),
        onDebounce: (paths) {
          batches.add(paths);
          if (!completer.isCompleted) completer.complete();
        },
      );

      debouncer.add('lib/a.dart');
      debouncer.addAll(['lib/b.dart', 'lib/a.dart']);
      await completer.future;

      expect(batches, hasLength(1));
      expect(batches.first, equals({'lib/a.dart', 'lib/b.dart'}));
    });

    test('flush triggers immediately and cancel suppresses pending batch', () {
      final batches = <Set<String>>[];
      final debouncer = Debouncer(
        duration: const Duration(seconds: 5),
        onDebounce: batches.add,
      );

      debouncer.add('lib/x.dart');
      debouncer.flush();
      expect(batches, hasLength(1));
      expect(batches.first, equals({'lib/x.dart'}));

      debouncer.add('lib/y.dart');
      debouncer.cancel();
      debouncer.flush();
      expect(batches, hasLength(1));
    });
  });

  group('ReactiveEvent sealed hierarchy & Coordinator result models', () {
    test('all ReactiveEvent subtypes serialize toJson and format toString', () {
      final ts = DateTime.utc(2026, 12, 6, 12, 0);
      final events = <ReactiveEvent>[
        FileChangeDetectedEvent(paths: ['lib/a.dart'], timestamp: ts),
        ReconciliationStartedEvent(pathHints: ['lib/a.dart'], timestamp: ts),
        IndexCommittedEvent(
          generationId: 'gen_1',
          updatedFiles: ['lib/a.dart'],
          deletedFiles: [],
          elapsed: const Duration(milliseconds: 12),
          timestamp: ts,
        ),
        ReconciliationFailedEvent(
          error: 'disk changed',
          elapsed: const Duration(milliseconds: 5),
          timestamp: ts,
        ),
      ];

      for (final ev in events) {
        final json = ev.toJson();
        expect(json['event'], isNotEmpty);
        expect(json['timestamp'], equals(ts.toIso8601String()));
        expect(ev.toString(), isNotEmpty);
      }
    });

    test(
      'IndexResult, ReconciliationResult, OrchestrationResult, CleanResult',
      () {
        final meta = SnapshotMetadata.ready(
          generationId: 'g_1',
          inputFingerprint: 'fp_1',
        );
        final recon = ReconciliationResult(
          isSuccess: true,
          updatedFiles: ['lib/a.dart'],
          metadata: meta,
          elapsed: const Duration(milliseconds: 15),
        );
        final idxResult = IndexResult.fromReconciliation(recon);
        expect(
          idxResult.operationKind,
          equals(IndexOperationKind.incrementalReconcile),
        );
        expect(idxResult.freshness, equals(Freshness.current));
        expect(idxResult.status, equals(ProcessingStatus.ready));
        expect(idxResult.toJson()['elapsed_ms'], equals(15));
        expect(idxResult.toString(), contains('incrementalReconcile'));
        expect(recon.toString(), contains('success: true'));

        const orch = OrchestrationResult(
          isSuccess: true,
          freshness: Freshness.current,
          completeness: Completeness.complete,
          updatedStages: ['analysis'],
          skippedStages: [],
          failedStages: [],
          elapsed: Duration(milliseconds: 20),
        );
        expect(orch.toString(), contains('OrchestrationResult'));

        const clean = CleanResult(
          cleanedIndex: true,
          cleanedDocs: false,
          removedPaths: ['.dart_tool/dartalyzer'],
        );
        expect(clean.toString(), contains('index: true'));
      },
    );
  });
}
