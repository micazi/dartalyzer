import 'dart:io';

import 'package:dartalyzer/dartalyzer.dart';
import 'package:dartalyzer/src/engines/project_engine/project_engine.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../test_helpers/test_fixtures_helper.dart';

void main() {
  late TestFixturesHelper fixtures;

  setUpAll(() {
    fixtures = TestFixturesHelper.create();
  });

  tearDownAll(() {
    fixtures.dispose();
  });

  String fixture(String relativePath) => fixtures.fixture(relativePath);
  // ═══════════════════════════════════════════════════════════════════
  //  Project Root Resolution
  // ═══════════════════════════════════════════════════════════════════

  group('Project Root Resolution', () {
    test('resolves when pointing directly at project root', () async {
      final project = await DartalyzerProject.open(
        fixture('basic_dart_package'),
      );
      expect(p.basename(project.rootPath), equals('basic_dart_package'));
    });

    test('resolves when pointing to a nested path inside a project', () async {
      final project = await DartalyzerProject.open(
        fixture('basic_dart_package/lib'),
      );
      expect(p.basename(project.rootPath), equals('basic_dart_package'));
    });

    test('throws ProjectNotFound for non-existent path', () async {
      expect(
        () => DartalyzerProject.open('/definitely/does/not/exist/anywhere'),
        throwsA(isA<ProjectNotFound>()),
      );
    });

    test('throws ProjectNotFound for directory with no pubspec', () async {
      // Create a temporary directory with no pubspec
      final tempDir = await Directory.systemTemp.createTemp('dartalyzer_test_');
      addTearDown(() => tempDir.delete(recursive: true));

      expect(
        () => DartalyzerProject.open(tempDir.path),
        throwsA(isA<ProjectNotFound>()),
      );
    });
  });

  // ═══════════════════════════════════════════════════════════════════
  //  Dart vs Flutter Detection
  // ═══════════════════════════════════════════════════════════════════

  group('Dart vs Flutter Detection', () {
    test('detects basic Dart package', () async {
      final project = await DartalyzerProject.open(
        fixture('basic_dart_package'),
      );
      expect(project.projectType, equals(DartProjectType.dart));
    });

    test('detects Flutter application', () async {
      final project = await DartalyzerProject.open(fixture('flutter_app'));
      expect(project.projectType, equals(DartProjectType.flutter));
    });
  });

  // ═══════════════════════════════════════════════════════════════════
  //  Pubspec Parsing / Manifest
  // ═══════════════════════════════════════════════════════════════════

  group('Pubspec Parsing', () {
    test('extracts package name', () async {
      final project = await DartalyzerProject.open(
        fixture('basic_dart_package'),
      );
      expect(project.name, equals('basic_dart_package'));
    });

    test('extracts description', () async {
      final project = await DartalyzerProject.open(
        fixture('basic_dart_package'),
      );
      expect(
        project.manifest.description,
        equals('A basic Dart package fixture for testing.'),
      );
    });

    test('extracts version', () async {
      final project = await DartalyzerProject.open(
        fixture('basic_dart_package'),
      );
      expect(project.manifest.version, equals('1.0.0'));
    });

    test('extracts publish_to', () async {
      final project = await DartalyzerProject.open(
        fixture('basic_dart_package'),
      );
      expect(project.manifest.publishTo, equals('none'));
      expect(project.manifest.isPrivate, isTrue);
    });

    test('throws InvalidPubspec for malformed pubspec', () async {
      expect(
        () => DartalyzerProject.open(fixture('invalid_pubspec')),
        throwsA(isA<InvalidPubspec>()),
      );
    });
  });

  // ═══════════════════════════════════════════════════════════════════
  //  SDK Constraints
  // ═══════════════════════════════════════════════════════════════════

  group('SDK Constraints', () {
    test('parses Dart SDK constraint', () async {
      final project = await DartalyzerProject.open(
        fixture('basic_dart_package'),
      );
      expect(project.manifest.dartSdkConstraint, isNotNull);
      expect(project.manifest.dartSdkConstraint!.raw, equals('^3.13.4'));
    });

    test('parses Flutter SDK constraint when present', () async {
      final project = await DartalyzerProject.open(fixture('flutter_app'));
      expect(project.manifest.flutterSdkConstraint, isNotNull);
      expect(project.manifest.flutterSdkConstraint!.raw, equals('^3.47.0'));
    });

    test('no Flutter SDK constraint for pure Dart package', () async {
      final project = await DartalyzerProject.open(
        fixture('basic_dart_package'),
      );
      expect(project.manifest.flutterSdkConstraint, isNull);
    });
  });

  // ═══════════════════════════════════════════════════════════════════
  //  Dependencies
  // ═══════════════════════════════════════════════════════════════════

  group('Dependencies', () {
    test('parses regular dependencies', () async {
      final project = await DartalyzerProject.open(
        fixture('basic_dart_package'),
      );
      final mainDeps = project.snapshot.mainDependencies;
      expect(mainDeps, isNotEmpty);
      expect(mainDeps.any((d) => d.name == 'path'), isTrue);
    });

    test('parses dev dependencies', () async {
      final project = await DartalyzerProject.open(
        fixture('basic_dart_package'),
      );
      final devDeps = project.snapshot.devDependencies;
      expect(devDeps, isNotEmpty);
      expect(devDeps.any((d) => d.name == 'test'), isTrue);
    });

    test('identifies hosted dependency source', () async {
      final project = await DartalyzerProject.open(
        fixture('basic_dart_package'),
      );
      final pathDep = project.dependencies.firstWhere((d) => d.name == 'path');
      expect(pathDep.source, equals(DependencySource.hosted));
      expect(pathDep.versionConstraint, equals('^1.9.0'));
    });

    test('identifies SDK dependency source', () async {
      final project = await DartalyzerProject.open(fixture('flutter_app'));
      final flutterDep = project.dependencies.firstWhere(
        (d) => d.name == 'flutter',
      );
      expect(flutterDep.source, equals(DependencySource.sdk));
      expect(flutterDep.sdkName, equals('flutter'));
    });

    test('identifies path dependency source', () async {
      final project = await DartalyzerProject.open(fixture('path_dep/app'));
      final pathDep = project.dependencies.firstWhere(
        (d) => d.name == 'shared_package',
      );
      expect(pathDep.source, equals(DependencySource.path));
      expect(pathDep.declaredPath, equals('../shared_package'));
      expect(pathDep.resolvedPath, isNotNull);
      expect(pathDep.resolvedPath, contains('shared_package'));
    });

    test('parses dependency overrides', () async {
      final project = await DartalyzerProject.open(fixture('dep_overrides'));
      final overrides = project.snapshot.dependencyOverrides;
      expect(overrides, isNotEmpty);
      expect(
        overrides.any(
          (d) => d.name == 'path' && d.scope == DependencyScope.override,
        ),
        isTrue,
      );
    });
  });

  // ═══════════════════════════════════════════════════════════════════
  //  Lockfile
  // ═══════════════════════════════════════════════════════════════════

  group('Lockfile', () {
    test('returns null resolved deps when lockfile is missing', () async {
      final project = await DartalyzerProject.open(fixture('no_lockfile'));
      expect(project.resolvedDependencies, isNull);
    });
  });

  // ═══════════════════════════════════════════════════════════════════
  //  Source Roots
  // ═══════════════════════════════════════════════════════════════════

  group('Source Roots', () {
    test('discovers existing source roots', () async {
      final project = await DartalyzerProject.open(
        fixture('basic_dart_package'),
      );
      final kinds = project.sourceRoots.map((r) => r.kind).toSet();
      expect(kinds, contains(SourceRootKind.library));
      expect(kinds, contains(SourceRootKind.test));
    });

    test('only includes existing directories', () async {
      final project = await DartalyzerProject.open(
        fixture('basic_dart_package'),
      );
      for (final root in project.sourceRoots) {
        expect(root.exists, isTrue);
      }
    });

    test('does not include non-existent roots by default', () async {
      final project = await DartalyzerProject.open(
        fixture('basic_dart_package'),
      );
      // basic_dart_package has no bin/, tool/, example/, integration_test/
      final kinds = project.sourceRoots.map((r) => r.kind).toSet();
      expect(kinds, isNot(contains(SourceRootKind.executable)));
      expect(kinds, isNot(contains(SourceRootKind.tool)));
      expect(kinds, isNot(contains(SourceRootKind.example)));
      expect(kinds, isNot(contains(SourceRootKind.integrationTest)));
    });
  });

  // ═══════════════════════════════════════════════════════════════════
  //  Source File Discovery
  // ═══════════════════════════════════════════════════════════════════

  group('Source File Discovery', () {
    test('discovers Dart files in source roots', () async {
      final project = await DartalyzerProject.open(
        fixture('basic_dart_package'),
      );
      expect(project.sourceFiles, isNotEmpty);
      expect(
        project.sourceFiles.any((f) => f.relativePath.endsWith('basic.dart')),
        isTrue,
      );
    });

    test('discovers files in test root', () async {
      final project = await DartalyzerProject.open(
        fixture('basic_dart_package'),
      );
      expect(
        project.sourceFiles.any(
          (f) =>
              f.rootKind == SourceRootKind.test &&
              f.relativePath.endsWith('basic_test.dart'),
        ),
        isTrue,
      );
    });
  });

  // ═══════════════════════════════════════════════════════════════════
  //  Generated File Detection
  // ═══════════════════════════════════════════════════════════════════

  group('Generated File Detection', () {
    test('classifies .g.dart as generated', () async {
      final project = await DartalyzerProject.open(fixture('flutter_app'));
      final generated = project.sourceFiles
          .where((f) => f.isGenerated)
          .toList();
      expect(generated, isNotEmpty);
      expect(generated.any((f) => f.relativePath.endsWith('.g.dart')), isTrue);
    });

    test('classifies .freezed.dart as generated', () async {
      final project = await DartalyzerProject.open(fixture('flutter_app'));
      final generated = project.sourceFiles
          .where((f) => f.isGenerated)
          .toList();
      expect(
        generated.any((f) => f.relativePath.endsWith('.freezed.dart')),
        isTrue,
      );
    });

    test('does not classify regular .dart files as generated', () async {
      final project = await DartalyzerProject.open(fixture('flutter_app'));
      final mainFile = project.sourceFiles.firstWhere(
        (f) => f.relativePath == p.join('lib', 'main.dart'),
      );
      expect(mainFile.isGenerated, isFalse);
    });

    test('GeneratedFileClassifier supports custom suffixes', () {
      final classifier = GeneratedFileClassifier(
        additionalSuffixes: ['.custom.dart'],
      );
      expect(classifier.isGenerated('foo.custom.dart'), isTrue);
      expect(classifier.isGenerated('foo.dart'), isFalse);
      expect(classifier.isGenerated('foo.g.dart'), isTrue);
    });
  });

  // ═══════════════════════════════════════════════════════════════════
  //  File Policy / Ignore Rules
  // ═══════════════════════════════════════════════════════════════════

  group('File Policy', () {
    test('excludes .dart_tool paths', () {
      const policy = DefaultFilePolicy();
      expect(policy.shouldInclude('.dart_tool/package_config.json'), isFalse);
      expect(policy.shouldTraverseDirectory('.dart_tool'), isFalse);
    });

    test('excludes build directory', () {
      const policy = DefaultFilePolicy();
      expect(policy.shouldTraverseDirectory('build'), isFalse);
    });

    test('excludes hidden directories', () {
      const policy = DefaultFilePolicy();
      expect(policy.shouldTraverseDirectory('.git'), isFalse);
      expect(policy.shouldTraverseDirectory('.idea'), isFalse);
    });

    test('includes Dart files in normal directories', () {
      const policy = DefaultFilePolicy();
      expect(policy.shouldInclude('lib/src/foo.dart'), isTrue);
      expect(policy.shouldInclude('test/bar_test.dart'), isTrue);
    });

    test('excludes non-Dart files', () {
      const policy = DefaultFilePolicy();
      expect(policy.shouldInclude('lib/README.md'), isFalse);
      expect(policy.shouldInclude('lib/image.png'), isFalse);
    });

    test('supports additional exclusions', () {
      const policy = DefaultFilePolicy(
        additionalExclusions: {'custom_generated'},
      );
      expect(policy.shouldTraverseDirectory('custom_generated'), isFalse);
      expect(policy.shouldInclude('custom_generated/foo.dart'), isFalse);
    });
  });

  // ═══════════════════════════════════════════════════════════════════
  //  Workspace Awareness
  // ═══════════════════════════════════════════════════════════════════

  group('Workspace Awareness', () {
    test('discovers workspace from workspace root', () async {
      final project = await DartalyzerProject.open(
        fixture('workspace/packages/package_a'),
      );
      // The project root should be package_a
      expect(project.name, equals('package_a'));
      // Workspace should be discovered from the parent
      expect(project.workspace, isNotNull);
      expect(project.workspace!.members.length, equals(2));
    });

    test('workspace root manifest has workspace packages', () async {
      final project = await DartalyzerProject.open(fixture('workspace'));
      expect(project.manifest.isWorkspaceRoot, isTrue);
      expect(project.manifest.workspacePackages, isNotNull);
      expect(project.manifest.workspacePackages!.length, equals(2));
    });

    test('workspace member has resolution: workspace', () async {
      final project = await DartalyzerProject.open(
        fixture('workspace/packages/package_a'),
      );
      expect(project.manifest.isWorkspaceMember, isTrue);
    });

    test('workspace members have correct names', () async {
      final project = await DartalyzerProject.open(fixture('workspace'));
      expect(project.workspace, isNotNull);
      final memberNames = project.workspace!.members.map((m) => m.name).toSet();
      expect(memberNames, contains('package_a'));
      expect(memberNames, contains('package_b'));
    });
  });

  // ═══════════════════════════════════════════════════════════════════
  //  Project Snapshot
  // ═══════════════════════════════════════════════════════════════════

  group('Project Snapshot', () {
    test('snapshot has correct file count', () async {
      final project = await DartalyzerProject.open(fixture('flutter_app'));
      expect(project.snapshot.sourceFileCount, greaterThan(0));
    });

    test('snapshot has generated file count', () async {
      final project = await DartalyzerProject.open(fixture('flutter_app'));
      expect(project.snapshot.generatedFileCount, greaterThan(0));
    });

    test('snapshot has creation timestamp', () async {
      final before = DateTime.now();
      final project = await DartalyzerProject.open(
        fixture('basic_dart_package'),
      );
      final after = DateTime.now();
      expect(
        project.snapshot.createdAt.isAfter(before) ||
            project.snapshot.createdAt.isAtSameMomentAs(before),
        isTrue,
      );
      expect(
        project.snapshot.createdAt.isBefore(after) ||
            project.snapshot.createdAt.isAtSameMomentAs(after),
        isTrue,
      );
    });

    test('convenience accessors on snapshot filter correctly', () async {
      final project = await DartalyzerProject.open(fixture('flutter_app'));
      final main = project.snapshot.mainDependencies;
      final dev = project.snapshot.devDependencies;
      final local = project.snapshot.localDependencies;

      // All main deps have scope = dependency
      for (final d in main) {
        expect(d.scope, equals(DependencyScope.dependency));
      }
      // All dev deps have scope = devDependency
      for (final d in dev) {
        expect(d.scope, equals(DependencyScope.devDependency));
      }
      // All local deps are path source
      for (final d in local) {
        expect(d.source, equals(DependencySource.path));
      }
    });
  });

  // ═══════════════════════════════════════════════════════════════════
  //  Error Model
  // ═══════════════════════════════════════════════════════════════════

  group('Error Model', () {
    test('DartalyzerException subtypes contain path and message', () {
      final error = ProjectNotFound(
        path: '/some/path',
        message: 'Custom message',
      );
      expect(error.path, equals('/some/path'));
      expect(error.message, equals('Custom message'));
      expect(error.toString(), contains('ProjectNotFound'));
      expect(error.toString(), contains('/some/path'));
    });

    test('DartalyzerException preserves underlying cause', () {
      final cause = FormatException('bad yaml');
      final error = InvalidPubspec(path: '/pubspec.yaml', cause: cause);
      expect(error.cause, equals(cause));
      expect(error.toString(), contains('bad yaml'));
    });

    test('exhaustive switch on DartalyzerException', () {
      // Verifies that sealed class enforces exhaustive handling
      DartalyzerException error = ProjectNotFound(path: '/test');
      final result = switch (error) {
        ProjectNotFound() => 'not found',
        InvalidPubspec() => 'invalid',
        UnsupportedProject() => 'unsupported',
        PackageConfigurationInvalid() => 'config invalid',
        FilesystemAccessFailure() => 'fs failure',
        WorkspaceResolutionFailure() => 'workspace failure',
        IndexNotFoundException() => 'index not found',
        IndexLockedException() => 'index locked',
        IndexCorruptException() => 'index corrupt',
        IndexQueryException() => 'index query error',
        CoordinatorException() => 'coordinator error',
        InvalidConfigurationException() => 'config error',
      };
      expect(result, equals('not found'));
    });
  });
}
