import 'dart:async';
import 'dart:io';

import 'package:dartalyzer/dartalyzer.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../../benchmark/support/large_project_generator.dart';

void main() {
  group('Scale & Watch Memory Smoke Tests', () {
    test(
      '100-file synthetic project indexes and reconciles well under 500 ms',
      () async {
        final tempDir = Directory.systemTemp.createTempSync(
          'dartalyzer_scale_smoke_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        final info = LargeProjectGenerator.generate(
          rootPath: tempDir.path,
          fileCount: 100,
          locPerFile: 100,
          moduleCount: 10,
        );
        expect(info.fileCount, equals(100));
        expect(info.totalLines, greaterThanOrEqualTo(9000));

        final coordinator = await DartalyzerCoordinator.open(info.rootPath);
        addTearDown(() => coordinator.close());

        final coldRes = await coordinator.index();
        expect(coldRes.isSuccess, isTrue);

        final index = await coordinator.openIndex();
        try {
          final sw = Stopwatch()..start();
          final found = await index.findByName('TargetService');
          sw.stop();
          expect(found, isNotEmpty);
          expect(sw.elapsedMicroseconds / 1000.0, lessThan(5.0));
        } finally {
          await index.close();
        }

        // Local-body incremental edit
        final localFile = File(
          p.join(info.rootPath, info.localEditRelativePath),
        );
        localFile.writeAsStringSync(
          LargeProjectGenerator.buildEditedEntityBody(
            originalContent: localFile.readAsStringSync(),
            iteration: 1,
          ),
        );
        final localSw = Stopwatch()..start();
        final localRes = await coordinator.reconcile(
          pathHints: [info.localEditRelativePath],
        );
        localSw.stop();
        expect(localRes.isSuccess, isTrue);
        expect(localRes.updatedFiles, contains(info.localEditRelativePath));
        expect(localSw.elapsedMilliseconds, lessThan(500));

        // Dependent-signature edit
        final targetFile = File(
          p.join(info.rootPath, info.dependentTargetRelativePath),
        );
        targetFile.writeAsStringSync(
          LargeProjectGenerator.buildTargetServiceWithSignatureEdit(
            iteration: 1,
            locPerFile: 100,
          ),
        );
        final depSw = Stopwatch()..start();
        final depRes = await coordinator.reconcile(
          pathHints: [info.dependentTargetRelativePath],
        );
        depSw.stop();
        expect(depRes.isSuccess, isTrue);
        expect(depRes.updatedFiles, contains(info.dependentTargetRelativePath));
        expect(depSw.elapsedMilliseconds, lessThan(500));
      },
    );

    test(
      'continuous watch() loop commits 15 edit-reconcile cycles cleanly',
      () async {
        final tempDir = Directory.systemTemp.createTempSync(
          'dartalyzer_watch_smoke_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        final info = LargeProjectGenerator.generate(
          rootPath: tempDir.path,
          fileCount: 25,
          locPerFile: 50,
          moduleCount: 5,
        );

        final coordinator = await DartalyzerCoordinator.open(info.rootPath);
        addTearDown(() => coordinator.close());

        final buildRes = await coordinator.index();
        expect(buildRes.isSuccess, isTrue);

        final session = await coordinator.watch(
          debounceDuration: const Duration(milliseconds: 40),
        );
        addTearDown(() => session.close());

        var commitWaiter = Completer<IndexCommittedEvent>();
        final sub = session.events.listen((event) {
          if (event is IndexCommittedEvent && !commitWaiter.isCompleted) {
            commitWaiter.complete(event);
          } else if (event is ReconciliationFailedEvent &&
              !commitWaiter.isCompleted) {
            commitWaiter.completeError(StateError(event.error));
          }
        });
        addTearDown(() => sub.cancel());

        for (var cycle = 0; cycle < 15; cycle++) {
          final relPath =
              info.editablePoolRelativePaths[cycle %
                  info.editablePoolRelativePaths.length];
          final file = File(p.join(info.rootPath, relPath));

          commitWaiter = Completer<IndexCommittedEvent>();
          file.writeAsStringSync(
            LargeProjectGenerator.buildEditedEntityBody(
              originalContent: file.readAsStringSync(),
              iteration: cycle + 1,
            ),
          );

          final committed = await commitWaiter.future.timeout(
            const Duration(seconds: 15),
          );
          expect(committed.updatedFiles, contains(relPath));
        }

        expect(ProcessInfo.currentRss, greaterThan(0));
        await session.close();
        expect(session.isClosed, isTrue);
      },
    );
  });
}
