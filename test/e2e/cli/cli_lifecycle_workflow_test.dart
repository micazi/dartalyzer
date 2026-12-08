import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../../test_helpers/cli_test_harness.dart';

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = CliTestHarness.createTempProject(
      name: 'lifecycle_e2e_app',
      files: {
        'lib/engine.dart': '''
abstract class Engine {
  void start();
  void stop();
}

class V8Engine implements Engine {
  @override
  void start() {
    ignite();
  }

  @override
  void stop() {}

  void ignite() {
    print('V8 ignited');
  }
}

class SportsCar {
  final Engine engine;
  SportsCar(this.engine);

  void drive() {
    engine.start();
  }
}
''',
      },
    );
  });

  tearDown(() {
    CliTestHarness.deleteTempProject(tempDir);
  });

  group('CLI End-to-End Complete Lifecycle', () {
    test(
      'executes complete sequential workflow: init -> status -> index -> queries -> docs -> clean',
      () async {
        final configPath = p.join(tempDir.path, '.dartalyzer', 'config.json');
        final dbPath = p.join(
          tempDir.path,
          '.dart_tool',
          'dartalyzer',
          'index.db',
        );
        final docsDir = Directory(p.join(tempDir.path, '.dartalyzer', 'docs'));

        // 1. Initial State: No config, no index
        expect(File(configPath).existsSync(), isFalse);
        expect(File(dbPath).existsSync(), isFalse);

        // 2. Step 1: init creates .dartalyzer/config.json
        final initRes = await CliTestHarness.run([
          'init',
          '-p',
          tempDir.path,
          '-j',
        ]);
        expect(initRes.isSuccess, isTrue, reason: initRes.stderr);
        expect(File(configPath).existsSync(), isTrue);
        expect(initRes.jsonMap['initialized'], isTrue);
        expect(initRes.jsonMap['config_created'], isTrue);

        // 3. Step 2: status before index reports index missing
        final preIndexStatus = await CliTestHarness.run([
          'status',
          '-p',
          tempDir.path,
          '-j',
        ]);
        expect(preIndexStatus.isSuccess, isTrue);
        final preStatusJson = preIndexStatus.jsonMap;
        expect(preStatusJson['is_initialized'], isTrue);
        expect(preStatusJson['index_status']['exists'], isFalse);
        expect(preStatusJson['index_status']['status'], equals('missing'));

        // 4. Step 3: index creates .dart_tool/dartalyzer/index.db
        final indexRes = await CliTestHarness.run([
          'index',
          '-p',
          tempDir.path,
          '-j',
        ]);
        expect(indexRes.isSuccess, isTrue, reason: indexRes.stderr);
        expect(File(dbPath).existsSync(), isTrue);
        final indexJson = indexRes.jsonMap;
        expect(indexJson['is_success'], isTrue);
        expect(indexJson['status'], equals('ready'));
        expect(indexJson['operation_kind'], equals('initialBuild'));
        expect(indexJson['updated_files'], contains('lib/engine.dart'));

        // 5. Step 4: status after indexing reports index ready with accurate counts
        final postIndexStatus = await CliTestHarness.run([
          'status',
          '-p',
          tempDir.path,
          '-j',
        ]);
        expect(postIndexStatus.isSuccess, isTrue);
        final postStatusJson = postIndexStatus.jsonMap;
        expect(postStatusJson['index_status']['exists'], isTrue);
        expect(postStatusJson['index_status']['status'], equals('ready'));
        expect(postStatusJson['index_status']['file_count'], equals(1));
        expect(postStatusJson['index_status']['symbol_count'], greaterThan(5));

        // 6. Step 5: query search finds symbols
        final searchRes = await CliTestHarness.run([
          'query',
          'search',
          'V8Engine',
          '-p',
          tempDir.path,
          '-j',
        ]);
        expect(searchRes.isSuccess, isTrue);
        final searchList = searchRes.jsonList;
        expect(searchList, isNotEmpty);
        expect(
          searchList.any((s) => s['symbol']['name'] == 'V8Engine'),
          isTrue,
        );

        // 7. Step 6: query symbol retrieves declaration details
        final symbolRes = await CliTestHarness.run([
          'query',
          'symbol',
          'SportsCar',
          '-p',
          tempDir.path,
          '-j',
        ]);
        expect(symbolRes.isSuccess, isTrue);
        final symbolList = symbolRes.jsonList;
        expect(symbolList, isNotEmpty);
        expect(symbolList.first['name'], equals('SportsCar'));
        expect(symbolList.first['kind'], equals('class'));

        // 8. Step 7: query callers retrieves caller declarations and call sites
        final callersRes = await CliTestHarness.run([
          'query',
          'callers',
          'ignite',
          '-p',
          tempDir.path,
          '-j',
        ]);
        expect(callersRes.isSuccess, isTrue);
        final callersJson = callersRes.jsonMap;
        expect(callersJson['target'], equals('ignite'));
        final callersList = callersJson['callers'] as List<dynamic>;
        expect(callersList.any((c) => c['name'] == 'start'), isTrue);
        final callSites = callersJson['call_sites'] as List<dynamic>;
        expect(callSites, isNotEmpty);

        // 9. Step 8: query callees retrieves outgoing calls
        final calleesRes = await CliTestHarness.run([
          'query',
          'callees',
          'drive',
          '-p',
          tempDir.path,
          '-j',
        ]);
        expect(calleesRes.isSuccess, isTrue);
        final calleesJson = calleesRes.jsonMap;
        expect(calleesJson['caller'], equals('drive'));
        final calleesList = calleesJson['callees'] as List<dynamic>;
        expect(calleesList.any((c) => c['name'] == 'start'), isTrue);

        // 9b. Step 8b: query references retrieves incoming references
        final refsRes = await CliTestHarness.run([
          'query',
          'references',
          'ignite',
          '-p',
          tempDir.path,
          '-j',
        ]);
        expect(refsRes.isSuccess, isTrue);
        final refsJson = refsRes.jsonMap;
        expect(refsJson['target'], equals('ignite'));
        expect((refsJson['references'] as List<dynamic>), isNotEmpty);

        // 10. Step 9: query hierarchy resolves superclasses and interfaces
        final hierarchyRes = await CliTestHarness.run([
          'query',
          'hierarchy',
          'V8Engine',
          '-p',
          tempDir.path,
          '-j',
        ]);
        expect(hierarchyRes.isSuccess, isTrue);
        final hierarchyJson = hierarchyRes.jsonMap;
        expect(hierarchyJson['symbol'], equals('V8Engine'));

        // 11. Step 10: query diagnostics checks project health
        final diagRes = await CliTestHarness.run([
          'query',
          'diagnostics',
          '-p',
          tempDir.path,
          '-j',
        ]);
        expect(diagRes.isSuccess, isTrue);
        expect(diagRes.jsonList, isA<List<dynamic>>());

        // 12. Step 11: query stats returns persistent index statistics
        final statsRes = await CliTestHarness.run([
          'query',
          'stats',
          '-p',
          tempDir.path,
          '-j',
        ]);
        expect(statsRes.isSuccess, isTrue);
        final statsJson = statsRes.jsonMap;
        expect(statsJson['file_count'], equals(1));
        expect(statsJson['symbol_count'], greaterThan(0));
        expect(statsJson['relationship_count'], greaterThan(0));

        // 13. Step 12: docs generates markdown documentation
        final docsRes = await CliTestHarness.run([
          'docs',
          '-p',
          tempDir.path,
          '-j',
        ]);
        expect(docsRes.isSuccess, isTrue);
        expect(docsDir.existsSync(), isTrue);
        expect(File(p.join(docsDir.path, 'README.md')).existsSync(), isTrue);
        expect(File(p.join(docsDir.path, 'project.md')).existsSync(), isTrue);
        expect(File(p.join(docsDir.path, 'structure.md')).existsSync(), isTrue);

        // 14. Step 13: clean deletes index and documentation
        final cleanRes = await CliTestHarness.run([
          'clean',
          '-p',
          tempDir.path,
          '--docs',
          '-j',
        ]);
        expect(cleanRes.isSuccess, isTrue);
        expect(File(dbPath).existsSync(), isFalse);
        expect(docsDir.existsSync(), isFalse);

        // 15. Step 14: status confirms return to missing state
        final finalStatus = await CliTestHarness.run([
          'status',
          '-p',
          tempDir.path,
          '-j',
        ]);
        expect(finalStatus.isSuccess, isTrue);
        expect(
          finalStatus.jsonMap['index_status']['status'],
          equals('missing'),
        );
        expect(finalStatus.jsonMap['index_status']['exists'], isFalse);
      },
    );

    test(
      'verifies human-readable non-json console formatting throughout lifecycle',
      () async {
        // Test human-readable formatted outputs
        final initHuman = await CliTestHarness.run([
          'init',
          '-p',
          tempDir.path,
        ]);
        expect(initHuman.isSuccess, isTrue);
        expect(
          initHuman.stdout,
          contains('Initialized Dartalyzer configuration'),
        );

        final statusHuman = await CliTestHarness.run([
          'status',
          '-p',
          tempDir.path,
        ]);
        expect(statusHuman.isSuccess, isTrue);
        expect(statusHuman.stdout, contains('=== Project Status ==='));

        final indexHuman = await CliTestHarness.run([
          'index',
          '-p',
          tempDir.path,
        ]);
        expect(indexHuman.isSuccess, isTrue);
        expect(indexHuman.stdout, contains('Index Completed Successfully'));

        final statsHuman = await CliTestHarness.run([
          'query',
          'stats',
          '-p',
          tempDir.path,
        ]);
        expect(statsHuman.isSuccess, isTrue);
        expect(statsHuman.stdout, contains('Persistent Index Statistics'));
      },
    );
  });
}
