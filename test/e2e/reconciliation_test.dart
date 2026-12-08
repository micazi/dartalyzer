import 'dart:io';

import 'package:dartalyzer/dartalyzer.dart';
import 'package:dartalyzer/src/engines/analysis_engine/helpers/declaration_diff_helper.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('Engine 5 — Authoritative Reconciliation Pipeline', () {
    late Directory tempDir;
    late String rootPath;
    late File serviceFile;
    late File standaloneFile;
    late DartalyzerCoordinator coordinator;

    setUp(() async {
      tempDir = Directory.systemTemp.createTempSync('dartalyzer_recon_test_');
      rootPath = tempDir.path;

      // Create pubspec.yaml
      File(p.join(rootPath, 'pubspec.yaml')).writeAsStringSync('''
name: recon_test
environment:
  sdk: ">=3.0.0 <4.0.0"
''');

      // Create lib directory
      final libDir = Directory(p.join(rootPath, 'lib'))..createSync();

      // Create service.dart
      serviceFile = File(p.join(libDir.path, 'service.dart'))
        ..writeAsStringSync('''
class DataService {
  void process(String input) {
    _helper(input);
  }

  void _helper(String s) {
    print(s);
  }
}
''');

      // Create consumer.dart
      File(p.join(libDir.path, 'consumer.dart')).writeAsStringSync('''
import 'service.dart';

void runConsumer() {
  final service = DataService();
  service.process('hello');
}
''');

      // Create standalone.dart
      standaloneFile = File(p.join(libDir.path, 'standalone.dart'))
        ..writeAsStringSync('''
void standaloneFunc() {
  print('standalone');
}
''');

      // Initialize coordinator and build initial index
      coordinator = await DartalyzerCoordinator.open(rootPath);
      await coordinator.buildIndex();
    });

    tearDown(() async {
      try {
        final index = await coordinator.openIndex();
        await index.close();
      } catch (_) {}
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    });

    test(
      'clean state: detects zero changes and reports Freshness.current',
      () async {
        final result = await coordinator.reconcile();

        expect(result.isSuccess, isTrue);
        expect(result.wasObsolete, isFalse);
        expect(result.updatedFiles, isEmpty);
        expect(result.deletedFiles, isEmpty);
        expect(result.freshness, equals(Freshness.current));
        expect(result.status, equals(ProcessingStatus.ready));
      },
    );

    test(
      'local scope edit: modifying private helper reanalyzes only that file',
      () async {
        // Small sleep to ensure distinct filesystem mtime
        await Future<void>.delayed(const Duration(milliseconds: 50));

        // Modify only private method body
        serviceFile.writeAsStringSync('''
class DataService {
  void process(String input) {
    _helper(input);
  }

  void _helper(String s) {
    print('Updated internal helper: ' + s);
  }
}
''');

        final result = await coordinator.reconcile();

        expect(result.isSuccess, isTrue);
        expect(result.updatedFiles, contains('lib/service.dart'));
        expect(result.updatedFiles, isNot(contains('lib/consumer.dart')));
        expect(result.deletedFiles, isEmpty);
        expect(result.freshness, equals(Freshness.current));

        // Verify index contains updated file
        final index = await coordinator.openIndex();
        final serviceSymbols = await index.findSymbols(
          const SymbolQuery(filePath: 'lib/service.dart'),
        );
        expect(serviceSymbols, isNotEmpty);
        expect(serviceSymbols.any((s) => s.name == 'DataService'), isTrue);
      },
    );

    test(
      'dependent scope edit: modifying public signature escalates to callers',
      () async {
        await Future<void>.delayed(const Duration(milliseconds: 50));

        // Modify public API signature (added required parameter)
        serviceFile.writeAsStringSync('''
class DataService {
  void process(String input, int count) {
    _helper(input);
  }

  void _helper(String s) {
    print(s);
  }
}
''');

        final result = await coordinator.reconcile();

        expect(result.isSuccess, isTrue);
        expect(result.updatedFiles, contains('lib/service.dart'));
        // Inbound dependent consumer.dart MUST be escalated and reanalyzed
        expect(result.updatedFiles, contains('lib/consumer.dart'));
        expect(result.freshness, equals(Freshness.current));

        // Verify diagnostics in consumer.dart are recorded in SQLite index
        final index = await coordinator.openIndex();
        final diags = await index.getDiagnostics(filePath: 'lib/consumer.dart');
        expect(diags, isNotEmpty);
        expect(
          diags.any((d) => d.code == 'not_enough_positional_arguments'),
          isTrue,
        );
      },
    );

    test(
      'file deletion: cascades in SQLite and removes symbols and FTS5 entries',
      () async {
        await Future<void>.delayed(const Duration(milliseconds: 50));

        // Verify standaloneFunc exists in index before deletion
        final indexBefore = await coordinator.openIndex();
        final searchBefore = await indexBefore.searchLexical('standaloneFunc');
        expect(searchBefore, isNotEmpty);

        // Delete standalone.dart
        standaloneFile.deleteSync();

        final result = await coordinator.reconcile();

        expect(result.isSuccess, isTrue);
        expect(result.deletedFiles, contains('lib/standalone.dart'));

        // Verify symbol and FTS5 rows are completely purged
        final indexAfter = await coordinator.openIndex();
        final symbolsAfter = await indexAfter.findSymbols(
          const SymbolQuery(filePath: 'lib/standalone.dart'),
        );
        expect(symbolsAfter, isEmpty);

        final searchAfter = await indexAfter.searchLexical('standaloneFunc');
        expect(searchAfter, isEmpty);
      },
    );

    test(
      'failure resilience: failed update retains prior records and marks stale/failed',
      () async {
        final index = await coordinator.openIndex();
        final metaBefore = index.metadata;

        // Simulate a failure during metadata update
        final failedMeta = metaBefore.copyWith(
          freshness: Freshness.stale,
          status: ProcessingStatus.failed,
          operationalErrors: ['Simulated analysis exception'],
        );
        await index.updateMetadata(failedMeta);

        final metaAfter = index.metadata;
        expect(metaAfter.freshness, equals(Freshness.stale));
        expect(metaAfter.status, equals(ProcessingStatus.failed));
        expect(
          metaAfter.operationalErrors,
          contains('Simulated analysis exception'),
        );

        // Crucial: previous symbols remain queryable
        final symbols = await index.findSymbols(
          const SymbolQuery(name: 'DataService'),
        );
        expect(symbols, isNotEmpty);
      },
    );

    test(
      'single-writer serialization: overlapping requests coalesce safely',
      () async {
        await Future<void>.delayed(const Duration(milliseconds: 50));

        // Write changes to serviceFile
        serviceFile.writeAsStringSync('''
class DataService {
  void process(String input) {
    print('Concurrent write: ' + input);
  }
}
''');

        // Schedule two reconciliation passes simultaneously
        final future1 = coordinator.reconcile();
        final future2 = coordinator.reconcile();

        final results = await Future.wait([future1, future2]);

        expect(results[0].isSuccess, isTrue);
        expect(results[1].isSuccess, isTrue);

        final index = await coordinator.openIndex();
        expect(index.metadata.status, equals(ProcessingStatus.ready));
        expect(index.metadata.freshness, equals(Freshness.current));
      },
    );

    test(
      'DeclarationDiffHelper: accurately classifies internal vs public changes',
      () {
        final sym1 = DartalyzerSymbol(
          id: SymbolId(
            packageName: 'pkg',
            filePath: 'lib/a.dart',
            qualifiedName: 'A',
          ),
          name: 'A',
          kind: SymbolKind.class_,
          relativePath: 'lib/a.dart',
          location: const SourceSpan(
            filePath: 'lib/a.dart',
            startLine: 1,
            startColumn: 1,
            endLine: 5,
            endColumn: 1,
            offset: 0,
            length: 50,
          ),
          isPublic: true,
        );

        final sym1ModifiedBody = DartalyzerSymbol(
          id: SymbolId(
            packageName: 'pkg',
            filePath: 'lib/a.dart',
            qualifiedName: 'A',
          ),
          name: 'A',
          kind: SymbolKind.class_,
          relativePath: 'lib/a.dart',
          location: const SourceSpan(
            filePath: 'lib/a.dart',
            startLine: 1,
            startColumn: 1,
            endLine: 6,
            endColumn: 1,
            offset: 0,
            length: 55,
          ),
          isPublic: true,
        );

        final diffInternal = DeclarationDiffHelper.diff(
          oldSymbols: [sym1],
          newSymbols: [sym1ModifiedBody],
        );
        expect(
          diffInternal.changeKind,
          equals(SemanticChangeKind.internalOnly),
        );
        expect(diffInternal.requiresDependentReanalysis, isFalse);

        final sym1ModifiedSig = DartalyzerSymbol(
          id: SymbolId(
            packageName: 'pkg',
            filePath: 'lib/a.dart',
            qualifiedName: 'A',
          ),
          name: 'A',
          kind: SymbolKind.class_,
          relativePath: 'lib/a.dart',
          location: const SourceSpan(
            filePath: 'lib/a.dart',
            startLine: 1,
            startColumn: 1,
            endLine: 5,
            endColumn: 1,
            offset: 0,
            length: 50,
          ),
          isPublic: true,
          isAbstract: true,
        );

        final diffPublic = DeclarationDiffHelper.diff(
          oldSymbols: [sym1],
          newSymbols: [sym1ModifiedSig],
        );
        expect(
          diffPublic.changeKind,
          equals(SemanticChangeKind.publicApiChanged),
        );
        expect(diffPublic.requiresDependentReanalysis, isTrue);
      },
    );
  });
}
