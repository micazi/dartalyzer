import 'dart:io';

import 'package:dartalyzer/dartalyzer.dart';
import 'package:dartalyzer/src/engines/project_engine/helpers/project_root_resolver_helper.dart';
import 'package:dartalyzer/src/engines/project_engine/helpers/project_structure_discovery_helper.dart';
import 'package:dartalyzer/src/engines/project_engine/helpers/source_file_discovery_helper.dart';
import 'package:dartalyzer/src/engines/project_engine/helpers/workspace_discovery_helper.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('dartalyzer_proj_disc_');
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('resolveProjectRoot', () {
    test('resolves from root, nested directory, and nested file', () async {
      File(p.join(tempDir.path, 'pubspec.yaml')).writeAsStringSync('name: p');
      final nestedDir = Directory(p.join(tempDir.path, 'lib', 'src'))
        ..createSync(recursive: true);
      final nestedFile = File(p.join(nestedDir.path, 'main.dart'))
        ..writeAsStringSync('void main() {}');

      final expected = p.normalize(p.absolute(tempDir.path));
      expect(await resolveProjectRoot(tempDir.path), equals(expected));
      expect(await resolveProjectRoot(nestedDir.path), equals(expected));
      expect(await resolveProjectRoot(nestedFile.path), equals(expected));
    });

    test(
      'throws ProjectNotFound for missing path or missing pubspec',
      () async {
        await expectLater(
          () => resolveProjectRoot(p.join(tempDir.path, 'does_not_exist')),
          throwsA(isA<ProjectNotFound>()),
        );

        final emptySub = Directory(p.join(tempDir.path, 'empty'))..createSync();
        await expectLater(
          () => resolveProjectRoot(emptySub.path),
          throwsA(isA<ProjectNotFound>()),
        );
      },
    );
  });

  group(
    'discoverSourceRoots, discoverSourceFiles & discoverProjectStructure',
    () {
      test(
        'discovers roots, Dart files, and deterministic structure tree',
        () async {
          File(
            p.join(tempDir.path, 'pubspec.yaml'),
          ).writeAsStringSync('name: p');
          Directory(p.join(tempDir.path, 'lib')).createSync();
          Directory(p.join(tempDir.path, 'bin')).createSync();
          Directory(p.join(tempDir.path, 'test')).createSync();
          Directory(p.join(tempDir.path, 'build')).createSync();

          File(
            p.join(tempDir.path, 'lib', 'app.dart'),
          ).writeAsStringSync('class A {}');
          File(
            p.join(tempDir.path, 'lib', 'app.g.dart'),
          ).writeAsStringSync('// gen');
          File(
            p.join(tempDir.path, 'bin', 'cli.dart'),
          ).writeAsStringSync('void main() {}');
          File(
            p.join(tempDir.path, 'test', 'app_test.dart'),
          ).writeAsStringSync('void main() {}');
          File(
            p.join(tempDir.path, 'build', 'ignored.dart'),
          ).writeAsStringSync('// ignored');

          final roots = await discoverSourceRoots(tempDir.path);
          expect(
            roots.map((r) => r.kind),
            containsAll([
              SourceRootKind.library,
              SourceRootKind.executable,
              SourceRootKind.test,
            ]),
          );

          final allRoots = await discoverSourceRoots(
            tempDir.path,
            includeAbsent: true,
          );
          expect(allRoots.length, equals(SourceRootKind.values.length));

          final files = await discoverSourceFiles(
            projectRoot: tempDir.path,
            sourceRoots: roots,
            policy: const DefaultFilePolicy(),
            classifier: const GeneratedFileClassifier.defaults(),
          );
          final relPaths = files.map((f) => f.relativePath).toSet();
          expect(
            relPaths,
            containsAll([
              'lib/app.dart',
              'lib/app.g.dart',
              'bin/cli.dart',
              'test/app_test.dart',
            ]),
          );
          expect(relPaths, isNot(contains('build/ignored.dart')));
          expect(
            files
                .firstWhere((f) => f.relativePath == 'lib/app.g.dart')
                .isGenerated,
            isTrue,
          );

          final structure = await discoverProjectStructure(
            projectRoot: tempDir.path,
            policy: const DefaultFilePolicy(),
            classifier: const GeneratedFileClassifier.defaults(),
            sourceRoots: roots,
          );
          expect(structure.entries, isNotEmpty);
          expect(
            structure.entries.any((e) => e.name == 'lib' && e.isDirectory),
            isTrue,
          );
          expect(structure.entries.any((e) => e.name == 'build'), isFalse);
        },
      );
    },
  );

  group('discoverWorkspace', () {
    test('discovers workspace from root or member package', () async {
      File(p.join(tempDir.path, 'pubspec.yaml')).writeAsStringSync('''
name: mono_root
publish_to: none
environment:
  sdk: "^3.13.4"
workspace:
  - packages/core
  - packages/app
''');
      final coreDir = Directory(p.join(tempDir.path, 'packages', 'core'))
        ..createSync(recursive: true);
      File(p.join(coreDir.path, 'pubspec.yaml')).writeAsStringSync('''
name: core
resolution: workspace
environment:
  sdk: "^3.13.4"
''');

      final fromRoot = await discoverWorkspace(tempDir.path);
      expect(fromRoot, isNotNull);
      expect(
        fromRoot!.members.map((m) => m.declaredPath),
        containsAll(['packages/core', 'packages/app']),
      );

      final fromMember = await discoverWorkspace(coreDir.path);
      expect(fromMember, isNotNull);
      expect(fromMember!.rootPath, equals(tempDir.path));
    });

    test('returns null when no workspace is configured', () async {
      File(
        p.join(tempDir.path, 'pubspec.yaml'),
      ).writeAsStringSync('name: solo');
      expect(await discoverWorkspace(tempDir.path), isNull);
    });
  });
}
