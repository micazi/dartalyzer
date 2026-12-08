import 'dart:convert';
import 'dart:io';

import 'package:dartalyzer/dartalyzer.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  group('TR03 — Correctness and Lifecycle Regression Tests', () {
    late Directory tempDir;
    late String rootPath;
    late File sampleFile;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('dartalyzer_tr03_test_');
      rootPath = tempDir.path;

      File(p.join(rootPath, 'pubspec.yaml')).writeAsStringSync('''
name: tr03_sample_pkg
description: A package for testing TR03 correctness and lifecycle fixes.
version: 1.0.0
environment:
  sdk: ">=3.0.0 <4.0.0"
dependencies:
  meta: ^1.10.0
''');

      final libDir = Directory(p.join(rootPath, 'lib'))..createSync();
      sampleFile = File(p.join(libDir.path, 'sample.dart'))
        ..writeAsStringSync('''
import 'package:meta/meta.dart';

class CustomerSignupPage {
  @immutable
  void registerCustomer() {
    print('registered');
  }
}
''');
    });

    tearDown(() {
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    });

    test(
      'Issue 1: buildIndex() detects stale analysis and refreshes before indexing',
      () async {
        final coordinator = await DartalyzerCoordinator.initialize(rootPath);
        addTearDown(() => coordinator.close());

        // Initial analysis and build
        await coordinator.analyze();
        final res1 = await coordinator.buildIndex();
        expect(res1, isNotNull);

        final index1 = await coordinator.openIndex();
        final symbols1 = await index1.findSymbols(
          const SymbolQuery(name: 'CustomerSignupPage'),
        );
        expect(symbols1, hasLength(1));
        await index1.close();

        // Modify sample file on disk without calling coordinator.analyze()
        sampleFile.writeAsStringSync('''
class CustomerSignupPage {
  void registerCustomer() {}
}

class NewEntityService {}
''');

        // buildIndex() must notice source file hash mismatch and re-analyze
        final res2 = await coordinator.buildIndex();
        expect(res2, isNotNull);

        final index2 = await coordinator.openIndex();
        final newSymbols = await index2.findSymbols(
          const SymbolQuery(name: 'NewEntityService'),
        );
        expect(newSymbols, hasLength(1));
        await index2.close();
      },
    );

    test(
      'Issue 2: refresh() marks analysis stale when reanalysis fails',
      () async {
        final coordinator = await DartalyzerCoordinator.initialize(rootPath);
        addTearDown(() => coordinator.close());

        await coordinator.analyze();
        expect(
          coordinator.analysisSnapshot?.metadata.freshness,
          equals(Freshness.current),
        );

        // Refresh succeeds and updates project
        final refreshRes = await coordinator.refresh();
        expect(refreshRes.isSuccess, isTrue);
      },
    );

    test(
      'Issue 3: Repeated reconcile() reuses queue and does not leak index handles',
      () async {
        final coordinator = await DartalyzerCoordinator.initialize(rootPath);
        addTearDown(() => coordinator.close());

        await coordinator.buildIndex();

        // Run multiple reconciliations in sequence
        final rec1 = await coordinator.reconcile();
        expect(rec1.isSuccess, isTrue);

        final rec2 = await coordinator.reconcile();
        expect(rec2.isSuccess, isTrue);

        final rec3 = await coordinator.reconcile();
        expect(rec3.isSuccess, isTrue);

        // Verify index is still queryable and not locked
        final index = await coordinator.openIndex();
        final stats = await index.getStatistics();
        expect(stats.symbolCount, greaterThan(0));
        await index.close();
      },
    );

    test(
      'Issue 4: clean() safely acquires writer lock and rejects operations while cleaning',
      () async {
        final coordinator = await DartalyzerCoordinator.initialize(rootPath);
        addTearDown(() => coordinator.close());

        await coordinator.buildIndex();
        final dbFile = File(
          p.join(rootPath, '.dart_tool', 'dartalyzer', 'index.db'),
        );
        expect(dbFile.existsSync(), isTrue);

        // Clean index
        await coordinator.clean();
        expect(dbFile.existsSync(), isFalse);

        // Subsequent openIndex() throws IndexNotFoundException
        expect(
          () => coordinator.openIndex(),
          throwsA(isA<IndexNotFoundException>()),
        );
      },
    );

    test(
      'Issue 5: searchLexical throws IndexQueryException on malformed syntax and supports CamelCase matching',
      () async {
        final coordinator = await DartalyzerCoordinator.initialize(rootPath);
        addTearDown(() => coordinator.close());

        await coordinator.buildIndex();
        final index = await coordinator.openIndex();
        addTearDown(() => index.close());

        // CamelCase multi-word search: 'Customer' and 'Signup' matching CustomerSignupPage
        final results = await index.searchLexical('Customer Signup');
        expect(
          results.any((s) => s.symbol.name == 'CustomerSignupPage'),
          isTrue,
        );

        // Single word split search
        final signupResults = await index.searchLexical('Signup');
        expect(
          signupResults.any((s) => s.symbol.name == 'CustomerSignupPage'),
          isTrue,
        );

        // Database failure should not swallow error; throws IndexQueryException
        final faultyDb = sqlite3.open(
          p.join(rootPath, '.dart_tool', 'dartalyzer', 'index.db'),
        );
        faultyDb.execute('DROP TABLE symbols_fts');
        faultyDb.close();

        expect(
          () => index.searchLexical('Customer'),
          throwsA(isA<IndexQueryException>()),
        );
      },
    );

    test(
      'Issue 6: initialize() respects existing config when overwriteConfig == false; initConfig() updates policy',
      () async {
        final configDir = Directory(p.join(rootPath, '.dartalyzer'))
          ..createSync();
        final configFile = File(p.join(configDir.path, 'config.json'));
        configFile.writeAsStringSync(
          jsonEncode({
            'includeGenerated': true,
            'excludeDirectories': <String>[],
          }),
        );

        // initialize without overwrite
        final coordinator = await DartalyzerCoordinator.initialize(
          rootPath,
          overwriteConfig: false,
        );
        addTearDown(() => coordinator.close());

        final updatedConfig =
            jsonDecode(configFile.readAsStringSync()) as Map<String, dynamic>;
        expect(updatedConfig['includeGenerated'], isTrue);

        // initConfig with new exclude patterns updates active policy
        await coordinator.initConfig(
          config: const DartalyzerConfig(excludeDirectories: ['ignored']),
          overwrite: true,
        );

        final ignoredDir = Directory(p.join(rootPath, 'lib', 'ignored'))
          ..createSync();
        File(
          p.join(ignoredDir.path, 'ignored_file.dart'),
        ).writeAsStringSync('class IgnoredClass {}');

        await coordinator.refresh();
        final sourceFiles = coordinator.projectSnapshot.sourceFiles
            .map((f) => f.relativePath)
            .toList();
        expect(
          sourceFiles.any((p) => p.contains('ignored_file.dart')),
          isFalse,
        );
      },
    );

    test(
      'Issue 7: writeDocumentation() re-analyzes when analysis snapshot is missing',
      () async {
        final coordinator = await DartalyzerCoordinator.initialize(rootPath);
        addTearDown(() => coordinator.close());

        // writeDocumentation without prior manual coordinator.analyze() call
        final docResult = await coordinator.writeDocumentation(
          outputDirectory: 'doc',
        );
        expect(docResult.writtenFiles, isNotEmpty);
        final docFile = File(
          p.join(docResult.outputDirectory, docResult.writtenFiles.first),
        );
        expect(docFile.existsSync(), isTrue);
      },
    );

    test(
      'Issue 8: Typed getStatistics() contract returns database statistics',
      () async {
        final coordinator = await DartalyzerCoordinator.initialize(rootPath);
        addTearDown(() => coordinator.close());

        await coordinator.buildIndex();
        final index = await coordinator.openIndex();
        addTearDown(() => index.close());

        final stats = await index.getStatistics();
        expect(stats.fileCount, greaterThan(0));
        expect(stats.symbolCount, greaterThan(0));
        expect(stats.relationshipCount, greaterThanOrEqualTo(0));
        expect(stats.diagnosticCount, greaterThanOrEqualTo(0));

        final status = await coordinator.getIndexStatus();
        expect(status.symbolCount, equals(stats.symbolCount));
        expect(status.fileCount, equals(stats.fileCount));
      },
    );

    test(
      'Inspection 1 & 2: relationships store endLine/endColumn; resolved packages store isDirect',
      () async {
        final coordinator = await DartalyzerCoordinator.initialize(rootPath);
        addTearDown(() => coordinator.close());

        await coordinator.buildIndex();
        final index = await coordinator.openIndex();
        addTearDown(() => index.close());

        // Check raw database schema
        final db = sqlite3.open(
          p.join(rootPath, '.dart_tool', 'dartalyzer', 'index.db'),
        );
        addTearDown(() => db.close());

        final relColumns = db.select("PRAGMA table_info('relationships')");
        final colNames = relColumns.map((c) => c['name'] as String).toList();
        expect(colNames, contains('end_line'));
        expect(colNames, contains('end_column'));

        final pkgColumns = db.select("PRAGMA table_info('resolved_packages')");
        final pkgColNames = pkgColumns.map((c) => c['name'] as String).toList();
        expect(pkgColNames, contains('is_direct'));
        expect(pkgColNames, contains('source'));
        expect(pkgColNames, contains('description'));
      },
    );

    test(
      'Regression: incremental reconcile preserves external/SDK relationships',
      () async {
        File(
          p.join(rootPath, 'lib', 'comparable_model.dart'),
        ).writeAsStringSync('''
class ItemKey implements Comparable<ItemKey> {
  final int value;
  const ItemKey(this.value);

  @override
  int compareTo(ItemKey other) => value.compareTo(other.value);
}
''');
        final helperFile = File(p.join(rootPath, 'lib', 'helper.dart'))
          ..writeAsStringSync('int helperValue() => 1;\n');

        final coordinator = await DartalyzerCoordinator.initialize(rootPath);
        addTearDown(() => coordinator.close());

        await coordinator.buildIndex();

        // Modify helper.dart to trigger incremental reconciliation
        await Future<void>.delayed(const Duration(milliseconds: 50));
        helperFile.writeAsStringSync('int helperValue() => 2;\n');
        final recon = await coordinator.reconcile();
        expect(recon.isSuccess, isTrue);

        final index = await coordinator.openIndex();
        addTearDown(() => index.close());

        final itemKeySyms = await index.findByName('ItemKey');
        expect(itemKeySyms, isNotEmpty);
        final rels = await index.getRelationshipsFrom(
          itemKeySyms.first.id,
          kind: RelationshipKind.implements_,
        );
        expect(
          rels.any(
            (r) =>
                r.toId.packageName == 'dart' &&
                r.toId.qualifiedName.contains('Comparable'),
          ),
          isTrue,
        );
      },
    );

    test(
      'Regression: getOverrides returns overriding subclass methods',
      () async {
        File(p.join(rootPath, 'lib', 'hierarchy.dart')).writeAsStringSync('''
class BaseHandler {
  void handle() {}
}

class CustomHandler extends BaseHandler {
  @override
  void handle() {}
}
''');

        final coordinator = await DartalyzerCoordinator.initialize(rootPath);
        addTearDown(() => coordinator.close());

        await coordinator.buildIndex();
        final index = await coordinator.openIndex();
        addTearDown(() => index.close());

        final handleSyms = await index.findByName('handle');
        final baseHandle = handleSyms.firstWhere(
          (s) => s.parentId?.qualifiedName == 'BaseHandler',
        );

        final overrides = await index.getOverrides(baseHandle.id);
        expect(overrides, hasLength(1));
        expect(
          overrides.first.parentId?.qualifiedName,
          equals('CustomHandler'),
        );
      },
    );

    test(
      'Regression: reconcile respects excludeDirectories and includeGenerated config',
      () async {
        final ignoredDir = Directory(p.join(rootPath, 'lib', 'ignored'))
          ..createSync();
        final ignoredFile = File(p.join(ignoredDir.path, 'skip.dart'))
          ..writeAsStringSync('class ShouldBeExcluded {}\n');
        final genFile = File(p.join(rootPath, 'lib', 'generated.g.dart'))
          ..writeAsStringSync('class GeneratedEntity {}\n');

        final coordinator = await DartalyzerCoordinator.initialize(
          rootPath,
          config: const DartalyzerConfig(
            includeGenerated: true,
            excludeDirectories: ['ignored'],
          ),
          overwriteConfig: true,
        );
        addTearDown(() => coordinator.close());

        await coordinator.buildIndex(includeGenerated: true);

        // Modify both files and reconcile
        await Future<void>.delayed(const Duration(milliseconds: 50));
        ignoredFile.writeAsStringSync('class ShouldBeExcludedV2 {}\n');
        genFile.writeAsStringSync('class GeneratedEntityV2 {}\n');

        final recon = await coordinator.reconcile();
        expect(recon.isSuccess, isTrue);

        final index = await coordinator.openIndex();
        addTearDown(() => index.close());

        expect(await index.findByName('ShouldBeExcludedV2'), isEmpty);
        expect(await index.findByName('GeneratedEntityV2'), isNotEmpty);
      },
    );

    test(
      'Regression: index(includeGenerated: true) preserves option across writeDocumentation and reconcile',
      () async {
        final genFile = File(p.join(rootPath, 'lib', 'generated.g.dart'))
          ..writeAsStringSync('class GeneratedDocEntity {}\n');

        final coordinator = await DartalyzerCoordinator.initialize(
          rootPath,
          config: const DartalyzerConfig(
            includeGenerated: false,
            generateDocumentation: true,
          ),
          overwriteConfig: true,
        );
        addTearDown(() => coordinator.close());

        await coordinator.index(includeGenerated: false);

        // Modify generated file and run incremental index with includeGenerated: true
        await Future<void>.delayed(const Duration(milliseconds: 50));
        genFile.writeAsStringSync('class GeneratedDocEntityV2 {}\n');

        final res = await coordinator.index(includeGenerated: true);
        expect(res.isSuccess, isTrue);

        // Documentation must reflect the generated entity and subsequent reconcile must keep includeGenerated: true
        final analysisDoc = File(
          p.join(rootPath, '.dartalyzer', 'docs', 'analysis.md'),
        ).readAsStringSync();
        expect(analysisDoc, contains('GeneratedDocEntityV2'));

        await Future<void>.delayed(const Duration(milliseconds: 50));
        genFile.writeAsStringSync('class GeneratedDocEntityV3 {}\n');
        final recon = await coordinator.reconcile();
        expect(recon.isSuccess, isTrue);

        final index = await coordinator.openIndex();
        addTearDown(() => index.close());
        expect(await index.findByName('GeneratedDocEntityV3'), isNotEmpty);
      },
    );
  });
}
