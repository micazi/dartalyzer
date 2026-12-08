import 'dart:convert';

import 'package:darted_cli/console_helper.dart';
import 'package:darted_cli/darted_cli.dart';

import '../../coordinator/dartalyzer_coordinator.dart';
import '../cli_context.dart';
import '../formatters/status_formatter.dart';

/// Creates the `status` command definition for the Dartalyzer CLI.
DartedCommand createStatusCommand() {
  return DartedCommand(
    name: 'status',
    helperDescription:
        'Inspects operational and index health across configuration and persistent index.',
    arguments: [CliContext.pathArgument()],
    flags: [DartedFlag.help, CliContext.jsonFlag(), CliContext.verboseFlag()],
    callback: (arguments, flags) async {
      final targetPath = CliContext.parsePath(arguments);
      final isJson = CliContext.parseJson(flags);
      final verbose = CliContext.parseVerbose(flags);
      CliContext.setupLogging(verbose: verbose);

      DartalyzerCoordinator? coordinator;
      try {
        coordinator = await DartalyzerCoordinator.open(targetPath);
        final status = await coordinator.status();

        if (isJson) {
          ConsoleHelper.write(jsonEncode(status.toJson()));
        } else {
          ConsoleHelper.write(StatusFormatter.format(status));
        }
      } catch (e) {
        if (isJson) {
          ConsoleHelper.write(
            jsonEncode({
              'status_failed': true,
              'error': e.toString(),
              'path': targetPath,
            }),
          );
        } else {
          ConsoleHelper.write(
            'Failed to inspect status: $e'.withColor(ConsoleColor.red),
          );
        }
        rethrow;
      } finally {
        if (coordinator != null && !coordinator.isClosed) {
          await coordinator.close();
        }
      }
    },
  );
}
