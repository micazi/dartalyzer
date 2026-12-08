import 'dart:io';

import 'package:dartalyzer/dartalyzer.dart';
import 'package:dartalyzer/src/coordinator/documentation/documentation_service.dart';
import 'package:dartalyzer/src/coordinator/documentation/models/project_context_manifest_model.dart';
import 'package:dartalyzer/src/coordinator/documentation/renderers/markdown_context_renderer.dart';
import 'package:dartalyzer/src/engines/analysis_engine/analysis_engine.dart';
import 'package:dartalyzer/src/engines/project_engine/project_engine.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../test_helpers/test_fixtures_helper.dart';

void main() {
  late TestFixturesHelper fixtures;
  late Directory tempDir;

  setUpAll(() {
    fixtures = TestFixturesHelper.create();
  });

  tearDownAll(() {
    fixtures.dispose();
  });

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('dartalyzer_docs_test_');
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  String fixture(String name) => fixtures.fixture(name);

  group('DocumentationService & Relocated Renderers (DEC-010)', () {
    test('generates pending analysis docs when analysis is omitted', () async {
      final project = await DartalyzerProject.open(
        fixture('basic_dart_package'),
      );
      const service = DocumentationService();
      final result = await service.generateDocs(
        project: project.snapshot,
        outputDirectory: tempDir.path,
      );

      expect(result.outputDirectory, equals(tempDir.path));
      expect(
        result.writtenFiles,
        containsAll([
          'README.md',
          'project.md',
          'structure.md',
          'dependencies.md',
          'analysis.md',
        ]),
      );

      final readme = File(p.join(tempDir.path, 'README.md')).readAsStringSync();
      final analysisDoc = File(
        p.join(tempDir.path, 'analysis.md'),
      ).readAsStringSync();
      final projectDoc = File(
        p.join(tempDir.path, 'project.md'),
      ).readAsStringSync();
      final structureDoc = File(
        p.join(tempDir.path, 'structure.md'),
      ).readAsStringSync();

      expect(readme, contains('Pending analysis'));
      expect(
        analysisDoc,
        contains('Semantic analysis has not been performed yet'),
      );
      expect(projectDoc, contains('basic_dart_package'));
      expect(structureDoc, contains('lib'));
    });

    test('generates full analysis docs for Dart & Flutter fixtures', () async {
      for (final name in ['basic_dart_package', 'flutter_app', 'workspace']) {
        final targetDir = Directory(p.join(tempDir.path, name));
        final project = await DartalyzerProject.open(fixture(name));
        final analysis = await DartalyzerAnalysisEngine.analyze(
          project.snapshot,
        );

        const service = DocumentationService();
        final result = await service.generateDocs(
          project: project.snapshot,
          analysis: analysis,
          outputDirectory: targetDir.path,
        );

        expect(result.writtenFiles, hasLength(5));
        final readme = File(
          p.join(targetDir.path, 'README.md'),
        ).readAsStringSync();
        final analysisDoc = File(
          p.join(targetDir.path, 'analysis.md'),
        ).readAsStringSync();
        final depsDoc = File(
          p.join(targetDir.path, 'dependencies.md'),
        ).readAsStringSync();

        expect(readme, contains('Semantic Analysis'));
        expect(readme, isNot(contains('Pending analysis')));
        expect(analysisDoc, contains('## Summary Metrics'));
        expect(analysisDoc, contains('Discovered Symbols'));
        expect(depsDoc, contains('# Dependencies'));
        expect(result.toJson()['output_directory'], equals(targetDir.path));
      }
    });

    test(
      'ProjectContextManifest and MarkdownContextRenderer round-trip cleanly',
      () async {
        final project = await DartalyzerProject.open(fixture('flutter_app'));
        final manifest = ProjectContextManifest.fromSnapshot(project.snapshot);

        final json = manifest.toJson();
        final restored = ProjectContextManifest.fromJson(
          json,
          projectRoot: project.rootPath,
        );
        expect(restored.project.name, equals(manifest.project.name));
        expect(restored.project.type, equals('flutter'));

        const renderer = MarkdownContextRenderer();
        expect(renderer.renderProject(restored), contains('Flutter'));
        expect(renderer.renderStructure(restored.structure), contains('```'));
        expect(renderer.renderDependencies(restored), contains('Dependencies'));
      },
    );

    test(
      'coordinator.writeDocumentation() writes exclusively to .dartalyzer/docs/',
      () async {
        final coordinator = await DartalyzerCoordinator.open(
          fixture('basic_dart_package'),
        );
        addTearDown(() => coordinator.close());

        final result = await coordinator.writeDocumentation();
        expect(result.outputDirectory, endsWith(p.join('.dartalyzer', 'docs')));
        expect(
          Directory(
            p.join(coordinator.rootPath, '.dartalyzer', 'docs'),
          ).existsSync(),
          isTrue,
        );
        expect(
          Directory(
            p.join(coordinator.rootPath, '.dartalyzer', 'context'),
          ).existsSync(),
          isFalse,
        );
        expect(
          Directory(
            p.join(coordinator.rootPath, '.dartalyzer', 'analysis'),
          ).existsSync(),
          isFalse,
        );
        expect(
          Directory(
            p.join(coordinator.rootPath, '.dartalyzer', 'index'),
          ).existsSync(),
          isFalse,
        );
      },
    );
  });
}
