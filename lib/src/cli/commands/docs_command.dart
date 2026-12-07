import 'dart:convert';

import 'package:darted_cli/console_helper.dart';
import 'package:darted_cli/darted_cli.dart';

import '../../coordinator/dartalyzer_coordinator.dart';
import '../cli_context.dart';
import '../formatters/operation_formatter.dart';

/// Creates the `docs` command definition for the Dartalyzer CLI.
DartedCommand createDocsCommand() {
  return DartedCommand(
    name: 'docs',
    helperDescription:
        'Generates structured markdown documentation under .dartalyzer/docs/.',
    arguments: [
      CliContext.pathArgument(),
      DartedArgument(
        name: 'out',
        abbreviation: 'o',
        isMainReq: false,
        description: 'Custom output directory for documentation',
      ),
    ],
    flags: [DartedFlag.help, CliContext.jsonFlag(), CliContext.verboseFlag()],
    callback: (arguments, flags) async {
      final targetPath = CliContext.parsePath(arguments);
      final outDir = arguments?['out'] as String?;
      final isJson = CliContext.parseJson(flags);
      final verbose = CliContext.parseVerbose(flags);
      CliContext.setupLogging(verbose: verbose);

      DartalyzerCoordinator? coordinator;
      try {
        coordinator = await DartalyzerCoordinator.open(targetPath);
        final result = await coordinator.writeDocumentation(
          outputDirectory: outDir,
        );

        if (isJson) {
          ConsoleHelper.write(jsonEncode(result.toJson()));
        } else {
          ConsoleHelper.write(OperationFormatter.formatDocs(result));
        }
      } catch (e) {
        if (isJson) {
          ConsoleHelper.write(
            jsonEncode({
              'docs_failed': true,
              'error': e.toString(),
              'path': targetPath,
            }),
          );
        } else {
          ConsoleHelper.write(
            'Failed to generate documentation: $e'.withColor(ConsoleColor.red),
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
