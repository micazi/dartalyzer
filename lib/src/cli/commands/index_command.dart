import 'dart:convert';

import 'package:darted_cli/console_helper.dart';
import 'package:darted_cli/darted_cli.dart';

import '../../coordinator/dartalyzer_coordinator.dart';
import '../cli_context.dart';
import '../formatters/operation_formatter.dart';

/// Creates the `index` command definition for the Dartalyzer CLI.
DartedCommand createIndexCommand() {
  return DartedCommand(
    name: 'index',
    helperDescription:
        'Builds or reconciles the persistent SQLite index (.dart_tool/dartalyzer/index.db).',
    arguments: [CliContext.pathArgument()],
    flags: [
      DartedFlag.help,
      DartedFlag(
        name: 'force',
        abbreviation: 'f',
        canBeNegated: false,
        appliedByDefault: false,
        description: 'Force complete index rebuild',
      ),
      DartedFlag(
        name: 'include-generated',
        abbreviation: 'g',
        canBeNegated: true,
        appliedByDefault: false,
        description: 'Include generated files (.g.dart, etc.)',
      ),
      CliContext.jsonFlag(),
      CliContext.verboseFlag(),
    ],
    callback: (arguments, flags) async {
      final targetPath = CliContext.parsePath(arguments);
      final isJson = CliContext.parseJson(flags);
      final verbose = CliContext.parseVerbose(flags);
      final force = flags?['force'] ?? false;
      final includeGenerated = flags?['include-generated'];
      CliContext.setupLogging(verbose: verbose);

      DartalyzerCoordinator? coordinator;
      try {
        coordinator = await DartalyzerCoordinator.open(targetPath);
        final result = await coordinator.index(
          force: force,
          includeGenerated: includeGenerated,
        );

        if (isJson) {
          ConsoleHelper.write(jsonEncode(result.toJson()));
        } else {
          ConsoleHelper.write(
            OperationFormatter.formatIndex(result, verbose: verbose),
          );
        }
      } catch (e) {
        if (isJson) {
          ConsoleHelper.write(
            jsonEncode({
              'index_failed': true,
              'error': e.toString(),
              'path': targetPath,
            }),
          );
        } else {
          ConsoleHelper.write(
            'Failed to index: $e'.withColor(ConsoleColor.red),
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
