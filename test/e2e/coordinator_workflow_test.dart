import 'dart:convert';
import 'dart:io';

import 'package:dartalyzer/dartalyzer.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('DartalyzerCoordinator — Unified High-Level Operations (TR01)', () {
    late Directory tempDir;
    late String rootPath;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync(
        'dartalyzer_workflow_test_',
      );
      rootPath = tempDir.path;

      // Create a valid Dart project fixture
      File(p.join(rootPath, 'pubspec.yaml')).writeAsStringSync('''
name: sample_workflow_pkg
description: A sample package for workflow testing.
version: 1.0.0
environment:
  sdk: ">=3.0.0 <4.0.0"
dependencies:
  meta: ^1.10.0
dev_dependencies:
  test: ^1.25.0
''');

      final libDir = Directory(p.join(rootPath, 'lib'))..createSync();
      File(p.join(libDir.path, 'sample.dart')).writeAsStringSync('''
/// A greeting service.
class Greeter {
  final String greeting;

  Greeter({this.greeting = 'Hello'});

  String greet(String name) => '\$greeting, \$name!';
}
''');
    });

    tearDown(() {
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    });

    test(
      '1. initialize() sets up .dartalyzer/config.json with defaults and does not index',
      () async {
        final coordinator = await DartalyzerCoordinator.initialize(rootPath);
        addTearDown(() => coordinator.close());

        final configFile = File(p.join(rootPath, '.dartalyzer', 'config.json'));
        expect(configFile.existsSync(), isTrue);

        final content =
            jsonDecode(configFile.readAsStringSync()) as Map<String, dynamic>;
        expect(content.containsKey('schemaVersion'), isFalse);
        expect(content['includeGenerated'], isFalse);
        expect(content['debounceMilliseconds'], equals(250));
        expect(content['generateDocumentation'], isTrue);

        // Verify no index or docs were created by initialize()
        final dbFile = File(
          p.join(rootPath, '.dart_tool', 'dartalyzer', 'index.db'),
        );
        expect(dbFile.existsSync(), isFalse);
        final docsDir = Directory(p.join(rootPath, '.dartalyzer', 'docs'));
        expect(docsDir.existsSync(), isFalse);

        final status = await coordinator.status();
        expect(status.isInitialized, isTrue);
        expect(status.hasIndex, isFalse);
        expect(status.hasDocumentation, isFalse);
      },
    );

    test('2. DartalyzerConfig validation and round-trip', () {
      const config = DartalyzerConfig(
        includeGenerated: true,
        excludeDirectories: ['build', 'custom_out'],
        generatedSuffixes: ['.g.dart', '.custom.dart'],
        debounceMilliseconds: 500,
        generateDocumentation: false,
      );

      final json = config.toJson();
      final decoded = DartalyzerConfig.fromJson(json);

      expect(decoded.includeGenerated, isTrue);
      expect(decoded.excludeDirectories, contains('custom_out'));
      expect(decoded.generatedSuffixes, contains('.custom.dart'));
      expect(decoded.debounceMilliseconds, equals(500));
      expect(decoded.generateDocumentation, isFalse);

      // Tolerates legacy schemaVersion without throwing
      final legacyJson = Map<String, dynamic>.from(json)
        ..['schemaVersion'] = 99;
      expect(() => DartalyzerConfig.fromJson(legacyJson), returnsNormally);

      // Throws on negative debounce
      expect(
        () => DartalyzerConfig(debounceMilliseconds: -10).validate(),
        throwsA(isA<InvalidConfigurationException>()),
      );
    });

    test(
      '3. index() builds initial index and generates documentation automatically',
      () async {
        final coordinator = await DartalyzerCoordinator.initialize(rootPath);
        addTearDown(() => coordinator.close());

        // 1. Initial build via index()
        final initialResult = await coordinator.index();
        expect(initialResult.isSuccess, isTrue);
        expect(
          initialResult.operationKind,
          equals(IndexOperationKind.initialBuild),
        );
        expect(initialResult.updatedFiles, isNotEmpty);

        // Verify SQLite exists
        final dbFile = File(
          p.join(rootPath, '.dart_tool', 'dartalyzer', 'index.db'),
        );
        expect(dbFile.existsSync(), isTrue);

        // Verify docs were created under .dartalyzer/docs/
        final docsDir = Directory(p.join(rootPath, '.dartalyzer', 'docs'));
        expect(docsDir.existsSync(), isTrue);
        expect(File(p.join(docsDir.path, 'README.md')).existsSync(), isTrue);
        expect(File(p.join(docsDir.path, 'project.md')).existsSync(), isTrue);
        expect(File(p.join(docsDir.path, 'structure.md')).existsSync(), isTrue);
        expect(
          File(p.join(docsDir.path, 'dependencies.md')).existsSync(),
          isTrue,
        );
        expect(File(p.join(docsDir.path, 'analysis.md')).existsSync(), isTrue);

        // Status reflects new state
        final status = await coordinator.status();
        expect(status.hasIndex, isTrue);
        expect(status.isReady, isTrue);
        expect(status.hasDocumentation, isTrue);
        expect(status.indexStatus.symbolCount, greaterThan(0));

        // 2. Incremental reconciliation on unchanged project
        final reconResult = await coordinator.index();
        expect(reconResult.isSuccess, isTrue);
        expect(
          reconResult.operationKind,
          equals(IndexOperationKind.incrementalReconcile),
        );
        expect(reconResult.updatedFiles, isEmpty);

        // 3. Incremental reconciliation on changed file
        File(p.join(rootPath, 'lib', 'sample.dart')).writeAsStringSync('''
class Greeter {
  final String greeting;
  Greeter({this.greeting = 'Hi'});
  String greet(String name) => '\$greeting, \$name!';
  String bye(String name) => 'Goodbye, \$name!';
}
''');

        final editResult = await coordinator.index();
        expect(editResult.isSuccess, isTrue);
        expect(
          editResult.operationKind,
          equals(IndexOperationKind.incrementalReconcile),
        );
        expect(editResult.updatedFiles, contains('lib/sample.dart'));

        // 4. Forced full rebuild
        final rebuildResult = await coordinator.index(force: true);
        expect(rebuildResult.isSuccess, isTrue);
        expect(
          rebuildResult.operationKind,
          equals(IndexOperationKind.fullRebuild),
        );
        expect(rebuildResult.updatedFiles, contains('lib/sample.dart'));
      },
    );

    test(
      '4. writeDocumentation() generates independent markdown docs without modifying index',
      () async {
        final coordinator = await DartalyzerCoordinator.open(rootPath);
        addTearDown(() => coordinator.close());

        final docResult = await coordinator.writeDocumentation();
        expect(docResult.writtenFiles, contains('project.md'));
        expect(docResult.writtenFiles, contains('structure.md'));
        expect(docResult.writtenFiles, contains('dependencies.md'));
        expect(docResult.writtenFiles, contains('analysis.md'));
        expect(docResult.writtenFiles, contains('README.md'));

        // Index was NOT created
        final dbFile = File(
          p.join(rootPath, '.dart_tool', 'dartalyzer', 'index.db'),
        );
        expect(dbFile.existsSync(), isFalse);
      },
    );

    test(
      '5. clean() removes .dart_tool/dartalyzer/ and preserves .dartalyzer/config.json',
      () async {
        final coordinator = await DartalyzerCoordinator.initialize(rootPath);
        addTearDown(() => coordinator.close());

        await coordinator.index();
        final dbFile = File(
          p.join(rootPath, '.dart_tool', 'dartalyzer', 'index.db'),
        );
        final docsDir = Directory(p.join(rootPath, '.dartalyzer', 'docs'));
        final configFile = File(p.join(rootPath, '.dartalyzer', 'config.json'));

        expect(dbFile.existsSync(), isTrue);
        expect(docsDir.existsSync(), isTrue);
        expect(configFile.existsSync(), isTrue);

        // Normal clean preserves docs and config
        final cleanResult = await coordinator.clean(includeDocs: false);
        expect(cleanResult.cleanedIndex, isTrue);
        expect(cleanResult.cleanedDocs, isFalse);

        expect(dbFile.existsSync(), isFalse);
        expect(docsDir.existsSync(), isTrue);
        expect(configFile.existsSync(), isTrue);

        // Clean with includeDocs: true removes docs as well, but preserves config
        final cleanAll = await coordinator.clean(includeDocs: true);
        expect(cleanAll.cleanedDocs, isTrue);
        expect(docsDir.existsSync(), isFalse);
        expect(configFile.existsSync(), isTrue);

        // Source files untouched
        final sourceFile = File(p.join(rootPath, 'lib', 'sample.dart'));
        expect(sourceFile.existsSync(), isTrue);
      },
    );

    test(
      '6. public API exports allow querying and status inspection via coordinator',
      () async {
        final coordinator = await DartalyzerCoordinator.initialize(rootPath);
        addTearDown(() => coordinator.close());

        await coordinator.index();
        final index = await coordinator.openIndex();
        addTearDown(() => index.close());

        final results = await index.findByName('Greeter');
        expect(results, isNotEmpty);
        expect(results.first.name, equals('Greeter'));

        final search = await index.searchLexical('greeting');
        expect(search, isNotEmpty);
      },
    );
  });
}
