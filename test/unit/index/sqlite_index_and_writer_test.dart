import 'dart:io';

import 'package:dartalyzer/dartalyzer.dart';
import 'package:dartalyzer/src/engines/analysis_engine/analysis_engine.dart';
import 'package:dartalyzer/src/engines/index_engine/index_engine.dart';
import 'package:dartalyzer/src/engines/project_engine/project_engine.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('dartalyzer_idx_unit_');
    File(p.join(tempDir.path, 'pubspec.yaml')).writeAsStringSync('''
name: idx_pkg
environment:
  sdk: "^3.13.4"
dependencies:
  path: ^1.9.0
''');
    Directory(p.join(tempDir.path, 'lib')).createSync();
    File(p.join(tempDir.path, 'lib', 'models.dart')).writeAsStringSync('''
abstract class BaseRepo {
  String load();
}

class CustomerSignupService extends BaseRepo {
  @override
  String load() => 'ok';
}
''');
    File(p.join(tempDir.path, 'lib', 'consumer.dart')).writeAsStringSync('''
import 'models.dart';

String runSignup() {
  final svc = CustomerSignupService();
  return svc.load();
}
''');
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test(
    'IndexWriter and SqliteIndex support full query surface and stats',
    () async {
      final project = await DartalyzerProject.open(tempDir.path);
      final analysis = await DartalyzerAnalysisEngine.analyze(project.snapshot);
      final db = sqlite3.openInMemory();
      final index = await DartalyzerIndexEngine.build(
        project: project.snapshot,
        analysis: analysis,
        customDb: db,
      );
      addTearDown(() => index.close());

      final stats = await index.getStatistics();
      expect(stats.fileCount, equals(2));
      expect(stats.symbolCount, greaterThan(0));
      expect(stats.relationshipCount, greaterThan(0));
      expect(stats.toJson()['file_count'], equals(2));

      // Symbol queries
      final svcList = await index.findByName('CustomerSignupService');
      expect(svcList, hasLength(1));
      final svc = svcList.first;
      expect(await index.getSymbol(svc.id), isNotNull);
      expect(await index.findByKind(SymbolKind.class_), isNotEmpty);
      expect(await index.findInFile('lib/models.dart'), isNotEmpty);
      expect(
        await index.findSymbols(
          const SymbolQuery(kind: SymbolKind.class_, isPublic: true, limit: 10),
        ),
        isNotEmpty,
      );

      // Hierarchy & call graph
      final superCls = await index.getSuperclass(svc.id);
      expect(superCls?.name, equals('BaseRepo'));
      expect(await index.getSubclasses(superCls!.id), hasLength(1));

      final loadMethod = (await index.findByName('load')).firstWhere(
        (s) => s.id.canonicalValue.contains('CustomerSignupService'),
      );
      expect(await index.getCallers(loadMethod.id), isNotEmpty);
      expect(await index.getCallSites(loadMethod.id), isNotEmpty);

      final runSignup = (await index.findByName('runSignup')).first;
      expect(await index.getCallees(runSignup.id), isNotEmpty);

      // Inbound files & declared dependencies
      expect(
        await index.getInboundFilesForFile('lib/models.dart'),
        contains('lib/consumer.dart'),
      );
      expect(
        await index.getInboundFilesForSymbols([loadMethod.id]),
        contains('lib/consumer.dart'),
      );
      final deps = await index.getDeclaredDependencies();
      expect(deps.map((d) => d.name), contains('path'));

      // CamelCase FTS5 search
      final searchHits = await index.searchLexical('Signup');
      expect(
        searchHits.any((h) => h.symbol.name == 'CustomerSignupService'),
        isTrue,
      );
      expect(
        await index.searchLexical('DefinitelyNonExistentSymbol12345'),
        isEmpty,
      );

      // Diagnostics
      expect(await index.getDiagnostics(), isEmpty);
    },
  );

  test(
    'applyIncrementalUpdate updates modified files and purges deleted files',
    () async {
      final project = await DartalyzerProject.open(tempDir.path);
      final analysis = await DartalyzerAnalysisEngine.analyze(project.snapshot);
      final db = sqlite3.openInMemory();
      final index = await DartalyzerIndexEngine.build(
        project: project.snapshot,
        analysis: analysis,
        customDb: db,
      );
      addTearDown(() => index.close());

      // Delete consumer.dart on disk & update models.dart
      File(p.join(tempDir.path, 'lib', 'consumer.dart')).deleteSync();
      File(p.join(tempDir.path, 'lib', 'models.dart')).writeAsStringSync('''
class UpdatedSignupService {
  void execute() {}
}
''');

      final updatedProj = await DartalyzerProject.open(tempDir.path);
      final updatedAnalysis = await DartalyzerAnalysisEngine.analyze(
        updatedProj.snapshot,
        targetFiles: ['lib/models.dart'],
      );
      final newMeta = updatedAnalysis.metadata.copyWith(generationId: 'gen_2');

      await index.applyIncrementalUpdate(
        updatedSourceFiles: updatedProj.sourceFiles,
        updatedAnalysis: updatedAnalysis,
        newMetadata: newMeta,
        deletedFiles: ['lib/consumer.dart'],
      );

      expect(await index.findByName('runSignup'), isEmpty);
      expect(await index.findByName('UpdatedSignupService'), isNotEmpty);
      expect(index.metadata.generationId, equals('gen_2'));
    },
  );

  test('throws StateError when querying a closed index', () async {
    final project = await DartalyzerProject.open(tempDir.path);
    final analysis = await DartalyzerAnalysisEngine.analyze(project.snapshot);
    final index = await DartalyzerIndexEngine.build(
      project: project.snapshot,
      analysis: analysis,
      customDb: sqlite3.openInMemory(),
    );
    await index.close();

    expect(() => index.searchLexical('Customer'), throwsStateError);
    expect(() => index.getStatistics(), throwsStateError);
  });

  test(
    'throws IndexQueryException when underlying tables are missing',
    () async {
      final project = await DartalyzerProject.open(tempDir.path);
      final analysis = await DartalyzerAnalysisEngine.analyze(project.snapshot);
      final db = sqlite3.openInMemory();
      final index = await DartalyzerIndexEngine.build(
        project: project.snapshot,
        analysis: analysis,
        customDb: db,
      );
      addTearDown(() => index.close());

      db.execute('DROP TABLE symbols_fts;');
      expect(
        () => index.searchLexical('Customer'),
        throwsA(isA<IndexQueryException>()),
      );

      db.execute('DROP TABLE symbols;');
      expect(() => index.getStatistics(), throwsA(isA<IndexQueryException>()));
    },
  );
}
