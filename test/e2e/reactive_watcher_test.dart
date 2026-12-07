import 'dart:async';
import 'dart:io';

import 'package:dartalyzer/dartalyzer.dart';
import 'package:dartalyzer/src/coordinator/queue/debouncer.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('Engine 5 — Reactive Watcher & Event Streaming', () {
    test(
      'Debouncer: coalesces multiple rapid burst events into single batch',
      () async {
        final dispatched = <Set<String>>[];
        final debouncer = Debouncer(
          duration: const Duration(milliseconds: 60),
          onDebounce: dispatched.add,
        );

        debouncer.add('lib/a.dart');
        debouncer.add('lib/b.dart');
        debouncer.add('lib/c.dart');

        // Before timer fires, should be empty
        expect(dispatched, isEmpty);

        // Wait for debouncer to fire
        await Future<void>.delayed(const Duration(milliseconds: 100));

        expect(dispatched.length, equals(1));
        expect(
          dispatched.first,
          containsAll(['lib/a.dart', 'lib/b.dart', 'lib/c.dart']),
        );
      },
    );

    test('Debouncer: flush triggers pending paths immediately', () {
      final dispatched = <Set<String>>[];
      final debouncer = Debouncer(
        duration: const Duration(seconds: 10),
        onDebounce: dispatched.add,
      );

      debouncer.add('lib/flush_test.dart');
      expect(dispatched, isEmpty);

      debouncer.flush();
      expect(dispatched.length, equals(1));
      expect(dispatched.first, contains('lib/flush_test.dart'));
    });

    test('Debouncer: cancel clears pending paths and cancels timer', () async {
      final dispatched = <Set<String>>[];
      final debouncer = Debouncer(
        duration: const Duration(milliseconds: 60),
        onDebounce: dispatched.add,
      );

      debouncer.add('lib/cancel.dart');
      debouncer.cancel();

      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(dispatched, isEmpty);
    });

    test(
      'coordinator.watch: live background file watcher triggers reconciliation',
      () async {
        final tempDir = Directory.systemTemp.createTempSync(
          'dartalyzer_watch_test_',
        );
        final rootPath = tempDir.path;

        try {
          // Setup pubspec.yaml
          File(p.join(rootPath, 'pubspec.yaml')).writeAsStringSync('''
name: watch_test
environment:
  sdk: ">=3.0.0 <4.0.0"
''');

          // Setup lib/live.dart
          final libDir = Directory(p.join(rootPath, 'lib'))..createSync();
          final liveFile = File(p.join(libDir.path, 'live.dart'))
            ..writeAsStringSync('''
class LiveService {
  void ping() => print('pong');
}
''');

          final coordinator = await DartalyzerCoordinator.open(rootPath);
          await coordinator.buildIndex();

          // Start watcher with short 50ms debouncing for fast testing
          final session = await coordinator.watch(
            debounceDuration: const Duration(milliseconds: 50),
          );

          final receivedEvents = <ReactiveEvent>[];
          final eventSub = session.events.listen(receivedEvents.add);

          // Allow watcher subsystem to attach
          await Future<void>.delayed(const Duration(milliseconds: 100));

          // Modify live.dart
          liveFile.writeAsStringSync('''
class LiveService {
  void ping() => print('pong 2');
  void extra() => print('extra');
}
''');

          // Wait for watcher event, debounce, and reconciliation to complete
          final commitCompleter = Completer<IndexCommittedEvent>();
          session.events.listen((event) {
            if (event is IndexCommittedEvent && !commitCompleter.isCompleted) {
              commitCompleter.complete(event);
            }
          });

          final commitEvent = await commitCompleter.future.timeout(
            const Duration(seconds: 10),
          );

          expect(commitEvent, isNotNull);
          expect(commitEvent.updatedFiles, contains('lib/live.dart'));

          // Verify index in SQLite now contains the newly added method
          final index = await coordinator.openIndex();
          final symbols = await index.findSymbols(
            const SymbolQuery(name: 'extra'),
          );
          expect(symbols, isNotEmpty);

          // Verify event sequence: change detected -> started -> committed
          expect(
            receivedEvents.any((e) => e is FileChangeDetectedEvent),
            isTrue,
          );
          expect(
            receivedEvents.any((e) => e is ReconciliationStartedEvent),
            isTrue,
          );
          expect(receivedEvents.any((e) => e is IndexCommittedEvent), isTrue);

          await eventSub.cancel();
          await session.close();
          expect(session.isClosed, isTrue);
        } finally {
          try {
            tempDir.deleteSync(recursive: true);
          } catch (_) {}
        }
      },
    );
  });
}
