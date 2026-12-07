import 'dart:io';

import 'package:dartalyzer/dartalyzer.dart';
import 'package:dartalyzer/src/engines/analysis_engine/analysis_engine.dart';
import 'package:dartalyzer/src/engines/index_engine/index_engine.dart';
import 'package:dartalyzer/src/engines/project_engine/project_engine.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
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

  String fixture(String name) => fixtures.fixture(name);
  group('Engine 3 — Index Engine (In-Memory Isolation)', () {
    late DartalyzerProject project;
    late DartalyzerAnalysisSnapshot analysis;
    late Database inMemoryDb;
    late DartalyzerIndex index;

    setUp(() async {
      project = await DartalyzerProject.open(fixture('basic_dart_package'));
      analysis = await DartalyzerAnalysisEngine.analyze(project.snapshot);
      inMemoryDb = sqlite3.openInMemory();
      index = await DartalyzerIndexEngine.build(
        project: project.snapshot,
        analysis: analysis,
        customDb: inMemoryDb,
      );
    });

    tearDown(() async {
      await index.close();
    });

    test(
      'initializes schema and compiles snapshots into SQLite tables',
      () async {
        final meta = index.metadata;
        expect(meta.status, equals(ProcessingStatus.ready));
        expect(meta.freshness, equals(Freshness.current));
        expect(meta.completeness, equals(Completeness.complete));
        expect(meta.generationId, equals(analysis.metadata.generationId));

        // Verify files table populated
        final files = inMemoryDb.select('SELECT * FROM files');
        expect(files, isNotEmpty);
        expect(files.any((f) => f['path'] == 'lib/basic.dart'), isTrue);

        // Verify declared dependencies populated
        final deps = await index.getDeclaredDependencies();
        expect(deps, isNotEmpty);

        // Verify symbols populated
        final symbols = inMemoryDb.select('SELECT * FROM symbols');
        expect(symbols, isNotEmpty);

        // Verify relationships populated
        final rels = inMemoryDb.select('SELECT * FROM relationships');
        expect(rels, isNotEmpty);
      },
    );

    test('looks up symbol by exact canonical SymbolId', () async {
      final allSymbols = await index.findSymbols(const SymbolQuery());
      expect(allSymbols, isNotEmpty);

      final first = allSymbols.first;
      final retrieved = await index.getSymbol(first.id);

      expect(retrieved, isNotNull);
      expect(retrieved!.id, equals(first.id));
      expect(retrieved.name, equals(first.name));
      expect(retrieved.kind, equals(first.kind));
      expect(retrieved.relativePath, equals(first.relativePath));
      expect(retrieved.location.startLine, equals(first.location.startLine));
    });

    test('filters symbols by name, kind, file, and visibility', () async {
      // Filter by name
      final helloMatches = await index.findByName('hello');
      expect(helloMatches, isNotEmpty);
      expect(helloMatches.first.name, equals('hello'));

      // Filter by kind
      final functions = await index.findByKind(SymbolKind.function_);
      expect(functions, isNotEmpty);
      expect(functions.every((f) => f.kind == SymbolKind.function_), isTrue);

      // Filter by file path
      final fileSymbols = await index.findInFile('lib/basic.dart');
      expect(fileSymbols, isNotEmpty);
      expect(
        fileSymbols.every((s) => s.relativePath == 'lib/basic.dart'),
        isTrue,
      );

      // Filter by public
      final publicSymbols = await index.findSymbols(
        const SymbolQuery(isPublic: true),
      );
      expect(publicSymbols, isNotEmpty);
      expect(publicSymbols.every((s) => s.isPublic), isTrue);
    });

    test('executes lexical full-text search via FTS5', () async {
      // Exact prefix search
      final results = await index.searchLexical('hel');
      expect(results, isNotEmpty);
      expect(results.first.symbol.name, equals('hello'));
      expect(results.first.matchSnippet, isNotNull);
      expect(results.first.rank, isNotNull);

      // Non-matching query returns empty list
      final noMatch = await index.searchLexical('nonexistenttokenxyz');
      expect(noMatch, isEmpty);
    });

    test('traverses relationships and call sites', () async {
      final hello = (await index.findByName('hello')).first;

      // Query relationships from or to
      final outgoing = await index.getRelationshipsFrom(hello.id);
      expect(outgoing, isA<List<DartalyzerRelationship>>());

      final incoming = await index.getRelationshipsTo(hello.id);
      expect(incoming, isA<List<DartalyzerRelationship>>());
    });

    test(
      'rebuilds cleanly without duplicate records or key collisions',
      () async {
        // Rebuilding into the same DB should overwrite cleanly
        final rebuiltIndex = await DartalyzerIndexEngine.build(
          project: project.snapshot,
          analysis: analysis,
          customDb: inMemoryDb,
        );

        final symCountRow = inMemoryDb.select(
          'SELECT COUNT(*) as c FROM symbols',
        );
        expect(symCountRow.first['c'], equals(analysis.symbols.length));
        expect(rebuiltIndex.metadata.status, equals(ProcessingStatus.ready));
      },
    );
  });

  group(
    'Engine 3 — Index Engine (Filesystem Persistence & API Integration)',
    () {
      late Directory tempDir;

      setUp(() async {
        tempDir = await Directory.systemTemp.createTemp(
          'dartalyzer_index_test_',
        );
      });

      tearDown(() async {
        if (tempDir.existsSync()) {
          await tempDir.delete(recursive: true);
        }
      });

      test(
        'DartalyzerIndexEngine.build() creates SQLite database on disk',
        () async {
          final project = await DartalyzerProject.open(
            fixture('basic_dart_package'),
          );
          final analysis = await DartalyzerAnalysisEngine.analyze(
            project.snapshot,
          );
          final index = await DartalyzerIndexEngine.build(
            project: project.snapshot,
            analysis: analysis,
          );
          addTearDown(() => index.close());

          expect(index.metadata.status, equals(ProcessingStatus.ready));

          final dbPath = p.join(
            project.rootPath,
            '.dart_tool',
            'dartalyzer',
            'index.db',
          );
          expect(File(dbPath).existsSync(), isTrue);

          // Open existing index from disk
          final opened = await DartalyzerIndexEngine.open(project.rootPath);
          addTearDown(() => opened.close());
          expect(opened.metadata.status, equals(ProcessingStatus.ready));
          expect(
            opened.metadata.generationId,
            equals(index.metadata.generationId),
          );
        },
      );

      test(
        'DartalyzerProject Itself indexes and traverses complex relationships',
        () async {
          final project = await DartalyzerProject.open('.');
          final inMemoryDb = sqlite3.openInMemory();
          final analysis = await DartalyzerAnalysisEngine.analyze(
            project.snapshot,
          );

          final index = await DartalyzerIndexEngine.build(
            project: project.snapshot,
            analysis: analysis,
            customDb: inMemoryDb,
          );
          addTearDown(() => index.close());

          // SymbolId implements Comparable
          final symbolIdSyms = await index.findByName('SymbolId');
          expect(symbolIdSyms, isNotEmpty);
          final symbolId = symbolIdSyms.first;

          final rels = await index.getRelationshipsFrom(symbolId.id);
          expect(
            rels.any((r) => r.kind == RelationshipKind.implements_),
            isTrue,
          );

          // Traversal callers & callees
          final callers = await index.getCallers(symbolId.id);
          expect(callers, isA<List<DartalyzerSymbol>>());
        },
      );
    },
  );
}
