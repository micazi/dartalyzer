import 'dart:io';

import 'package:dartalyzer/src/cli/cli_context.dart';
import 'package:dartalyzer/src/cli/dartalyzer_cli.dart';
import 'package:dartalyzer/src/cli/exit_codes.dart';
import 'package:darted_cli/darted_cli.dart';
import 'package:logging/logging.dart';
import 'package:test/test.dart';

void main() {
  group('ExitCodes', () {
    test('defines standard POSIX exit codes', () {
      expect(ExitCodes.success, equals(0));
      expect(ExitCodes.error, equals(1));
      expect(ExitCodes.usage, equals(64));
      expect(ExitCodes.dataError, equals(65));
      expect(ExitCodes.noInput, equals(66));
      expect(ExitCodes.unavailable, equals(69));
      expect(ExitCodes.software, equals(70));
      expect(ExitCodes.ioError, equals(74));
    });
  });

  group('CliContext', () {
    tearDown(() {
      CliContext.resetLogging();
    });

    test('parses path argument with default fallback', () {
      expect(CliContext.parsePath({}), endsWith('dartalyzer'));
      expect(
        CliContext.parsePath({'path': 'some/relative/path'}),
        endsWith('some/relative/path'),
      );
    });

    test('parses json flag', () {
      expect(CliContext.parseJson({}), isFalse);
      expect(CliContext.parseJson({'json': false}), isFalse);
      expect(CliContext.parseJson({'json': true}), isTrue);
    });

    test('parses verbose flag', () {
      expect(CliContext.parseVerbose({}), isFalse);
      expect(CliContext.parseVerbose({'verbose': false}), isFalse);
      expect(CliContext.parseVerbose({'verbose': true}), isTrue);
    });

    test('configures logging properly', () {
      CliContext.setupLogging(verbose: false);
      expect(Logger.root.level, equals(Level.WARNING));

      CliContext.setupLogging(verbose: true);
      expect(Logger.root.level, equals(Level.ALL));
    });

    test('creates reusable argument and flag templates', () {
      final pathArg = CliContext.pathArgument();
      expect(pathArg.name, equals('path'));
      expect(pathArg.abbreviation, equals('p'));
      expect(pathArg.defaultValue, equals('.'));

      final jsonFlag = CliContext.jsonFlag();
      expect(jsonFlag.name, equals('json'));
      expect(jsonFlag.abbreviation, equals('j'));

      final verboseFlag = CliContext.verboseFlag();
      expect(verboseFlag.name, equals('verbose'));
      expect(verboseFlag.abbreviation, equals('ver'));
    });
  });

  group('DartalyzerCli Framework', () {
    test('returns package version and name', () {
      final rootVersion = File('VERSION').readAsStringSync().trim();
      expect(DartalyzerCli.packageName, equals('dartalyzer'));
      expect(DartalyzerCli.packageVersion, equals(rootVersion));
      expect(
        DartalyzerCli.versionResponse(),
        contains('dartalyzer version ${DartalyzerCli.packageVersion}'),
      );
    });

    test('buildEntryBanner generates ASCII art and description', () async {
      final banner = await DartalyzerCli.buildEntryBanner();
      expect(banner, contains('Dartalyzer'));
      expect(banner, contains('____'));
    });

    test('execute executes --version flag cleanly via dartedExecute', () async {
      final result = await DartalyzerCli.execute(['-v']);
      expect(result.isSuccess, isTrue);
      expect(result.exitCode, equals(0));
    });

    test('execute executes --help flag cleanly via dartedExecute', () async {
      final result = await DartalyzerCli.execute(['-h']);
      expect(result.isSuccess, isTrue);
      expect(result.exitCode, equals(0));
    });

    test('execute executes custom command with arguments and flags', () async {
      Map<String, dynamic>? capturedArgs;
      Map<String, bool>? capturedFlags;

      final testCommand = DartedCommand(
        name: 'sample',
        helperDescription: 'Sample test command',
        arguments: [CliContext.pathArgument()],
        flags: [CliContext.jsonFlag(), CliContext.verboseFlag()],
        callback: (args, flags) async {
          capturedArgs = args;
          capturedFlags = flags;
        },
      );

      final result = await DartalyzerCli.execute(
        ['sample', '-p', 'my/custom/path', '-j', '--verbose'],
        commandsTree: [testCommand],
      );

      expect(result.isSuccess, isTrue);
      expect(result.exitCode, equals(0));
      expect(capturedArgs?['path'], equals('my/custom/path'));
      expect(capturedFlags?['json'], isTrue);
      expect(capturedFlags?['verbose'], isTrue);
    });

    test('execute reports failure for unknown command', () async {
      final result = await DartalyzerCli.execute([
        'nonexistent_command',
      ], commandsTree: []);
      expect(result.isSuccess, isFalse);
      expect(result.error, isNotNull);
    });
  });
}
