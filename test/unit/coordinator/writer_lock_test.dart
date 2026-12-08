import 'dart:io';

import 'package:dartalyzer/src/coordinator/lock/writer_lock.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('dartalyzer_writer_lock_');
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('WriterLock', () {
    test('resolveLockPath points to .dart_tool/dartalyzer/writer.lock', () {
      final expected = p.normalize(
        p.join(tempDir.path, '.dart_tool', 'dartalyzer', 'writer.lock'),
      );
      expect(WriterLock.resolveLockPath(tempDir.path), equals(expected));
    });

    test('runExclusive executes action and releases lock on error', () async {
      final result = await WriterLock.runExclusive(tempDir.path, () async {
        expect(
          File(WriterLock.resolveLockPath(tempDir.path)).existsSync(),
          isTrue,
        );
        return 42;
      });
      expect(result, equals(42));

      await expectLater(
        () => WriterLock.runExclusive(tempDir.path, () async {
          throw StateError('boom');
        }),
        throwsStateError,
      );

      // Subsequent acquisition succeeds after exception
      final afterError = await WriterLock.runExclusive(
        tempDir.path,
        () async => 'ok',
      );
      expect(afterError, equals('ok'));
    });

    test(
      'cleanLockedDirectory returns false when index directory is absent',
      () async {
        final cleaned = await WriterLock.cleanLockedDirectory(tempDir.path);
        expect(cleaned, isFalse);
      },
    );

    test(
      'cleanLockedDirectory removes sibling artifacts, lockfile, and empty directory',
      () async {
        final indexDir = Directory(
          p.join(tempDir.path, '.dart_tool', 'dartalyzer'),
        )..createSync(recursive: true);
        File(p.join(indexDir.path, 'index.db')).writeAsStringSync('db');
        File(p.join(indexDir.path, 'index.db-wal')).writeAsStringSync('wal');

        final cleaned = await WriterLock.cleanLockedDirectory(tempDir.path);
        expect(cleaned, isTrue);
        expect(indexDir.existsSync(), isFalse);
      },
    );
  });
}
