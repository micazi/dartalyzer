import 'dart:io';

import 'package:dartalyzer/dartalyzer.dart';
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

  group('R.001 / DEC-010 Regression — Boundaries & Documentation Cleanup', () {
    test(
      'ProjectEngine has zero imports of analysis_engine or index_engine',
      () {
        final projectEngineDir = Directory(
          p.join(
            Directory.current.path,
            'lib',
            'src',
            'engines',
            'project_engine',
          ),
        );
        expect(projectEngineDir.existsSync(), isTrue);

        final dartFiles = projectEngineDir
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.dart'));

        expect(dartFiles, isNotEmpty);
        for (final file in dartFiles) {
          final content = file.readAsStringSync();
          expect(
            content,
            isNot(contains('analysis_engine/')),
            reason: '${file.path} must not import analysis_engine (DEC-010)',
          );
          expect(
            content,
            isNot(contains('index_engine/')),
            reason: '${file.path} must not import index_engine (DEC-010)',
          );
        }
      },
    );

    test('retired legacy per-engine context directories do not exist', () {
      final root = Directory.current.path;
      for (final engine in [
        'project_engine',
        'analysis_engine',
        'index_engine',
      ]) {
        final legacyDir = Directory(
          p.join(root, 'lib', 'src', 'engines', engine, 'context'),
        );
        expect(
          legacyDir.existsSync(),
          isFalse,
          reason: '${legacyDir.path} must remain deleted per DEC-010',
        );
      }
    });

    test(
      'writeDocumentation outputs exclusively to .dartalyzer/docs/ and never legacy folders',
      () async {
        final coordinator = await DartalyzerCoordinator.open(
          fixtures.fixture('basic_dart_package'),
        );
        addTearDown(() => coordinator.close());

        await coordinator.index();
        final docResult = await coordinator.writeDocumentation();

        expect(
          docResult.writtenFiles,
          unorderedEquals([
            'README.md',
            'project.md',
            'structure.md',
            'dependencies.md',
            'analysis.md',
          ]),
        );

        for (final legacy in ['context', 'analysis', 'index']) {
          expect(
            Directory(
              p.join(coordinator.rootPath, '.dartalyzer', legacy),
            ).existsSync(),
            isFalse,
          );
        }
      },
    );
  });
}
