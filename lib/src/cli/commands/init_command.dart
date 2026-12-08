import 'dart:convert';
import 'dart:io';

import 'package:darted_cli/console_helper.dart';
import 'package:darted_cli/darted_cli.dart';

import '../../coordinator/dartalyzer_coordinator.dart';
import '../../engines/shared/models/dartalyzer_config_model.dart';
import '../cli_context.dart';

/// Creates the `init` command definition for the Dartalyzer CLI.
DartedCommand createInitCommand() {
  return DartedCommand(
    name: 'init',
    helperDescription:
        'Initializes Dartalyzer configuration (.dartalyzer/config.json) and directory structure.',
    arguments: [CliContext.pathArgument()],
    flags: [
      DartedFlag.help,
      DartedFlag(
        name: 'overwrite',
        abbreviation: 'o',
        canBeNegated: false,
        appliedByDefault: false,
      ),
      CliContext.jsonFlag(),
      CliContext.verboseFlag(),
    ],
    callback: (arguments, flags) async {
      final targetPath = CliContext.parsePath(arguments);
      final isJson = CliContext.parseJson(flags);
      final verbose = CliContext.parseVerbose(flags);
      CliContext.setupLogging(verbose: verbose);

      final overwrite = flags?['overwrite'] ?? false;
      final configPath = DartalyzerConfig.resolveConfigPath(targetPath);
      final existedBefore = File(configPath).existsSync();

      DartalyzerCoordinator? coordinator;
      try {
        coordinator = await DartalyzerCoordinator.initialize(
          targetPath,
          overwriteConfig: overwrite,
        );
        final created = !existedBefore || overwrite;

        if (isJson) {
          ConsoleHelper.write(
            jsonEncode({
              'initialized': true,
              'path': targetPath,
              'config_created': created,
              'config_path': configPath,
            }),
          );
        } else {
          if (created) {
            ConsoleHelper.write(
              'Initialized Dartalyzer configuration at: $configPath'.withColor(
                ConsoleColor.green,
              ),
            );
          } else {
            ConsoleHelper.write(
              'Configuration already exists at: $configPath (use --overwrite to replace)'
                  .withColor(ConsoleColor.yellow),
            );
          }
        }
      } catch (e) {
        if (isJson) {
          ConsoleHelper.write(
            jsonEncode({
              'initialized': false,
              'error': e.toString(),
              'path': targetPath,
            }),
          );
        } else {
          ConsoleHelper.write(
            'Failed to initialize: $e'.withColor(ConsoleColor.red),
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
