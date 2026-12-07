import 'package:darted_cli/console_helper.dart';
import 'package:darted_cli/darted_cli.dart';

import '../../cli_context.dart';
import '../../formatters/query_formatter.dart';
import 'query_helper.dart';

/// Creates the `search` subcommand for the `query` command group.
DartedCommand createQuerySearchCommand() {
  return DartedCommand(
    name: 'search',
    helperDescription:
        'Performs lexical full-text search across indexed symbols.',
    arguments: [
      DartedArgument(
        name: 'query',
        abbreviation: 'q',
        isMainReq: true,
        description: 'Lexical search pattern or query term',
      ),
      DartedArgument(
        name: 'limit',
        abbreviation: 'l',
        defaultValue: '20',
        description: 'Maximum number of results to return (default: 20)',
      ),
      CliContext.pathArgument(),
    ],
    flags: [DartedFlag.help, CliContext.jsonFlag(), CliContext.verboseFlag()],
    callback: (arguments, flags) async {
      final targetPath = CliContext.parsePath(arguments);
      final isJson = CliContext.parseJson(flags);
      final verbose = CliContext.parseVerbose(flags);
      CliContext.setupLogging(verbose: verbose);

      final queryTerm = arguments?['query']?.toString() ?? '';
      final limit = int.tryParse(arguments?['limit']?.toString() ?? '20') ?? 20;

      await QueryHelper.executeIndexQuery(
        targetPath: targetPath,
        isJson: isJson,
        action: (_, index) async {
          final results = await index.searchLexical(queryTerm, limit: limit);
          ConsoleHelper.write(
            QueryFormatter.formatSearchResults(results, isJson: isJson),
          );
        },
      );
    },
  );
}
