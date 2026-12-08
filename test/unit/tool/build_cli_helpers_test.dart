import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../../../tool/build_cli.dart';

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('build_cli_helpers_test_');
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('CliBuildTool helpers', () {
    test(
      'executableNameForOs, archiveExtensionForOs, and defaultArchiveName handle macos/linux/windows',
      () {
        expect(CliBuildTool.executableNameForOs('macos'), equals('dartalyzer'));
        expect(CliBuildTool.executableNameForOs('linux'), equals('dartalyzer'));
        expect(
          CliBuildTool.executableNameForOs('windows'),
          equals('dartalyzer.exe'),
        );

        expect(CliBuildTool.archiveExtensionForOs('macos'), equals('.tar.gz'));
        expect(CliBuildTool.archiveExtensionForOs('linux'), equals('.tar.gz'));
        expect(CliBuildTool.archiveExtensionForOs('windows'), equals('.zip'));

        expect(
          CliBuildTool.defaultArchiveName(
            version: '1.0.0',
            os: 'macos',
            arch: 'arm64',
          ),
          equals('dartalyzer-1.0.0-macos-arm64.tar.gz'),
        );
        expect(
          CliBuildTool.defaultArchiveName(
            version: '1.0.0',
            os: 'windows',
            arch: 'x64',
          ),
          equals('dartalyzer-1.0.0-windows-x64.zip'),
        );
      },
    );

    test(
      'isSqliteLibraryFilename recognizes macOS, Linux, and Windows SQLite assets',
      () {
        expect(
          CliBuildTool.isSqliteLibraryFilename('libsqlite3.dylib'),
          isTrue,
        );
        expect(CliBuildTool.isSqliteLibraryFilename('libsqlite3.so'), isTrue);
        expect(CliBuildTool.isSqliteLibraryFilename('libsqlite3.so.0'), isTrue);
        expect(CliBuildTool.isSqliteLibraryFilename('sqlite3.dll'), isTrue);
        expect(CliBuildTool.isSqliteLibraryFilename('SQLITE3.DLL'), isTrue);
        expect(
          CliBuildTool.isSqliteLibraryFilename('unrelated.dylib'),
          isFalse,
        );
      },
    );

    test(
      'validateBundle validates macos, linux, and windows bundle layouts',
      () {
        for (final entry in const [
          ('macos', 'dartalyzer', 'libsqlite3.dylib'),
          ('linux', 'dartalyzer', 'libsqlite3.so'),
          ('windows', 'dartalyzer.exe', 'sqlite3.dll'),
        ]) {
          final bundleDir = Directory(
            p.join(tempDir.path, 'bundle_${entry.$1}'),
          );
          Directory(p.join(bundleDir.path, 'bin')).createSync(recursive: true);
          Directory(p.join(bundleDir.path, 'lib')).createSync(recursive: true);
          File(
            p.join(bundleDir.path, 'bin', entry.$2),
          ).writeAsStringSync('bin');
          File(
            p.join(bundleDir.path, 'lib', entry.$3),
          ).writeAsStringSync('lib');

          final result = CliBuildTool.validateBundle(
            bundleDir.path,
            os: entry.$1,
          );
          expect(result.isValid, isTrue, reason: result.errors.join(', '));
          expect(result.sqliteLibraries, equals([entry.$3]));
        }
      },
    );

    test(
      'validateBundle reports missing executable, missing lib dir, and missing sqlite3 asset',
      () {
        final missingAll = Directory(p.join(tempDir.path, 'empty_bundle'))
          ..createSync();
        final res1 = CliBuildTool.validateBundle(missingAll.path, os: 'macos');
        expect(res1.isValid, isFalse);
        expect(res1.errors, hasLength(2));

        final missingSqlite = Directory(p.join(tempDir.path, 'no_sqlite'));
        Directory(
          p.join(missingSqlite.path, 'bin'),
        ).createSync(recursive: true);
        Directory(
          p.join(missingSqlite.path, 'lib'),
        ).createSync(recursive: true);
        File(
          p.join(missingSqlite.path, 'bin', 'dartalyzer'),
        ).writeAsStringSync('bin');
        File(
          p.join(missingSqlite.path, 'lib', 'other.dylib'),
        ).writeAsStringSync('other');

        final res2 = CliBuildTool.validateBundle(
          missingSqlite.path,
          os: 'macos',
        );
        expect(res2.isValid, isFalse);
        expect(
          res2.errors.single,
          contains('No bundled SQLite3 dynamic library found'),
        );
      },
    );

    test('computeFileSha256 and formatSha256Line produce standard checksums', () {
      final sample = File(p.join(tempDir.path, 'sample.txt'))
        ..writeAsStringSync('hello');
      final digest = CliBuildTool.computeFileSha256(sample);
      expect(
        digest,
        equals(
          '2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824',
        ),
      );
      expect(
        CliBuildTool.formatSha256Line(
          sha256Hex: digest,
          filename: 'sample.txt',
        ),
        equals(
          '2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824  sample.txt\n',
        ),
      );
    });
  });
}
