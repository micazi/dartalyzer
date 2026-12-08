import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dartalyzer/src/cli/cli_context.dart';
import 'package:dartalyzer/src/cli/commands/mcp_command.dart';
import 'package:dartalyzer/src/cli/dartalyzer_cli.dart';
import 'package:dartalyzer/src/cli/exit_codes.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../../../test_helpers/cli_test_harness.dart';

void main() {
  group('mcp command', () {
    late Directory tempDir;

    setUp(() {
      tempDir = CliTestHarness.createTempProject(
        name: 'mcp_cmd_unit_test',
        files: {'lib/app.dart': 'int answer() => 42;'},
      );
    });

    tearDown(() {
      CliContext.resetLogging();
      CliTestHarness.deleteTempProject(tempDir);
    });

    test('is registered in DartalyzerCli.buildCommandsTree()', () {
      final tree = DartalyzerCli.buildCommandsTree();
      final mcpCmd = tree.where((c) => c.name == 'mcp').toList();
      expect(mcpCmd, hasLength(1));

      final cmd = mcpCmd.single;
      expect(cmd.arguments?.any((a) => a?.name == 'path'), isTrue);
      expect(cmd.flags?.any((f) => f.name == 'verbose'), isTrue);
      expect(cmd.flags?.any((f) => f.name == 'help'), isTrue);
    });

    test('executes mcp --help cleanly with exit code 0', () async {
      final result = await DartalyzerCli.execute(['mcp', '--help']);
      expect(result.isSuccess, isTrue);
      expect(result.exitCode, equals(0));
    });

    test(
      'serves initialize and ping in-process and closes cleanly on cancelTrigger',
      () async {
        final inputController = StreamController<List<int>>();
        final outputController = StreamController<List<int>>();
        final cancelCompleter = Completer<void>();
        final stderrLines = <String>[];
        final outputLines = <String>[];
        int? capturedExitCode;

        final pingDone = Completer<void>();
        final outputDone = outputController.stream
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .listen((line) {
              outputLines.add(line);
              if (outputLines.length >= 2 && !pingDone.isCompleted) {
                pingDone.complete();
              }
            })
            .asFuture<void>();

        final cmd = createMcpCommand(
          input: inputController.stream,
          output: outputController.sink,
          cancelTrigger: cancelCompleter.future,
          onExitCode: (code) => capturedExitCode = code,
          onStderr: stderrLines.add,
        );

        final execFuture = DartalyzerCli.execute(
          ['mcp', '-p', tempDir.path],
          commandsTree: [cmd],
        );

        inputController.add(
          utf8.encode(
            '${jsonEncode({
              'jsonrpc': '2.0',
              'id': 1,
              'method': 'initialize',
              'params': {'protocolVersion': '2025-03-26'},
            })}\n',
          ),
        );
        inputController.add(
          utf8.encode(
            '${jsonEncode({'jsonrpc': '2.0', 'method': 'notifications/initialized'})}\n',
          ),
        );
        inputController.add(
          utf8.encode(
            '${jsonEncode({'jsonrpc': '2.0', 'id': 2, 'method': 'ping'})}\n',
          ),
        );

        await pingDone.future.timeout(const Duration(seconds: 10));
        cancelCompleter.complete();

        final result = await execFuture.timeout(const Duration(seconds: 10));
        unawaited(inputController.close());
        await outputDone.timeout(const Duration(seconds: 10));

        expect(result.isSuccess, isTrue);
        expect(capturedExitCode, isNull);
        expect(outputLines, hasLength(2));

        final initResp = jsonDecode(outputLines[0]) as Map<String, dynamic>;
        expect(initResp['id'], equals(1));
        expect(
          (initResp['result'] as Map<String, dynamic>)['serverInfo'],
          containsPair('name', 'dartalyzer'),
        );

        final pingResp = jsonDecode(outputLines[1]) as Map<String, dynamic>;
        expect(pingResp['id'], equals(2));
        expect(pingResp['result'], equals(<String, dynamic>{}));
      },
    );

    test(
      'handles startup failure via stderr and non-zero exit code with empty output',
      () async {
        final inputController = StreamController<List<int>>();
        final outputController = StreamController<List<int>>();
        final stderrLines = <String>[];
        final outputBytes = <int>[];
        int? capturedExitCode;

        final outputSub = outputController.stream.listen(outputBytes.addAll);
        final invalidPath = p.join(tempDir.path, 'does_not_exist');

        final cmd = createMcpCommand(
          input: inputController.stream,
          output: outputController.sink,
          onExitCode: (code) => capturedExitCode = code,
          onStderr: stderrLines.add,
        );

        final result = await DartalyzerCli.execute(
          ['mcp', '-p', invalidPath],
          commandsTree: [cmd],
        );

        await outputSub.cancel();
        unawaited(inputController.close());
        unawaited(outputController.close());

        expect(result.error, isNull);
        expect(capturedExitCode, equals(ExitCodes.error));
        expect(outputBytes, isEmpty);
        expect(stderrLines, isNotEmpty);
        expect(stderrLines.join('\n'), contains('MCP server error:'));
      },
    );
  });
}
