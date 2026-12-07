import 'package:darted_cli/console_helper.dart';
import 'package:darted_cli/darted_cli.dart';

import '../../cli_context.dart';
import '../../formatters/query_formatter.dart';
import 'query_helper.dart';

/// Creates the `symbol` subcommand for looking up declarations.
DartedCommand createQuerySymbolCommand() {
  return DartedCommand(
    name: 'symbol',
    helperDescription:
        'Looks up symbol declarations by name or canonical SymbolId.',
    arguments: [
      DartedArgument(
        name: 'name',
        abbreviation: 'n',
        isMainReq: true,
        description: 'Symbol name or canonical SymbolId',
      ),
      CliContext.pathArgument(),
    ],
    flags: [DartedFlag.help, CliContext.jsonFlag(), CliContext.verboseFlag()],
    callback: (arguments, flags) async {
      final targetPath = CliContext.parsePath(arguments);
      final isJson = CliContext.parseJson(flags);
      final verbose = CliContext.parseVerbose(flags);
      CliContext.setupLogging(verbose: verbose);

      final symbolName = arguments?['name']?.toString() ?? '';

      await QueryHelper.executeIndexQuery(
        targetPath: targetPath,
        isJson: isJson,
        action: (_, index) async {
          final symbols = await QueryHelper.resolveSymbols(index, symbolName);
          ConsoleHelper.write(
            QueryFormatter.formatSymbols(symbols, isJson: isJson),
          );
        },
      );
    },
  );
}
