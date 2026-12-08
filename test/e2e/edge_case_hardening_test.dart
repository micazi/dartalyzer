import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dartalyzer/dartalyzer.dart';
import 'package:dartalyzer/src/coordinator/lock/writer_lock.dart';
import 'package:dartalyzer/src/engines/index_engine/database/database_connection_manager.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../test_helpers/cli_test_harness.dart';

Future<({Process process, Future<void> Function() release})> _spawnLockHolder(
  String lockFilePath,
) async {
  final scriptDir = Directory.systemTemp.createTempSync('cli_lock_holder_');
  final scriptFile = File(p.join(scriptDir.path, 'hold_lock.dart'))
    ..writeAsStringSync('''
import 'dart:io';

Future<void> main(List<String> args) async {
  final file = File(args[0]);
  file.parent.createSync(recursive: true);
  final raf = file.openSync(mode: FileMode.append);
  raf.lockSync(FileLock.exclusive);
  stdout.writeln('LOCKED');
  await stdout.flush();
  await stdin.drain<void>();
  raf.unlockSync();
  raf.closeSync();
}
''');

  final process = await Process.start(Platform.resolvedExecutable, [
    scriptFile.path,
    lockFilePath,
  ]);
  final ready = Completer<void>();
  process.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen(
    (line) {
      if (line.trim() == 'LOCKED' && !ready.isCompleted) {
        ready.complete();
      }
    },
  );

  await ready.future.timeout(const Duration(seconds: 10));

  Future<void> release() async {
    try {
      await process.stdin.close();
      await process.exitCode.timeout(const Duration(seconds: 5));
    } catch (_) {
      process.kill(ProcessSignal.sigkill);
      await process.exitCode;
    } finally {
      if (scriptDir.existsSync()) {
        scriptDir.deleteSync(recursive: true);
      }
    }
  }

  return (process: process, release: release);
}

void main() {
  group('Phase 9.1 — Edge-Case Hardening', () {
    test(
      'corrupt index.db surfaces IndexCorruptException and recovers via clean() + index()',
      () async {
        final tempDir = Directory.systemTemp.createTempSync('edge_corrupt_db_');
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        File(p.join(tempDir.path, 'pubspec.yaml')).writeAsStringSync('''
name: corrupt_recovery_pkg
environment:
  sdk: "^3.13.4"
''');
        Directory(p.join(tempDir.path, 'lib')).createSync(recursive: true);
        File(p.join(tempDir.path, 'lib', 'app.dart')).writeAsStringSync('''
class RecoverableService {
  void run() {}
}
''');

        final coordinator = await DartalyzerCoordinator.initialize(
          tempDir.path,
        );
        addTearDown(() => coordinator.close());
        await coordinator.index();

        final dbPath = DatabaseConnectionManager.resolveDatabasePath(
          tempDir.path,
        );
        File(dbPath).writeAsBytesSync(List<int>.generate(128, (i) => i ^ 0xaa));

        await expectLater(
          () => coordinator.openIndex(),
          throwsA(isA<IndexCorruptException>()),
        );

        final status = await coordinator.status();
        expect(status.indexStatus.status, equals(ProcessingStatus.failed));

        final cleanRes = await coordinator.clean();
        expect(cleanRes.cleanedIndex, isTrue);

        final rebuilt = await coordinator.index();
        expect(rebuilt.isSuccess, isTrue);

        final recoveredStatus = await coordinator.status();
        expect(recoveredStatus.isReady, isTrue);
      },
    );

    test('spaces and non-ASCII Unicode paths work end-to-end', () async {
      final baseDir = Directory.systemTemp.createTempSync('edge_unicode_');
      addTearDown(() {
        if (baseDir.existsSync()) {
          baseDir.deleteSync(recursive: true);
        }
      });

      final projectDir = Directory(p.join(baseDir.path, 'my project café'))
        ..createSync(recursive: true);
      File(p.join(projectDir.path, 'pubspec.yaml')).writeAsStringSync('''
name: unicode_pkg
environment:
  sdk: "^3.13.4"
''');
      Directory(p.join(projectDir.path, 'lib')).createSync(recursive: true);
      final dartFile = File(p.join(projectDir.path, 'lib', 'héllo world.dart'))
        ..writeAsStringSync('''
class CafeService {
  String serve() => 'espresso';
}
''');

      final coordinator = await DartalyzerCoordinator.initialize(
        projectDir.path,
      );
      addTearDown(() => coordinator.close());

      final buildRes = await coordinator.index();
      expect(buildRes.isSuccess, isTrue);

      final idx1 = await coordinator.openIndex();
      final hits1 = await idx1.searchLexical('CafeService');
      await idx1.close();
      expect(hits1, isNotEmpty);

      dartFile.writeAsStringSync('''
class CafeService {
  String serve() => 'latte';
  String brew() => 'filter';
}
''');

      final reconRes = await coordinator.reconcile(
        pathHints: ['lib/héllo world.dart'],
      );
      expect(reconRes.isSuccess, isTrue);

      final idx2 = await coordinator.openIndex();
      final hits2 = await idx2.searchLexical('brew');
      await idx2.close();
      expect(hits2, isNotEmpty);

      final cleanRes = await coordinator.clean();
      expect(cleanRes.cleanedIndex, isTrue);
    });

    test(
      'deleted-file reconciliation removes symbols and diagnostics cleanly',
      () async {
        final tempDir = Directory.systemTemp.createTempSync(
          'edge_deleted_file_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        File(p.join(tempDir.path, 'pubspec.yaml')).writeAsStringSync('''
name: delete_pkg
environment:
  sdk: "^3.13.4"
''');
        Directory(p.join(tempDir.path, 'lib')).createSync(recursive: true);
        File(p.join(tempDir.path, 'lib', 'keep.dart')).writeAsStringSync('''
class KeepMe {
  int value() => 1;
}
''');
        final doomed = File(p.join(tempDir.path, 'lib', 'doomed.dart'))
          ..writeAsStringSync('''
class DoomedType {
  int broken() => "not_an_int";
}
''');

        final coordinator = await DartalyzerCoordinator.initialize(
          tempDir.path,
        );
        addTearDown(() => coordinator.close());

        await coordinator.index();
        final idx1 = await coordinator.openIndex();
        expect(await idx1.searchLexical('DoomedType'), isNotEmpty);
        expect(await idx1.getDiagnostics(), isNotEmpty);
        await idx1.close();

        doomed.deleteSync();
        final reconRes = await coordinator.reconcile();
        expect(reconRes.isSuccess, isTrue);
        expect(reconRes.deletedFiles, contains('lib/doomed.dart'));

        final idx2 = await coordinator.openIndex();
        expect(await idx2.searchLexical('DoomedType'), isEmpty);
        expect(await idx2.searchLexical('KeepMe'), isNotEmpty);
        expect(await idx2.getDiagnostics(), isEmpty);
        await idx2.close();
      },
    );

    test(
      'CLI clean --json and index --force --json fail cleanly under writer.lock contention',
      () async {
        final tempDir = Directory.systemTemp.createTempSync('edge_cli_lock_');
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        File(p.join(tempDir.path, 'pubspec.yaml')).writeAsStringSync('''
name: cli_lock_pkg
environment:
  sdk: "^3.13.4"
''');
        Directory(p.join(tempDir.path, 'lib')).createSync(recursive: true);
        File(
          p.join(tempDir.path, 'lib', 'main.dart'),
        ).writeAsStringSync('void main() {}');

        final initIdx = await CliTestHarness.run([
          'index',
          '-p',
          tempDir.path,
          '--json',
        ]);
        expect(initIdx.exitCode, equals(0));

        final dbFile = File(
          DatabaseConnectionManager.resolveDatabasePath(tempDir.path),
        );
        expect(dbFile.existsSync(), isTrue);

        final holder = await _spawnLockHolder(
          WriterLock.resolveLockPath(tempDir.path),
        );
        addTearDown(() => holder.release());

        final cleanRes = await CliTestHarness.run([
          'clean',
          '-p',
          tempDir.path,
          '--json',
        ]);
        expect(cleanRes.exitCode, isNonZero);
        expect(cleanRes.jsonMap['cleaned'], isFalse);
        expect(cleanRes.jsonMap['error'].toString(), contains('locked'));
        expect(dbFile.existsSync(), isTrue);

        final indexRes = await CliTestHarness.run([
          'index',
          '--force',
          '-p',
          tempDir.path,
          '--json',
        ]);
        expect(indexRes.exitCode, isNonZero);
        expect(indexRes.jsonMap['index_failed'], isTrue);
        expect(indexRes.jsonMap['error'].toString(), contains('locked'));
      },
    );
  });
}
