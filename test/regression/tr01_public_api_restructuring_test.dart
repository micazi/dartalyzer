import 'dart:io';

import 'package:dartalyzer/dartalyzer.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('Public API Restructuring & CLI Readiness', () {
    late Directory tempDir;
    late String rootPath;
    late File mainDartFile;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('dartalyzer_api_test_');
      rootPath = tempDir.path;

      // Create pubspec.yaml
      File(p.join(rootPath, 'pubspec.yaml')).writeAsStringSync('''
name: api_pkg
version: 1.0.0
environment:
  sdk: ">=3.0.0 <4.0.0"
dependencies:
  meta: ^1.10.0
''');

      // Create lib/main.dart
      final libDir = Directory(p.join(rootPath, 'lib'))..createSync();
      mainDartFile = File(p.join(libDir.path, 'main.dart'))
        ..writeAsStringSync('''
class BaseService {
  void init() => print('init');
}

class UserService extends BaseService {
  @override
  void init() => print('user init');

  void login() {
    init();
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
      '1. openIndex() on non-existent database throws IndexNotFoundException',
      () async {
        final coordinator = await DartalyzerCoordinator.open(rootPath);
        addTearDown(() => coordinator.close());

        expect(
          () => coordinator.openIndex(),
          throwsA(isA<IndexNotFoundException>()),
        );
      },
    );

    test('2. getIndexStatus() distinguishes missing vs built index', () async {
      final coordinator = await DartalyzerCoordinator.open(rootPath);
      addTearDown(() => coordinator.close());

      // Before build
      final statusBefore = await coordinator.getIndexStatus();
      expect(statusBefore.exists, isFalse);
      expect(statusBefore.status, equals(ProcessingStatus.missing));
      expect(statusBefore.freshness, equals(Freshness.stale));
      expect(statusBefore.completeness, equals(Completeness.empty));
      expect(statusBefore.isHealthy, isFalse);

      // Build index
      final index = await coordinator.buildIndex();
      await index.close();

      // After build
      final statusAfter = await coordinator.getIndexStatus();
      expect(statusAfter.exists, isTrue);
      expect(statusAfter.status, equals(ProcessingStatus.ready));
      expect(statusAfter.freshness, equals(Freshness.current));
      expect(statusAfter.completeness, equals(Completeness.complete));
      expect(statusAfter.fileCount, equals(1));
      expect(statusAfter.symbolCount, greaterThan(0));
      expect(statusAfter.isHealthy, isTrue);
    });

    test(
      '3. refresh() detects code changes without mutating SQLite index',
      () async {
        final coordinator = await DartalyzerCoordinator.open(rootPath);
        addTearDown(() => coordinator.close());

        // Initial analysis
        await coordinator.analyze();
        expect(coordinator.analysisSnapshot, isNotNull);

        // Refresh with no changes -> skipped
        final refresh1 = await coordinator.refresh();
        expect(refresh1.isSuccess, isTrue);
        expect(refresh1.skippedStages, contains('analysis_engine'));

        // Wait a moment for distinct timestamp and edit main.dart
        await Future<void>.delayed(const Duration(milliseconds: 50));
        mainDartFile.writeAsStringSync('''
class BaseService {
  void init() => print('init modified');
}
''');

        // Refresh now MUST detect changed inputs and re-analyze
        final refresh2 = await coordinator.refresh();
        expect(refresh2.isSuccess, isTrue);
        expect(refresh2.updatedStages, contains('analysis_engine'));

        // Persistent index still does not exist
        final indexStatus = await coordinator.getIndexStatus();
        expect(indexStatus.exists, isFalse);
      },
    );

    test('4. Incremental reconcile preserves Completeness.complete', () async {
      final coordinator = await DartalyzerCoordinator.open(rootPath);
      addTearDown(() => coordinator.close());

      final initialIndex = await coordinator.buildIndex();
      expect(initialIndex.metadata.completeness, equals(Completeness.complete));
      await initialIndex.close();

      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Append method to main.dart (1 modified file in a complete index)
      mainDartFile.writeAsStringSync('''
class BaseService {
  void init() => print('init');
}

class UserService extends BaseService {
  @override
  void init() => print('user init');

  void login() {
    init();
  }

  void logout() {
    print('logout');
  }
}
''');

      final recon = await coordinator.reconcile();
      expect(recon.isSuccess, isTrue);
      expect(recon.updatedFiles, contains('lib/main.dart'));

      // Crucial: Must remain Completeness.complete, NOT demoted to partial!
      expect(recon.metadata.completeness, equals(Completeness.complete));
      expect(recon.metadata.freshness, equals(Freshness.current));
    });

    test(
      '5. Path normalization: absolute paths resolve safely within rootPath',
      () async {
        final coordinator = await DartalyzerCoordinator.open(rootPath);
        addTearDown(() => coordinator.close());

        final index = await coordinator.buildIndex();
        addTearDown(() => index.close());

        // Query with absolute path to lib/main.dart
        final absPath = p.normalize(mainDartFile.absolute.path);
        final symbols = await index.findInFile(absPath);
        expect(symbols, isNotEmpty);
        expect(symbols.any((s) => s.name == 'UserService'), isTrue);

        // Reconcile with absolute path hint
        final recon = await coordinator.reconcile(pathHints: [absPath]);
        expect(recon.isSuccess, isTrue);

        // Query outside rootPath throws ArgumentError
        expect(
          () => PathHelper.toProjectRelative(
            '/some/random/outside/path.dart',
            projectRoot: rootPath,
          ),
          throwsArgumentError,
        );
      },
    );

    test('6. Query bounds and pagination on DartalyzerIndex', () async {
      final coordinator = await DartalyzerCoordinator.open(rootPath);
      addTearDown(() => coordinator.close());

      final index = await coordinator.buildIndex();
      addTearDown(() => index.close());

      final baseSyms = await index.findByName('BaseService');
      expect(baseSyms, isNotEmpty);
      final baseId = baseSyms.first.id;

      // Subclasses with limit = 1
      final subs = await index.getSubclasses(baseId, limit: 1, offset: 0);
      expect(subs.length, equals(1));

      // Diagnostics with bounds
      final diags = await index.getDiagnostics(limit: 5, offset: 0);
      expect(diags, isEmpty);

      // Lexical search with bounds
      final hits = await index.searchLexical('Base', limit: 1, offset: 0);
      expect(hits.length, equals(1));
      expect(hits.first.symbol.name, equals('BaseService'));
    });

    test('7. coordinator.close() is idempotent and cleans up queue', () async {
      final coordinator = await DartalyzerCoordinator.open(rootPath);
      await coordinator.buildIndex();

      await coordinator.close();
      expect(coordinator.isClosed, isTrue);

      // Second close call is safe and idempotent
      await coordinator.close();

      // Operations on closed coordinator throw CoordinatorException
      expect(() => coordinator.analyze(), throwsA(isA<CoordinatorException>()));
    });
  });
}
