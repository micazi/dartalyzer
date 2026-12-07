import 'dart:io';

import 'package:dartalyzer/dartalyzer.dart';
import 'package:dartalyzer/src/engines/shared/helpers/file_fingerprint_helper.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('dartalyzer_policy_unit_');
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('DefaultFilePolicy', () {
    test('includes Dart files outside excluded directories', () {
      const policy = DefaultFilePolicy(additionalExclusions: {'vendor'});
      expect(policy.shouldInclude('lib/app.dart'), isTrue);
      expect(policy.shouldInclude('test/app_test.dart'), isTrue);
      expect(policy.shouldInclude('lib/app.txt'), isFalse);
      expect(policy.shouldInclude('.dart_tool/generated.dart'), isFalse);
      expect(policy.shouldInclude('build/output.dart'), isFalse);
      expect(policy.shouldInclude('android/app.dart'), isFalse);
      expect(policy.shouldInclude('ios/Runner.dart'), isFalse);
      expect(policy.shouldInclude('vendor/third_party.dart'), isFalse);
    });

    test('shouldTraverseDirectory skips hidden and excluded dirs', () {
      const policy = DefaultFilePolicy(additionalExclusions: {'ignored_dir'});
      expect(policy.shouldTraverseDirectory('.'), isTrue);
      expect(policy.shouldTraverseDirectory('lib'), isTrue);
      expect(policy.shouldTraverseDirectory('lib/src'), isTrue);
      expect(policy.shouldTraverseDirectory('.git'), isFalse);
      expect(policy.shouldTraverseDirectory('.dart_tool'), isFalse);
      expect(policy.shouldTraverseDirectory('build'), isFalse);
      expect(policy.shouldTraverseDirectory('ignored_dir'), isFalse);
    });
  });

  group('GeneratedFileClassifier', () {
    test('identifies all default generated suffixes and custom suffixes', () {
      const defaults = GeneratedFileClassifier.defaults();
      const suffixes = [
        '.g.dart',
        '.freezed.dart',
        '.gr.dart',
        '.gm.dart',
        '.gen.dart',
        '.config.dart',
        '.chopper.dart',
        '.mapper.dart',
        '.mocks.dart',
        '.pb.dart',
        '.pbjson.dart',
        '.pbserver.dart',
        '.pbenum.dart',
      ];

      for (final suffix in suffixes) {
        expect(defaults.isGenerated('lib/model$suffix'), isTrue);
      }
      expect(defaults.isGenerated('lib/model.dart'), isFalse);

      final custom = GeneratedFileClassifier(
        additionalSuffixes: ['.routes.dart'],
      );
      expect(custom.isGenerated('lib/app.routes.dart'), isTrue);
      expect(custom.isGenerated('lib/app.g.dart'), isTrue);
      expect(custom.isGenerated('lib/app.dart'), isFalse);
    });
  });

  group('PathHelper', () {
    test('normalizes relative and absolute paths inside projectRoot', () {
      final root = tempDir.path;
      expect(PathHelper.toProjectRelative('.', projectRoot: root), equals('.'));
      expect(
        PathHelper.toProjectRelative('lib/src/../app.dart', projectRoot: root),
        equals('lib/app.dart'),
      );
      expect(
        PathHelper.toProjectRelative(
          p.join(root, 'lib', 'main.dart'),
          projectRoot: root,
        ),
        equals('lib/main.dart'),
      );
      expect(
        PathHelper.toProjectAbsolute('lib/main.dart', projectRoot: root),
        equals(p.normalize(p.join(p.absolute(root), 'lib', 'main.dart'))),
      );
      expect(
        PathHelper.toProjectAbsolute('.', projectRoot: root),
        equals(p.normalize(p.absolute(root))),
      );
    });

    test('throws ArgumentError when path escapes projectRoot', () {
      final root = tempDir.path;
      expect(
        () =>
            PathHelper.toProjectRelative('../outside.dart', projectRoot: root),
        throwsArgumentError,
      );
      expect(
        () =>
            PathHelper.toProjectAbsolute('../outside.dart', projectRoot: root),
        throwsArgumentError,
      );
      expect(
        () => PathHelper.toProjectRelative(
          '${root}_other/lib/a.dart',
          projectRoot: root,
        ),
        throwsArgumentError,
      );
    });

    test('handles trailing slashes, spaces, and non-ASCII segments', () {
      final rootWithSlash = '${tempDir.path}/';
      expect(
        PathHelper.toProjectRelative(
          'lib/my folder/café.dart',
          projectRoot: rootWithSlash,
        ),
        equals('lib/my folder/café.dart'),
      );
      expect(
        PathHelper.toProjectAbsolute(
          'lib/my folder/café.dart',
          projectRoot: rootWithSlash,
        ),
        equals(
          p.normalize(
            p.join(p.absolute(tempDir.path), 'lib', 'my folder', 'café.dart'),
          ),
        ),
      );
    });
  });

  group('FileFingerprintHelper', () {
    test('computeHash and computeStringHash are deterministic', () {
      final file = File(p.join(tempDir.path, 'sample.dart'))
        ..writeAsStringSync('void main() {}');
      final missing = File(p.join(tempDir.path, 'missing.dart'));

      final hash1 = FileFingerprintHelper.computeHash(file);
      final hash2 = FileFingerprintHelper.computeHash(file);
      expect(hash1, hasLength(64));
      expect(hash1, equals(hash2));
      expect(FileFingerprintHelper.computeHash(missing), isEmpty);
      expect(
        FileFingerprintHelper.computeStringHash('abc'),
        equals(FileFingerprintHelper.computeStringHash('abc')),
      );
    });

    test('computeProjectFingerprint detects file additions and edits', () {
      File(p.join(tempDir.path, 'pubspec.yaml')).writeAsStringSync('name: p');
      final libFile = File(p.join(tempDir.path, 'lib', 'a.dart'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('int a = 1;');

      final sf = ProjectSourceFile(
        relativePath: 'lib/a.dart',
        absolutePath: libFile.path,
        rootKind: SourceRootKind.library,
        isGenerated: false,
      );
      final missingSf = ProjectSourceFile(
        relativePath: 'lib/missing.dart',
        absolutePath: p.join(tempDir.path, 'lib', 'missing.dart'),
        rootKind: SourceRootKind.library,
        isGenerated: false,
      );

      final fp1 = FileFingerprintHelper.computeProjectFingerprint(
        projectRoot: tempDir.path,
        sourceFiles: [sf],
      );
      final fp2 = FileFingerprintHelper.computeProjectFingerprint(
        projectRoot: tempDir.path,
        sourceFiles: [sf, missingSf],
      );
      expect(fp1, isNot(equals(fp2)));
    });

    test('computeDelta identifies added, modified, and deleted files', () {
      final db = sqlite3.openInMemory();
      addTearDown(db.close);
      db.execute('''
        CREATE TABLE files (
          path TEXT PRIMARY KEY,
          absolute_path TEXT NOT NULL,
          root_kind TEXT NOT NULL,
          is_generated INTEGER NOT NULL,
          content_hash TEXT,
          last_modified INTEGER NOT NULL,
          indexed_at INTEGER NOT NULL
        );
      ''');

      final unchanged = File(p.join(tempDir.path, 'lib', 'unchanged.dart'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('int u = 1;');
      final modified = File(p.join(tempDir.path, 'lib', 'modified.dart'))
        ..writeAsStringSync('int m = 2;');
      final added = File(p.join(tempDir.path, 'lib', 'added.dart'))
        ..writeAsStringSync('int a = 3;');

      final unchangedMtime = unchanged
          .lastModifiedSync()
          .millisecondsSinceEpoch;
      final unchangedHash = FileFingerprintHelper.computeHash(unchanged);

      db.execute('INSERT INTO files VALUES (?, ?, ?, ?, ?, ?, ?);', [
        'lib/unchanged.dart',
        unchanged.path,
        'library',
        0,
        unchangedHash,
        unchangedMtime,
        1,
      ]);
      db.execute('INSERT INTO files VALUES (?, ?, ?, ?, ?, ?, ?);', [
        'lib/modified.dart',
        modified.path,
        'library',
        0,
        'outdated_hash',
        0,
        1,
      ]);
      db.execute('INSERT INTO files VALUES (?, ?, ?, ?, ?, ?, ?);', [
        'lib/deleted.dart',
        p.join(tempDir.path, 'lib', 'deleted.dart'),
        'library',
        0,
        'hash',
        0,
        1,
      ]);

      final delta = FileFingerprintHelper.computeDelta(
        db: db,
        diskFiles: [
          ProjectSourceFile(
            relativePath: 'lib/unchanged.dart',
            absolutePath: unchanged.path,
            rootKind: SourceRootKind.library,
            isGenerated: false,
          ),
          ProjectSourceFile(
            relativePath: 'lib/modified.dart',
            absolutePath: modified.path,
            rootKind: SourceRootKind.library,
            isGenerated: false,
          ),
          ProjectSourceFile(
            relativePath: 'lib/added.dart',
            absolutePath: added.path,
            rootKind: SourceRootKind.library,
            isGenerated: false,
          ),
        ],
      );

      expect(delta.hasChanges, isTrue);
      expect(delta.added, equals(['lib/added.dart']));
      expect(delta.modified, equals(['lib/modified.dart']));
      expect(delta.deleted, equals(['lib/deleted.dart']));
      expect(delta.affectedFiles, hasLength(3));
      expect(delta.toString(), contains('added: 1, modified: 1, deleted: 1'));
    });
  });
}
