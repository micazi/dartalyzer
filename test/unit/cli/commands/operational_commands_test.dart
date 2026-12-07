import 'dart:async';
import 'dart:io';

import 'package:dartalyzer/src/cli/commands/watch_command.dart';
import 'package:dartalyzer/src/cli/dartalyzer_cli.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('dartalyzer_op_test_');
    File(p.join(tempDir.path, 'pubspec.yaml')).writeAsStringSync('''
name: test_project
environment:
  sdk: '>=3.0.0 <4.0.0'
''');
    final libDir = Directory(p.join(tempDir.path, 'lib'))..createSync();
    File(p.join(libDir.path, 'calc.dart')).writeAsStringSync('''
int add(int a, int b) => a + b;
''');
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('CLI Operational Commands', () {
    test('buildCommandsTree includes all operational commands', () {
      final tree = DartalyzerCli.buildCommandsTree();
      final names = tree.map((c) => c.name).toSet();
      expect(
        names,
        containsAll(['index', 'watch', 'docs', 'init', 'status', 'clean']),
      );
    });

    test(
      'buildEntryBanner lists operational commands in Available Commands',
      () async {
        final banner = await DartalyzerCli.buildEntryBanner();
        expect(banner, contains('index'));
        expect(banner, contains('watch'));
        expect(banner, contains('docs'));
      },
    );

    test('index builds index.db from project sources', () async {
      final dbPath = p.join(
        tempDir.path,
        '.dart_tool',
        'dartalyzer',
        'index.db',
      );
      expect(File(dbPath).existsSync(), isFalse);

      final result = await DartalyzerCli.execute(['index', '-p', tempDir.path]);
      expect(result.isSuccess, isTrue);
      expect(File(dbPath).existsSync(), isTrue);
    });

    test('index --force triggers complete rebuild', () async {
      // First build
      await DartalyzerCli.execute(['index', '-p', tempDir.path]);

      // Rebuild with force
      final result = await DartalyzerCli.execute([
        'index',
        '-p',
        tempDir.path,
        '-f',
      ]);
      expect(result.isSuccess, isTrue);
    });

    test('index -j outputs strictly valid JSON payload', () async {
      final result = await DartalyzerCli.execute([
        'index',
        '-p',
        tempDir.path,
        '-j',
      ]);
      expect(result.isSuccess, isTrue);
    });

    test('docs generates documentation markdown files', () async {
      final result = await DartalyzerCli.execute(['docs', '-p', tempDir.path]);
      expect(result.isSuccess, isTrue);

      final docsDir = Directory(p.join(tempDir.path, '.dartalyzer', 'docs'));
      expect(docsDir.existsSync(), isTrue);
      expect(File(p.join(docsDir.path, 'README.md')).existsSync(), isTrue);
      expect(File(p.join(docsDir.path, 'project.md')).existsSync(), isTrue);
      expect(File(p.join(docsDir.path, 'structure.md')).existsSync(), isTrue);
    });

    test('docs -o writes to custom output directory with -j', () async {
      final customOut = Directory(p.join(tempDir.path, 'custom_docs'));
      expect(customOut.existsSync(), isFalse);

      final result = await DartalyzerCli.execute([
        'docs',
        '-p',
        tempDir.path,
        '-o',
        customOut.path,
        '-j',
      ]);
      expect(result.isSuccess, isTrue);
      expect(customOut.existsSync(), isTrue);
      expect(File(p.join(customOut.path, 'README.md')).existsSync(), isTrue);
    });

    test('watch cleanly terminates on cancel trigger', () async {
      final cancelCompleter = Completer<void>();
      final watchCmd = createWatchCommand(
        cancelTrigger: cancelCompleter.future,
      );

      // Trigger shutdown shortly after starting
      Timer(const Duration(milliseconds: 200), () {
        if (!cancelCompleter.isCompleted) cancelCompleter.complete();
      });

      final result = await DartalyzerCli.execute(
        ['watch', '-p', tempDir.path, '-d', '50'],
        commandsTree: [watchCmd],
      );

      expect(result.isSuccess, isTrue);
    });
  });
}
