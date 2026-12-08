import 'dart:convert';
import 'dart:io';

import 'package:dartalyzer/dartalyzer.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../test_helpers/cli_test_harness.dart';
import '../test_helpers/test_fixtures_helper.dart';

void main() {
  late TestFixturesHelper fixtures;

  setUpAll(() {
    fixtures = TestFixturesHelper.create();
  });

  tearDownAll(() {
    fixtures.dispose();
  });

  group('E2E — Workspace, Flutter, Error Resilience & CLI Error Workflows', () {
    test(
      'multi-package workspace full lifecycle (init -> index -> docs -> status -> clean)',
      () async {
        final workspaceRoot = fixtures.fixture('workspace');
        final coordinator = await DartalyzerCoordinator.initialize(
          workspaceRoot,
        );
        addTearDown(() => coordinator.close());

        final indexResult = await coordinator.index();
        expect(indexResult.isSuccess, isTrue);
        expect(coordinator.projectSnapshot.workspace, isNotNull);

        final docResult = await coordinator.writeDocumentation();
        expect(docResult.writtenFiles, hasLength(5));

        final status = await coordinator.status();
        expect(status.isInitialized, isTrue);
        expect(status.isReady, isTrue);
        expect(status.hasDocumentation, isTrue);

        final cleanResult = await coordinator.clean();
        expect(cleanResult.cleanedIndex, isTrue);
        expect(
          File(DartalyzerConfig.resolveConfigPath(workspaceRoot)).existsSync(),
          isTrue,
        );
      },
    );

    test(
      'Flutter fixture respects includeGenerated toggle via coordinator',
      () async {
        final flutterRoot = fixtures.fixture('flutter_app');
        final coordinator = await DartalyzerCoordinator.open(flutterRoot);
        addTearDown(() => coordinator.close());

        expect(
          coordinator.projectSnapshot.projectType,
          equals(DartProjectType.flutter),
        );

        await coordinator.index(includeGenerated: false);
        final idxDefault = await coordinator.openIndex();
        final statsDefault = await idxDefault.getStatistics();
        await idxDefault.close();

        await coordinator.index(force: true, includeGenerated: true);
        final idxWithGen = await coordinator.openIndex();
        final statsWithGen = await idxWithGen.getStatistics();
        await idxWithGen.close();

        expect(
          statsWithGen.fileCount,
          greaterThanOrEqualTo(statsDefault.fileCount),
        );
      },
    );

    test(
      'syntax error resilience records diagnostics and clears on incremental fix',
      () async {
        final tempDir = Directory.systemTemp.createTempSync(
          'e2e_diag_recovery_',
        );
        addTearDown(() => tempDir.deleteSync(recursive: true));

        File(p.join(tempDir.path, 'pubspec.yaml')).writeAsStringSync('''
name: recovery_pkg
environment:
  sdk: "^3.13.4"
''');
        Directory(p.join(tempDir.path, 'lib')).createSync();
        final targetFile = File(p.join(tempDir.path, 'lib', 'calc.dart'))
          ..writeAsStringSync('''
int add(int a, int b) {
  return "invalid_type";
}
''');

        final coordinator = await DartalyzerCoordinator.open(tempDir.path);
        addTearDown(() => coordinator.close());

        final buildRes = await coordinator.index();
        expect(buildRes.isSuccess, isTrue);

        final idx1 = await coordinator.openIndex();
        final diags1 = await idx1.getDiagnostics();
        await idx1.close();
        expect(diags1, isNotEmpty);

        // Fix the syntax/type error on disk and reconcile
        targetFile.writeAsStringSync('''
int add(int a, int b) {
  return a + b;
}
''');
        final reconRes = await coordinator.reconcile();
        expect(reconRes.isSuccess, isTrue);

        final idx2 = await coordinator.openIndex();
        final diags2 = await idx2.getDiagnostics();
        await idx2.close();
        expect(diags2, isEmpty);
      },
    );

    test(
      'CLI --json error workflows handle missing index and corrupt config cleanly',
      () async {
        final tempDir = Directory.systemTemp.createTempSync('e2e_cli_errors_');
        addTearDown(() => tempDir.deleteSync(recursive: true));

        File(p.join(tempDir.path, 'pubspec.yaml')).writeAsStringSync('''
name: cli_err_pkg
environment:
  sdk: "^3.13.4"
''');

        // 1. Query before index exists
        final missingRes = await CliTestHarness.run([
          'query',
          'stats',
          '-p',
          tempDir.path,
          '--json',
        ]);
        final missingPayload = jsonDecode(missingRes.stdout.trim()) as Map;
        expect(missingPayload['index_missing'], isTrue);

        // 2. Corrupt config.json
        final cfgFile = File(p.join(tempDir.path, '.dartalyzer', 'config.json'))
          ..parent.createSync(recursive: true)
          ..writeAsStringSync('{corrupt_json');

        final statusRes = await CliTestHarness.run([
          'status',
          '-p',
          tempDir.path,
          '--json',
        ]);
        expect(statusRes.jsonMap['status_failed'], isTrue);
        expect(statusRes.jsonMap['error'], isNotEmpty);

        // Clean up invalid config for hygiene
        expect(cfgFile.existsSync(), isTrue);
      },
    );
  });
}
