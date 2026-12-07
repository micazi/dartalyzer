import 'dart:convert';
import 'dart:io';

import 'package:dartalyzer/src/cli/dartalyzer_cli.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../../test_helpers/cli_test_harness.dart';

void main() {
  final entrypoint = p.join(Directory.current.path, 'bin', 'dartalyzer.dart');

  late Directory tempDir;

  setUp(() {
    tempDir = CliTestHarness.createTempProject(
      name: 'process_test_app',
      files: {'lib/app.dart': 'void main() => print("test");'},
    );
  });

  tearDown(() {
    CliTestHarness.deleteTempProject(tempDir);
  });

  Future<ProcessResult> runCliProcess(List<String> args) async {
    return Process.run(Platform.resolvedExecutable, [
      entrypoint,
      ...args,
    ], workingDirectory: Directory.current.path);
  }

  group('CLI Subprocess Execution (bin/dartalyzer.dart)', () {
    test('executes --version flag and exits with code 0', () async {
      final result = await runCliProcess(['--version']);
      expect(result.exitCode, equals(0));
      expect(
        result.stdout.toString(),
        contains('dartalyzer version ${DartalyzerCli.packageVersion}'),
      );
    });

    test('executes -v abbreviation flag and exits with code 0', () async {
      final result = await runCliProcess(['-v']);
      expect(result.exitCode, equals(0));
      expect(
        result.stdout.toString(),
        contains('dartalyzer version ${DartalyzerCli.packageVersion}'),
      );
    });

    test(
      'executes --help flag and displays entry banner with exit code 0',
      () async {
        final result = await runCliProcess(['--help']);
        expect(result.exitCode, equals(0));
        final stdoutText = result.stdout.toString();
        expect(stdoutText, contains('Dartalyzer'));
        expect(stdoutText, contains('Available Commands:'));
        expect(stdoutText, contains('Global Flags:'));
      },
    );

    test('executes -h abbreviation flag with exit code 0', () async {
      final result = await runCliProcess(['-h']);
      expect(result.exitCode, equals(0));
      expect(result.stdout.toString(), contains('Available Commands:'));
    });

    test(
      'executes status command with -j flag on temp project via process spawn',
      () async {
        final result = await runCliProcess([
          'status',
          '-p',
          tempDir.path,
          '-j',
        ]);
        expect(result.exitCode, equals(0));

        final output = result.stdout.toString().trim();
        final parsed = jsonDecode(output) as Map<String, dynamic>;
        expect(parsed['project_path'], equals(tempDir.path));
        expect(parsed['is_initialized'], isFalse);
      },
    );

    test('exits with non-zero code on invalid command', () async {
      final result = await runCliProcess(['nonexistent_command_name']);
      expect(result.exitCode, isNot(equals(0)));
    });
  });
}
