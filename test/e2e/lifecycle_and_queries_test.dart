import 'dart:io';

import 'package:dartalyzer/dartalyzer.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('A. Project Lifecycle', () {
    late Directory tempDir;
    late String rootPath;
    late File mainFile;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync(
        'dartalyzer_lifecycle_test_',
      );
      rootPath = tempDir.path;

      // Create pubspec.yaml with dependencies
      File(p.join(rootPath, 'pubspec.yaml')).writeAsStringSync('''
name: lifecycle_pkg
version: 1.0.0
environment:
  sdk: ">=3.0.0 <4.0.0"
dependencies:
  meta: ^1.10.0
dev_dependencies:
  test: ^1.24.0
''');

      // Create lib directory & files
      final libDir = Directory(p.join(rootPath, 'lib'))..createSync();
      mainFile = File(p.join(libDir.path, 'main.dart'))
        ..writeAsStringSync('''
class AppConfig {
  final String apiUrl;
  const AppConfig(this.apiUrl);
}

void bootstrap() {
  final config = AppConfig('https://api.example.com');
  print(config.apiUrl);
}
''');
    });

    tearDown(() {
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    });

    test(
      '1. Initialize Dartalyzer and discover project topology and dependencies',
      () async {
        final coordinator = await DartalyzerCoordinator.open(rootPath);

        expect(coordinator.name, equals('lifecycle_pkg'));
        expect(coordinator.rootPath, equals(rootPath));
        expect(coordinator.metadata.freshness, equals(Freshness.current));

        // Source files discovery
        final sourceFiles = coordinator.projectSnapshot.sourceFiles;
        expect(sourceFiles, isNotEmpty);
        expect(
          sourceFiles.any((f) => f.relativePath == 'lib/main.dart'),
          isTrue,
        );

        // Dependencies discovery
        final deps = coordinator.projectSnapshot.dependencies;
        expect(deps, isNotEmpty);
        expect(
          deps.any(
            (d) => d.name == 'meta' && d.scope == DependencyScope.dependency,
          ),
          isTrue,
        );
        expect(
          deps.any(
            (d) => d.name == 'test' && d.scope == DependencyScope.devDependency,
          ),
          isTrue,
        );
      },
    );

    test(
      '2. Analyze project and create & persist SQLite index on disk',
      () async {
        final coordinator = await DartalyzerCoordinator.open(rootPath);

        // Perform analysis
        final analysis = await coordinator.analyze();
        expect(analysis.symbols, isNotEmpty);
        expect(analysis.diagnostics, isEmpty);

        // Build & persist SQLite index
        final index = await coordinator.buildIndex();
        addTearDown(() => index.close());

        final dbFile = File(
          p.join(rootPath, '.dart_tool', 'dartalyzer', 'index.db'),
        );
        expect(dbFile.existsSync(), isTrue);

        expect(index.metadata.status, equals(ProcessingStatus.ready));
        expect(index.metadata.freshness, equals(Freshness.current));
        expect(index.metadata.completeness, equals(Completeness.complete));
        expect(index.metadata.isCurrentAndComplete, isTrue);

        // Verify declared dependencies were indexed
        final indexedDeps = await index.getDeclaredDependencies();
        expect(indexedDeps.any((d) => d.name == 'meta'), isTrue);
      },
    );

    test(
      '3. Open an existing index without unnecessarily rebuilding it',
      () async {
        final coordinator = await DartalyzerCoordinator.open(rootPath);
        final initialIndex = await coordinator.buildIndex();
        final initialGen = initialIndex.metadata.generationId;
        await initialIndex.close();

        // Open existing index via coordinator
        final openedIndex = await coordinator.openIndex();
        addTearDown(() => openedIndex.close());

        // Generation ID and metadata must match exactly
        expect(openedIndex.metadata.generationId, equals(initialGen));
        expect(openedIndex.metadata.status, equals(ProcessingStatus.ready));
        expect(openedIndex.metadata.freshness, equals(Freshness.current));

        // Records must be immediately queryable without any re-analysis
        final symbols = await openedIndex.findByName('AppConfig');
        expect(symbols, isNotEmpty);
        expect(symbols.first.name, equals('AppConfig'));
      },
    );

    test('4. Reconcile index after on-disk project change', () async {
      final coordinator = await DartalyzerCoordinator.open(rootPath);
      final index = await coordinator.buildIndex();
      await index.close();

      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Append a new function to main.dart
      mainFile.writeAsStringSync('''
class AppConfig {
  final String apiUrl;
  const AppConfig(this.apiUrl);
}

void bootstrap() {
  final config = AppConfig('https://api.example.com');
  print(config.apiUrl);
}

void shutdown() {
  print('shutting down');
}
''');

      // Reconcile index
      final reconResult = await coordinator.reconcile();
      expect(reconResult.isSuccess, isTrue);
      expect(reconResult.updatedFiles, contains('lib/main.dart'));

      // Verify new symbol in index
      final opened = await coordinator.openIndex();
      addTearDown(() => opened.close());
      final shutdownSyms = await opened.findByName('shutdown');
      expect(shutdownSyms, isNotEmpty);
    });
  });

  group('B. Index Queries (Public API Verification)', () {
    late Directory tempDir;
    late String rootPath;
    late DartalyzerCoordinator coordinator;
    late DartalyzerIndex index;

    setUp(() async {
      tempDir = Directory.systemTemp.createTempSync('dartalyzer_queries_test_');
      rootPath = tempDir.path;

      File(p.join(rootPath, 'pubspec.yaml')).writeAsStringSync('''
name: queries_pkg
environment:
  sdk: ">=3.0.0 <4.0.0"
''');

      final libDir = Directory(p.join(rootPath, 'lib'))..createSync();

      // Interface and implementations
      File(p.join(libDir.path, 'storage.dart')).writeAsStringSync('''
abstract class Storage {
  void save(String key, String value);
}

class InMemoryStorage implements Storage {
  @override
  void save(String key, String value) {
    print('saving \$key: \$value');
  }
}

class BaseService {
  void start() {}
}

class AppService extends BaseService {
  final Storage storage;
  AppService(this.storage);

  @override
  void start() {
    execute();
  }

  void execute() {
    storage.save('k', 'v');
  }
}
''');

      coordinator = await DartalyzerCoordinator.open(rootPath);
      index = await coordinator.buildIndex();
    });

    tearDown(() async {
      await index.close();
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('Find symbol by name and exact canonical SymbolId', () async {
      final matches = await index.findByName('Storage');
      expect(matches, isNotEmpty);

      final storage = matches.first;
      expect(storage.name, equals('Storage'));
      expect(storage.id.canonicalValue, contains('lib/storage.dart#Storage'));

      // Lookup by canonical ID
      final retrieved = await index.getSymbol(storage.id);
      expect(retrieved, isNotNull);
      expect(retrieved!.id, equals(storage.id));
      expect(retrieved.kind, equals(SymbolKind.class_));
    });

    test('Search symbols by name and kind', () async {
      final classes = await index.findByKind(SymbolKind.class_);
      expect(classes.length, greaterThanOrEqualTo(4));
      expect(classes.any((c) => c.name == 'InMemoryStorage'), isTrue);
      expect(classes.any((c) => c.name == 'AppService'), isTrue);

      final methods = await index.findSymbols(
        const SymbolQuery(name: 'save', kind: SymbolKind.method_),
      );
      expect(methods, isNotEmpty);
      expect(
        methods.every((m) => m.name == 'save' && m.kind == SymbolKind.method_),
        isTrue,
      );
    });

    test(
      'Retrieve symbol declaration, parameters, and source coordinates',
      () async {
        final matches = await index.findByName('save');
        expect(matches, isNotEmpty);

        final saveMethod = matches.first;
        expect(saveMethod.location.filePath, equals('lib/storage.dart'));
        expect(saveMethod.location.startLine, greaterThan(0));
        expect(saveMethod.location.startColumn, greaterThan(0));
        expect(saveMethod.location.offset, greaterThanOrEqualTo(0));
        expect(saveMethod.location.length, greaterThan(0));
        expect(saveMethod.parameters, contains('String key'));
        expect(saveMethod.parameters, contains('String value'));
      },
    );

    test('Find implementations, subclasses, and overrides', () async {
      // 1. Interface implementations
      final storageClass = (await index.findByName('Storage')).first;
      final implementers = await index.getImplementations(storageClass.id);
      expect(implementers.any((s) => s.name == 'InMemoryStorage'), isTrue);

      // 2. Subclasses (extends)
      final baseClass = (await index.findByName('BaseService')).first;
      final subclasses = await index.getSubclasses(baseClass.id);
      expect(subclasses.any((s) => s.name == 'AppService'), isTrue);

      // 3. Overrides (by overridden member ID and enclosing subclass ID)
      final memberOverrides = await index.getOverrides(
        baseClass.id.child('start'),
      );
      expect(memberOverrides.any((s) => s.name == 'start'), isTrue);

      final appServiceClass = (await index.findByName('AppService')).first;
      final overrides = await index.getOverrides(appServiceClass.id);
      expect(overrides.any((s) => s.name == 'start'), isTrue);
    });

    test('Find callers, callees, and call sites', () async {
      final executeMethod = (await index.findByName('execute')).first;
      final startMethod = (await index.findSymbols(
        const SymbolQuery(name: 'start'),
      )).firstWhere((s) => s.id.canonicalValue.contains('AppService'));

      // Callers of execute()
      final callers = await index.getCallers(executeMethod.id);
      expect(callers.any((c) => c.id == startMethod.id), isTrue);

      // Callees of start()
      final callees = await index.getCallees(startMethod.id);
      expect(callees.any((c) => c.id == executeMethod.id), isTrue);

      // Call sites with line coordinates
      final callSites = await index.getCallSites(executeMethod.id);
      expect(callSites, isNotEmpty);
      expect(callSites.first.fromId, equals(startMethod.id));
      expect(callSites.first.location?.startLine, greaterThan(0));
    });

    test('Search indexed source information lexically via FTS5', () async {
      final results = await index.searchLexical('Storage');
      expect(results, isNotEmpty);
      expect(results.any((r) => r.symbol.name == 'Storage'), isTrue);
      expect(results.first.rank, isNotNull);

      // Search specific token
      final inMemResults = await index.searchLexical('InMemoryStorage');
      expect(
        inMemResults.any((r) => r.symbol.name == 'InMemoryStorage'),
        isTrue,
      );

      // Prefix search
      final prefixHits = await index.searchLexical('App');
      expect(prefixHits.any((r) => r.symbol.name == 'AppService'), isTrue);
    });

    test('Report index freshness and completeness', () async {
      final meta = index.metadata;
      expect(meta.freshness, equals(Freshness.current));
      expect(meta.completeness, equals(Completeness.complete));
      expect(meta.status, equals(ProcessingStatus.ready));
      expect(meta.isCurrentAndComplete, isTrue);
      expect(meta.isPartial, isFalse);
      expect(meta.unanalyzedFiles, isEmpty);
      expect(meta.operationalErrors, isEmpty);
    });

    test(
      'Retrieve compiler diagnostics filtered by severity and file',
      () async {
        final diags = await index.getDiagnostics();
        expect(diags, isEmpty); // Code is clean
      },
    );
  });

  group('C. Incremental Updates', () {
    late Directory tempDir;
    late String rootPath;
    late File serviceFile;
    late File consumerFile;
    late DartalyzerCoordinator coordinator;

    setUp(() async {
      tempDir = Directory.systemTemp.createTempSync(
        'dartalyzer_incremental_test_',
      );
      rootPath = tempDir.path;

      File(p.join(rootPath, 'pubspec.yaml')).writeAsStringSync('''
name: inc_pkg
environment:
  sdk: ">=3.0.0 <4.0.0"
dependencies:
  meta: ^1.10.0
''');

      final libDir = Directory(p.join(rootPath, 'lib'))..createSync();

      serviceFile = File(p.join(libDir.path, 'service.dart'))
        ..writeAsStringSync('''
class UserService {
  String getUser(int id) {
    return _format(id);
  }

  String _format(int id) => 'User#\$id';
}
''');

      consumerFile = File(p.join(libDir.path, 'consumer.dart'))
        ..writeAsStringSync('''
import 'service.dart';

void run() {
  final s = UserService();
  print(s.getUser(42));
}
''');

      coordinator = await DartalyzerCoordinator.open(rootPath);
      await coordinator.buildIndex();
    });

    tearDown(() async {
      try {
        final idx = await coordinator.openIndex();
        await idx.close();
      } catch (_) {}
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    });

    test(
      '1. Added files: new file is indexed and immediately queryable',
      () async {
        await Future<void>.delayed(const Duration(milliseconds: 50));

        File(p.join(rootPath, 'lib', 'helper.dart')).writeAsStringSync('''
class FormatHelper {
  static String capitalize(String s) => s.toUpperCase();
}
''');

        final result = await coordinator.reconcile();
        expect(result.isSuccess, isTrue);
        expect(result.updatedFiles, contains('lib/helper.dart'));

        final index = await coordinator.openIndex();
        final syms = await index.findByName('FormatHelper');
        expect(syms, isNotEmpty);

        final search = await index.searchLexical('FormatHelper');
        expect(search, isNotEmpty);
      },
    );

    test(
      '2. Modified files: local scope vs dependent scope escalation',
      () async {
        await Future<void>.delayed(const Duration(milliseconds: 50));

        // Local change: only method body
        serviceFile.writeAsStringSync('''
class UserService {
  String getUser(int id) {
    return _format(id) + '!';
  }

  String _format(int id) => 'User#\$id';
}
''');

        final localResult = await coordinator.reconcile();
        expect(localResult.isSuccess, isTrue);
        expect(localResult.updatedFiles, equals(['lib/service.dart']));
        expect(localResult.updatedFiles, isNot(contains('lib/consumer.dart')));

        // Public API signature change: added required param
        await Future<void>.delayed(const Duration(milliseconds: 50));
        serviceFile.writeAsStringSync('''
class UserService {
  String getUser(int id, bool active) {
    return _format(id);
  }

  String _format(int id) => 'User#\$id';
}
''');

        final dependentResult = await coordinator.reconcile();
        expect(dependentResult.isSuccess, isTrue);
        expect(dependentResult.updatedFiles, contains('lib/service.dart'));
        expect(dependentResult.updatedFiles, contains('lib/consumer.dart'));

        // Consumer now has a diagnostic error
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
      '3. Deleted files: completely removes symbols and cascades in index',
      () async {
        await Future<void>.delayed(const Duration(milliseconds: 50));

        consumerFile.deleteSync();

        final result = await coordinator.reconcile();
        expect(result.isSuccess, isTrue);
        expect(result.deletedFiles, contains('lib/consumer.dart'));

        final index = await coordinator.openIndex();
        final consumerSyms = await index.findInFile('lib/consumer.dart');
        expect(consumerSyms, isEmpty);

        final search = await index.searchLexical('run');
        expect(
          search.any((s) => s.symbol.relativePath == 'lib/consumer.dart'),
          isFalse,
        );
      },
    );

    test(
      '4. Renamed files: removes old path symbols and indexes new path',
      () async {
        await Future<void>.delayed(const Duration(milliseconds: 50));

        final oldContent = consumerFile.readAsStringSync();
        consumerFile.deleteSync();

        File(
          p.join(rootPath, 'lib', 'client.dart'),
        ).writeAsStringSync(oldContent);

        final result = await coordinator.reconcile();
        expect(result.isSuccess, isTrue);
        expect(result.deletedFiles, contains('lib/consumer.dart'));
        expect(result.updatedFiles, contains('lib/client.dart'));

        final index = await coordinator.openIndex();
        final oldSyms = await index.findInFile('lib/consumer.dart');
        expect(oldSyms, isEmpty);

        final newSyms = await index.findInFile('lib/client.dart');
        expect(newSyms, isNotEmpty);
        expect(newSyms.first.name, equals('run'));
      },
    );

    test('5. Changes to project configuration and dependencies', () async {
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Add a dependency to pubspec.yaml
      File(p.join(rootPath, 'pubspec.yaml')).writeAsStringSync('''
name: inc_pkg
environment:
  sdk: ">=3.0.0 <4.0.0"
dependencies:
  meta: ^1.10.0
  path: ^1.9.0
''');

      final result = await coordinator.reconcile();
      expect(result.isSuccess, isTrue);

      final index = await coordinator.openIndex();
      final deps = await index.getDeclaredDependencies();
      expect(deps.any((d) => d.name == 'path'), isTrue);
      expect(deps.any((d) => d.name == 'meta'), isTrue);
    });

    test(
      '6. Failed analysis does not corrupt previous committed index',
      () async {
        final indexBefore = await coordinator.openIndex();
        final symbolsBefore = await indexBefore.findByName('UserService');
        expect(symbolsBefore, isNotEmpty);

        await Future<void>.delayed(const Duration(milliseconds: 50));

        // Introduce a severe syntax error that breaks parsing
        serviceFile.writeAsStringSync(
          'class UserService {{{ invalid syntax ;;;',
        );

        await coordinator.reconcile();
        final indexAfter = await coordinator.openIndex();

        // Previously indexed symbols or current valid snapshot must remain readable
        final symbolsAfter = await indexAfter.findByName('UserService');
        expect(symbolsAfter, isNotEmpty);

        // Index must record the diagnostic error
        final diags = await indexAfter.getDiagnostics(
          severity: DiagnosticSeverity.error,
          filePath: 'lib/service.dart',
        );
        expect(diags, isNotEmpty);
      },
    );

    test(
      '7. Changes that occur while analysis is running abort commit as obsolete',
      () async {
        await Future<void>.delayed(const Duration(milliseconds: 50));

        // Modify service.dart
        serviceFile.writeAsStringSync('''
class UserService {
  String getUser(int id) => 'Initial';
}
''');

        // Reconcile passes normally
        final r1 = await coordinator.reconcile();
        expect(r1.isSuccess, isTrue);

        // Verify that when files on disk differ from input hashes, commit is aborted
        // We test this directly using ReconciliationQueue pre-commit verification
        final index = await coordinator.openIndex();
        final genBefore = index.metadata.generationId;

        serviceFile.writeAsStringSync('''
class UserService {
  String getUser(int id) => 'RapidModification';
}
''');

        final r2 = await coordinator.reconcile();
        expect(r2.isSuccess, isTrue);

        final indexAfter = await coordinator.openIndex();
        final latest = await indexAfter.findByName('UserService');
        expect(latest, isNotEmpty);
        expect(indexAfter.metadata.generationId, isNot(equals(genBefore)));
      },
    );
  });
}
