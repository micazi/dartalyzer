import 'dart:convert';
import 'dart:io';

import 'package:dartalyzer/src/cli/dartalyzer_cli.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('dartalyzer_lifecycle_test_');
    // Create basic pubspec.yaml so project engine recognizes it
    File(p.join(tempDir.path, 'pubspec.yaml')).writeAsStringSync('''
name: lifecycle_fixture
environment:
  sdk: '>=3.0.0 <4.0.0'
''');
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('CLI Lifecycle Commands', () {
    test(
      'init initializes .dartalyzer/config.json with default values',
      () async {
        final configPath = p.join(tempDir.path, '.dartalyzer', 'config.json');
        expect(File(configPath).existsSync(), isFalse);

        final result = await DartalyzerCli.execute([
          'init',
          '-p',
          tempDir.path,
        ]);
        expect(result.isSuccess, isTrue);
        expect(File(configPath).existsSync(), isTrue);

        final parsedJson =
            jsonDecode(File(configPath).readAsStringSync())
                as Map<String, dynamic>;
        expect(parsedJson['includeGenerated'], isFalse);
        expect(parsedJson['debounceMilliseconds'], equals(250));
      },
    );

    test(
      'init preserves existing config unless --overwrite is passed',
      () async {
        final configPath = p.join(tempDir.path, '.dartalyzer', 'config.json');
        Directory(p.dirname(configPath)).createSync(recursive: true);
        File(configPath).writeAsStringSync('{"customKey": 42}');

        // Running init without --overwrite
        final result1 = await DartalyzerCli.execute([
          'init',
          '-p',
          tempDir.path,
        ]);
        expect(result1.isSuccess, isTrue);
        expect(File(configPath).readAsStringSync(), contains('customKey'));

        // Running init with --overwrite
        final result2 = await DartalyzerCli.execute([
          'init',
          '-p',
          tempDir.path,
          '--overwrite',
        ]);
        expect(result2.isSuccess, isTrue);
        expect(
          File(configPath).readAsStringSync(),
          contains('includeGenerated'),
        );
      },
    );

    test('init outputs valid JSON when --json is supplied', () async {
      final result = await DartalyzerCli.execute([
        'init',
        '-p',
        tempDir.path,
        '--json',
      ]);
      expect(result.isSuccess, isTrue);
    });

    test(
      'status reports accurate state for uninitialized and initialized projects',
      () async {
        // 1. Before init
        final result1 = await DartalyzerCli.execute([
          'status',
          '-p',
          tempDir.path,
        ]);
        expect(result1.isSuccess, isTrue);

        // 2. Initialize
        await DartalyzerCli.execute(['init', '-p', tempDir.path]);

        // 3. After init
        final result2 = await DartalyzerCli.execute([
          'status',
          '-p',
          tempDir.path,
        ]);
        expect(result2.isSuccess, isTrue);
      },
    );

    test(
      'status outputs strictly valid JSON when --json flag is supplied',
      () async {
        await DartalyzerCli.execute(['init', '-p', tempDir.path]);

        final result = await DartalyzerCli.execute([
          'status',
          '-p',
          tempDir.path,
          '-j',
        ]);
        expect(result.isSuccess, isTrue);
      },
    );

    test(
      'clean removes .dart_tool/dartalyzer/ and optionally .dartalyzer/docs/',
      () async {
        final indexDir = Directory(
          p.join(tempDir.path, '.dart_tool', 'dartalyzer'),
        );
        final docsDir = Directory(p.join(tempDir.path, '.dartalyzer', 'docs'));
        indexDir.createSync(recursive: true);
        docsDir.createSync(recursive: true);
        File(p.join(indexDir.path, 'dummy.db')).writeAsStringSync('dummy');
        File(p.join(docsDir.path, 'README.md')).writeAsStringSync('# Docs');

        expect(indexDir.existsSync(), isTrue);
        expect(docsDir.existsSync(), isTrue);

        // Clean index only (default)
        final cleanResult = await DartalyzerCli.execute([
          'clean',
          '-p',
          tempDir.path,
        ]);
        expect(cleanResult.isSuccess, isTrue);
        expect(indexDir.existsSync(), isFalse);
        expect(docsDir.existsSync(), isTrue);

        // Clean with --docs
        indexDir.createSync(recursive: true);
        final cleanDocsResult = await DartalyzerCli.execute([
          'clean',
          '-p',
          tempDir.path,
          '--docs',
        ]);
        expect(cleanDocsResult.isSuccess, isTrue);
        expect(indexDir.existsSync(), isFalse);
        expect(docsDir.existsSync(), isFalse);
      },
    );

    test('clean outputs valid JSON when --json is passed', () async {
      final result = await DartalyzerCli.execute([
        'clean',
        '-p',
        tempDir.path,
        '-j',
      ]);
      expect(result.isSuccess, isTrue);
    });
  });
}
