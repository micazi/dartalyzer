import 'dart:async';
import 'dart:io';

import 'package:darted_cli/darted_cli.dart';
import 'package:logging/logging.dart';

import '../../mcp/mcp_server.dart';
import '../../mcp/protocol/mcp_models.dart';
import '../../mcp/resources/mcp_default_resources.dart';
import '../../mcp/session/mcp_project_session.dart';
import '../../mcp/tools/mcp_default_tools.dart';
import '../../mcp/transport/stdio_mcp_transport.dart';
import '../cli_context.dart';
import '../dartalyzer_cli.dart';
import '../exit_codes.dart';

final _log = Logger('dartalyzer.cli.mcp');

/// Creates the `mcp` command definition for the Dartalyzer CLI.
///
/// Optional stream, exit-code, stderr, and [cancelTrigger] hooks allow
/// deterministic in-process testing without spawning a subprocess.
DartedCommand createMcpCommand({
  Stream<List<int>>? input,
  StreamSink<List<int>>? output,
  Future<void>? cancelTrigger,
  void Function(int code)? onExitCode,
  void Function(String line)? onStderr,
}) {
  return DartedCommand(
    name: 'mcp',
    helperDescription:
        'Starts a Model Context Protocol (MCP) JSON-RPC 2.0 server over stdio.',
    arguments: [CliContext.pathArgument()],
    flags: [DartedFlag.help, CliContext.verboseFlag()],
    callback: (arguments, flags) async {
      final writeStderr = onStderr ?? stderr.writeln;
      final setExitCode = onExitCode ?? (code) => exitCode = code;

      await runZoned(
        () async {
          final targetPath = CliContext.parsePath(arguments);
          final verbose = CliContext.parseVerbose(flags);
          CliContext.setupLogging(verbose: verbose);

          try {
            final session = await McpProjectSession.open(targetPath);
            final transport = StdioMcpTransport(input: input, output: output);
            final server = DartalyzerMcpServer(
              transport: transport,
              serverInfo: const McpServerInfo(
                name: DartalyzerCli.packageName,
                version: DartalyzerCli.packageVersion,
              ),
              tools: createDefaultMcpTools(session),
              resources: createDefaultMcpResources(session),
              onClose: session.close,
            );

            StreamSubscription<ProcessSignal>? sigintSub;
            StreamSubscription<ProcessSignal>? sigtermSub;

            if (cancelTrigger != null) {
              unawaited(cancelTrigger.then((_) => unawaited(server.close())));
            } else {
              sigintSub = _watchSignal(
                ProcessSignal.sigint,
                () => unawaited(server.close()),
              );
              sigtermSub = _watchSignal(
                ProcessSignal.sigterm,
                () => unawaited(server.close()),
              );
            }

            try {
              await server.serve();
            } finally {
              await sigintSub?.cancel();
              await sigtermSub?.cancel();
              await server.close();
            }
          } catch (e, st) {
            _log.severe('MCP server failed', e, st);
            writeStderr('MCP server error: $e');
            setExitCode(ExitCodes.error);
          }
        },
        zoneSpecification: ZoneSpecification(
          print: (_, _, _, line) => writeStderr(line),
        ),
      );
    },
  );
}

StreamSubscription<ProcessSignal>? _watchSignal(
  ProcessSignal signal,
  void Function() onSignal,
) {
  try {
    return signal.watch().listen((_) => onSignal());
  } catch (_) {
    // Signal watching is unsupported in some platforms/environments.
    return null;
  }
}
