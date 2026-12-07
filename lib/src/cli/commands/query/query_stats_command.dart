import 'package:darted_cli/console_helper.dart';
import 'package:darted_cli/darted_cli.dart';

import '../../cli_context.dart';
import '../../formatters/query_formatter.dart';
import 'query_helper.dart';

/// Creates the `stats` subcommand for reporting aggregate index metrics.
DartedCommand createQueryStatsCommand() {
  return DartedCommand(
    name: 'stats',
    helperDescription:
        'Displays aggregate entity statistics from the persistent index.',
    arguments: [CliContext.pathArgument()],
    flags: [DartedFlag.help, CliContext.jsonFlag(), CliContext.verboseFlag()],
    callback: (arguments, flags) async {
      final targetPath = CliContext.parsePath(arguments);
      final isJson = CliContext.parseJson(flags);
      final verbose = CliContext.parseVerbose(flags);
      CliContext.setupLogging(verbose: verbose);

      await QueryHelper.executeIndexQuery(
        targetPath: targetPath,
        isJson: isJson,
        action: (_, index) async {
          final stats = await index.getStatistics();
          ConsoleHelper.write(
            QueryFormatter.formatStats(stats, isJson: isJson),
          );
        },
      );
    },
  );
}
