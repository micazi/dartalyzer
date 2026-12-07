import 'package:darted_cli/console_helper.dart';
import 'package:darted_cli/darted_cli.dart';

import '../../../engines/analysis_engine/models/dart_symbol_model.dart';
import '../../../engines/analysis_engine/models/symbol_id_model.dart';
import '../../cli_context.dart';
import '../../formatters/query_formatter.dart';
import 'query_helper.dart';

/// Creates the `callees` subcommand for finding invoked symbols.
DartedCommand createQueryCalleesCommand() {
  return DartedCommand(
    name: 'callees',
    helperDescription: 'Finds symbols invoked by a specified caller symbol.',
    arguments: [
      DartedArgument(
        name: 'caller',
        abbreviation: 'c',
        isMainReq: true,
        description: 'Caller symbol name or canonical SymbolId',
      ),
      DartedArgument(
        name: 'limit',
        abbreviation: 'l',
        defaultValue: '100',
        description: 'Maximum callees to return (default: 100)',
      ),
      CliContext.pathArgument(),
    ],
    flags: [DartedFlag.help, CliContext.jsonFlag(), CliContext.verboseFlag()],
    callback: (arguments, flags) async {
      final targetPath = CliContext.parsePath(arguments);
      final isJson = CliContext.parseJson(flags);
      final verbose = CliContext.parseVerbose(flags);
      CliContext.setupLogging(verbose: verbose);

      final callerStr = arguments?['caller']?.toString() ?? '';
      final limit =
          int.tryParse(arguments?['limit']?.toString() ?? '100') ?? 100;

      await QueryHelper.executeIndexQuery(
        targetPath: targetPath,
        isJson: isJson,
        action: (_, index) async {
          final callerIds = await QueryHelper.resolveSymbolIds(
            index,
            callerStr,
          );

          final allCallees = <DartalyzerSymbol>[];
          final seenCalleeIds = <SymbolId>{};

          for (final id in callerIds) {
            final callees = await index.getCallees(id, limit: limit);
            for (final c in callees) {
              if (seenCalleeIds.add(c.id)) {
                allCallees.add(c);
              }
            }
          }

          ConsoleHelper.write(
            QueryFormatter.formatCallees(
              caller: callerStr,
              callees: allCallees,
              isJson: isJson,
            ),
          );
        },
      );
    },
  );
}
