import 'dart:convert';

import 'package:darted_cli/console_helper.dart';
import 'package:darted_cli/darted_cli.dart';

import '../../coordinator/dartalyzer_coordinator.dart';
import '../cli_context.dart';

/// Creates the `clean` command definition for the Dartalyzer CLI.
DartedCommand createCleanCommand() {
  return DartedCommand(
    name: 'clean',
    helperDescription:
        'Safely removes generated cache and index artifacts under .dart_tool/dartalyzer/.',
    arguments: [CliContext.pathArgument()],
    flags: [
      DartedFlag.help,
      DartedFlag(
        name: 'docs',
        abbreviation: 'd',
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

      final includeDocs = flags?['docs'] ?? false;

      DartalyzerCoordinator? coordinator;
      try {
        coordinator = await DartalyzerCoordinator.open(targetPath);
        final result = await coordinator.clean(includeDocs: includeDocs);

        if (isJson) {
          ConsoleHelper.write(
            jsonEncode({
              'cleaned': true,
              'path': targetPath,
              'cleaned_index': result.cleanedIndex,
              'cleaned_docs': result.cleanedDocs,
              'removed_paths': result.removedPaths,
            }),
          );
        } else {
          if (result.removedPaths.isEmpty) {
            ConsoleHelper.write(
              'No generated artifacts found to clean.'.withColor(
                ConsoleColor.grey,
              ),
            );
          } else {
            ConsoleHelper.write(
              'Successfully cleaned generated Dartalyzer artifacts:'.withColor(
                ConsoleColor.green,
              ),
            );
            for (final p in result.removedPaths) {
              ConsoleHelper.write('  - $p'.withColor(ConsoleColor.white));
            }
          }
        }
      } catch (e) {
        if (isJson) {
          ConsoleHelper.write(
            jsonEncode({
              'cleaned': false,
              'error': e.toString(),
              'path': targetPath,
            }),
          );
        } else {
          ConsoleHelper.write(
            'Failed to clean artifacts: $e'.withColor(ConsoleColor.red),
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
