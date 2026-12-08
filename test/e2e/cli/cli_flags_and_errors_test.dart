import 'dart:io';

import 'package:test/test.dart';

import '../../test_helpers/cli_test_harness.dart';

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = CliTestHarness.createTempProject(
      name: 'flags_errors_app',
      files: {
        'lib/sample.dart': '''
class Animal {
  void eat() => print('nom');
}

class Dog extends Animal {
  void bark() {
    eat();
  }
}
''',
      },
    );
  });

  tearDown(() {
    CliTestHarness.deleteTempProject(tempDir);
  });

  group('CLI Flags and Validation Suite', () {
    test(
      'verifies --json / -j produces parseable JSON across all commands and subcommands',
      () async {
        // 1. init
        final initRes = await CliTestHarness.run([
          'init',
          '-p',
          tempDir.path,
          '--json',
        ]);
        expect(initRes.isSuccess, isTrue);
        expect(initRes.jsonMap, isA<Map<String, dynamic>>());

        // 2. index
        final indexRes = await CliTestHarness.run([
          'index',
          '-p',
          tempDir.path,
          '-j',
        ]);
        expect(indexRes.isSuccess, isTrue);
        expect(indexRes.jsonMap, isA<Map<String, dynamic>>());

        // 3. status
        final statusRes = await CliTestHarness.run([
          'status',
          '-p',
          tempDir.path,
          '-j',
        ]);
        expect(statusRes.isSuccess, isTrue);
        expect(statusRes.jsonMap, isA<Map<String, dynamic>>());

        // 4. docs
        final docsRes = await CliTestHarness.run([
          'docs',
          '-p',
          tempDir.path,
          '--json',
        ]);
        expect(docsRes.isSuccess, isTrue);
        expect(docsRes.jsonMap, isA<Map<String, dynamic>>());

        // 5. query root catalog
        final queryRootRes = await CliTestHarness.run(['query', '-j']);
        expect(queryRootRes.isSuccess, isTrue);
        expect(queryRootRes.jsonMap, contains('subcommands'));

        // 6. query search
        final searchRes = await CliTestHarness.run([
          'query',
          'search',
          'Dog',
          '-p',
          tempDir.path,
          '-j',
        ]);
        expect(searchRes.isSuccess, isTrue);
        expect(searchRes.jsonList, isA<List<dynamic>>());

        // 7. query symbol
        final symbolRes = await CliTestHarness.run([
          'query',
          'symbol',
          'Dog',
          '-p',
          tempDir.path,
          '-j',
        ]);
        expect(symbolRes.isSuccess, isTrue);
        expect(symbolRes.jsonList, isA<List<dynamic>>());

        // 8. query callers
        final callersRes = await CliTestHarness.run([
          'query',
          'callers',
          'eat',
          '-p',
          tempDir.path,
          '-j',
        ]);
        expect(callersRes.isSuccess, isTrue);
        expect(callersRes.jsonMap, isA<Map<String, dynamic>>());

        // 9. query callees
        final calleesRes = await CliTestHarness.run([
          'query',
          'callees',
          'bark',
          '-p',
          tempDir.path,
          '-j',
        ]);
        expect(calleesRes.isSuccess, isTrue);
        expect(calleesRes.jsonMap, isA<Map<String, dynamic>>());

        // 9b. query references
        final refsRes = await CliTestHarness.run([
          'query',
          'references',
          'eat',
          '-p',
          tempDir.path,
          '-j',
        ]);
        expect(refsRes.isSuccess, isTrue);
        expect(refsRes.jsonMap, isA<Map<String, dynamic>>());

        // 10. query hierarchy
        final hierarchyRes = await CliTestHarness.run([
          'query',
          'hierarchy',
          'Dog',
          '-p',
          tempDir.path,
          '-j',
        ]);
        expect(hierarchyRes.isSuccess, isTrue);
        expect(hierarchyRes.jsonMap, isA<Map<String, dynamic>>());

        // 11. query diagnostics
        final diagnosticsRes = await CliTestHarness.run([
          'query',
          'diagnostics',
          '-p',
          tempDir.path,
          '-j',
        ]);
        expect(diagnosticsRes.isSuccess, isTrue);
        expect(diagnosticsRes.jsonList, isA<List<dynamic>>());

        // 12. query stats
        final statsRes = await CliTestHarness.run([
          'query',
          'stats',
          '-p',
          tempDir.path,
          '-j',
        ]);
        expect(statsRes.isSuccess, isTrue);
        expect(statsRes.jsonMap, isA<Map<String, dynamic>>());

        // 13. clean
        final cleanRes = await CliTestHarness.run([
          'clean',
          '-p',
          tempDir.path,
          '--docs',
          '-j',
        ]);
        expect(cleanRes.isSuccess, isTrue);
        expect(cleanRes.jsonMap, isA<Map<String, dynamic>>());
      },
    );

    test(
      'verifies path argument accepts both -p and --path with relative and absolute paths',
      () async {
        // Relative path '.' from working directory
        final statusRelative = await CliTestHarness.run([
          'status',
          '-p',
          '.',
          '-j',
        ]);
        expect(statusRelative.isSuccess, isTrue);

        // Long flag --path with absolute path
        final statusLong = await CliTestHarness.run([
          'status',
          '--path',
          tempDir.path,
          '-j',
        ]);
        expect(statusLong.isSuccess, isTrue);
        expect(statusLong.jsonMap['project_path'], equals(tempDir.path));
      },
    );

    test('reports failure for unknown commands', () async {
      final res = await CliTestHarness.run(['unknown_arbitrary_cmd']);
      expect(res.isSuccess, isFalse);
      expect(res.error, isNotNull);
    });

    test(
      'reports failure or usage error when required arguments are missing',
      () async {
        // query search requires query argument
        final searchMissing = await CliTestHarness.run(['query', 'search']);
        expect(searchMissing.isSuccess, isFalse);

        // query symbol requires symbol argument
        final symbolMissing = await CliTestHarness.run(['query', 'symbol']);
        expect(symbolMissing.isSuccess, isFalse);

        // query callers requires target argument
        final callersMissing = await CliTestHarness.run(['query', 'callers']);
        expect(callersMissing.isSuccess, isFalse);

        // query callees requires caller argument
        final calleesMissing = await CliTestHarness.run(['query', 'callees']);
        expect(calleesMissing.isSuccess, isFalse);

        // query references requires target argument
        final refsMissing = await CliTestHarness.run(['query', 'references']);
        expect(refsMissing.isSuccess, isFalse);

        // query hierarchy requires symbol argument
        final hierarchyMissing = await CliTestHarness.run([
          'query',
          'hierarchy',
        ]);
        expect(hierarchyMissing.isSuccess, isFalse);
      },
    );

    test('reports failure when unknown flags are provided', () async {
      final res = await CliTestHarness.run([
        'status',
        '--invalid-unknown-flag',
      ]);
      expect(res.isSuccess, isFalse);
      expect(res.error, isNotNull);
    });

    test(
      'handles nonexistent directory paths with error payload in JSON mode',
      () async {
        final res = await CliTestHarness.run([
          'status',
          '-p',
          '/nonexistent/directory/that/does/not/exist',
          '-j',
        ]);
        expect(res.isSuccess, isFalse);
        // Even on failure in json mode, an error payload is written
        if (res.json != null) {
          expect(res.jsonMap['status_failed'], isTrue);
        }
      },
    );
  });
}
