import 'dart:io';

import 'package:dartalyzer/dartalyzer.dart';
import 'package:dartalyzer/src/engines/project_engine/helpers/dependency_parser_helper.dart';
import 'package:dartalyzer/src/engines/project_engine/helpers/lockfile_parser_helper.dart';
import 'package:dartalyzer/src/engines/project_engine/helpers/manifest_parser_helper.dart';
import 'package:dartalyzer/src/engines/project_engine/helpers/package_config_reader_helper.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('dartalyzer_proj_parsers_');
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('parseManifest', () {
    test(
      'parses pure Dart manifest with SDK constraint and metadata',
      () async {
        File(p.join(tempDir.path, 'pubspec.yaml')).writeAsStringSync('''
name: sample_pkg
description: A sample package
version: 1.2.3
publish_to: none
resolution: workspace
environment:
  sdk: "^3.13.4"
dependencies:
  path: ^1.9.0
''');

        final manifest = await parseManifest(tempDir.path);
        expect(manifest.name, equals('sample_pkg'));
        expect(manifest.description, equals('A sample package'));
        expect(manifest.version, equals('1.2.3'));
        expect(manifest.isPrivate, isTrue);
        expect(manifest.isWorkspaceMember, isTrue);
        expect(manifest.projectType, equals(DartProjectType.dart));
        expect(manifest.dartSdkConstraint?.raw, equals('^3.13.4'));
      },
    );

    test(
      'detects Flutter project via flutter dependency or environment',
      () async {
        File(p.join(tempDir.path, 'pubspec.yaml')).writeAsStringSync('''
name: flutter_sample
environment:
  sdk: "^3.13.4"
  flutter: ">=3.24.0"
dependencies:
  flutter:
    sdk: flutter
''');

        final manifest = await parseManifest(tempDir.path);
        expect(manifest.projectType, equals(DartProjectType.flutter));
        expect(manifest.flutterSdkConstraint?.raw, equals('>=3.24.0'));
      },
    );

    test(
      'throws InvalidPubspec when missing, malformed, or missing name',
      () async {
        await expectLater(
          () => parseManifest(tempDir.path),
          throwsA(isA<InvalidPubspec>()),
        );

        File(
          p.join(tempDir.path, 'pubspec.yaml'),
        ).writeAsStringSync('::bad::yaml: [');
        await expectLater(
          () => parseManifest(tempDir.path),
          throwsA(isA<InvalidPubspec>()),
        );

        File(
          p.join(tempDir.path, 'pubspec.yaml'),
        ).writeAsStringSync('description: no name');
        await expectLater(
          () => parseManifest(tempDir.path),
          throwsA(isA<InvalidPubspec>()),
        );
      },
    );
  });

  group('parseDependencies', () {
    test('parses hosted, sdk, path, git, and override dependencies', () async {
      File(p.join(tempDir.path, 'pubspec.yaml')).writeAsStringSync('''
name: deps_pkg
dependencies:
  path: ^1.9.0
  flutter:
    sdk: flutter
  local_lib:
    path: ../local_lib
  git_lib:
    git:
      url: https://example.com/repo.git
dev_dependencies:
  test: ^1.25.0
dependency_overrides:
  path: 1.9.1
''');

      final deps = await parseDependencies(tempDir.path);
      expect(deps, hasLength(6));

      final pathDep = deps.firstWhere(
        (d) => d.name == 'path' && d.scope == DependencyScope.dependency,
      );
      expect(pathDep.source, equals(DependencySource.hosted));
      expect(pathDep.versionConstraint, equals('^1.9.0'));

      final sdkDep = deps.firstWhere((d) => d.name == 'flutter');
      expect(sdkDep.source, equals(DependencySource.sdk));

      final localDep = deps.firstWhere((d) => d.name == 'local_lib');
      expect(localDep.source, equals(DependencySource.path));
      expect(localDep.isPath, isTrue);
      expect(localDep.declaredPath, equals('../local_lib'));

      final gitDep = deps.firstWhere((d) => d.name == 'git_lib');
      expect(gitDep.source, equals(DependencySource.git));

      final devDep = deps.firstWhere((d) => d.name == 'test');
      expect(devDep.scope, equals(DependencyScope.devDependency));

      final overrideDep = deps.firstWhere(
        (d) => d.scope == DependencyScope.override,
      );
      expect(overrideDep.name, equals('path'));
    });
  });

  group('parseLockfile & readPackageConfig', () {
    test(
      'parseLockfile returns null when absent and parses direct/transitive',
      () async {
        expect(await parseLockfile(tempDir.path), isNull);

        File(p.join(tempDir.path, 'pubspec.lock')).writeAsStringSync('''
packages:
  path:
    dependency: "direct main"
    description:
      name: path
      url: "https://pub.dev"
    source: hosted
    version: "1.9.0"
  meta:
    dependency: transitive
    description:
      name: meta
    source: hosted
    version: "1.15.0"
''');

        final resolved = await parseLockfile(tempDir.path);
        expect(resolved, isNotNull);
        expect(resolved!, hasLength(2));
        expect(resolved.firstWhere((r) => r.name == 'path').isDirect, isTrue);
        expect(resolved.firstWhere((r) => r.name == 'meta').isDirect, isFalse);
      },
    );

    test(
      'readPackageConfig parses valid config and throws on corrupt JSON',
      () async {
        expect(await readPackageConfig(tempDir.path), isNull);

        final dotDartTool = Directory(p.join(tempDir.path, '.dart_tool'))
          ..createSync();
        expect(await readPackageConfig(tempDir.path), isNull);

        final configFile = File(
          p.join(dotDartTool.path, 'package_config.json'),
        );
        configFile.writeAsStringSync('{corrupt');
        await expectLater(
          () => readPackageConfig(tempDir.path),
          throwsA(isA<PackageConfigurationInvalid>()),
        );

        configFile.writeAsStringSync('''
{
  "configVersion": 2,
  "packages": [
    {
      "name": "sample_pkg",
      "rootUri": "../",
      "packageUri": "lib/",
      "languageVersion": "3.13"
    }
  ]
}
''');
        final pkgMap = await readPackageConfig(tempDir.path);
        expect(pkgMap, isNotNull);
        expect(pkgMap!['sample_pkg']?.languageVersion, equals('3.13'));
      },
    );
  });

  group('SdkConstraint', () {
    test(
      'tryParse handles valid, null, and throws FormatException on invalid',
      () {
        expect(SdkConstraint.tryParse(null), isNull);
        final parsed = SdkConstraint.tryParse('^3.13.4');
        expect(parsed, isNotNull);
        expect(parsed!.raw, equals('^3.13.4'));
        expect(() => SdkConstraint.tryParse(''), throwsFormatException);
        expect(
          () => SdkConstraint.tryParse('not a semver constraint'),
          throwsFormatException,
        );
      },
    );
  });
}
