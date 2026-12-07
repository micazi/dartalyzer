import 'package:darted_cli/console_helper.dart';
import 'package:darted_cli/darted_cli.dart';

import '../../../engines/analysis_engine/models/dart_relationship_model.dart';
import '../../../engines/analysis_engine/models/dart_symbol_model.dart';
import '../../../engines/analysis_engine/models/symbol_id_model.dart';
import '../../cli_context.dart';
import '../../formatters/query_formatter.dart';
import 'query_helper.dart';

/// Creates the `callers` subcommand for finding callers and call sites.
DartedCommand createQueryCallersCommand() {
  return DartedCommand(
    name: 'callers',
    helperDescription:
        'Finds caller symbols and discrete call sites for a target symbol.',
    arguments: [
      DartedArgument(
        name: 'target',
        abbreviation: 't',
        isMainReq: true,
        description: 'Target symbol name or canonical SymbolId',
      ),
      DartedArgument(
        name: 'limit',
        abbreviation: 'l',
        defaultValue: '100',
        description: 'Maximum callers/call-sites to return (default: 100)',
      ),
      CliContext.pathArgument(),
    ],
    flags: [DartedFlag.help, CliContext.jsonFlag(), CliContext.verboseFlag()],
    callback: (arguments, flags) async {
      final targetPath = CliContext.parsePath(arguments);
      final isJson = CliContext.parseJson(flags);
      final verbose = CliContext.parseVerbose(flags);
      CliContext.setupLogging(verbose: verbose);

      final targetStr = arguments?['target']?.toString() ?? '';
      final limit =
          int.tryParse(arguments?['limit']?.toString() ?? '100') ?? 100;

      await QueryHelper.executeIndexQuery(
        targetPath: targetPath,
        isJson: isJson,
        action: (_, index) async {
          final targetIds = await QueryHelper.resolveSymbolIds(
            index,
            targetStr,
          );

          final allCallers = <DartalyzerSymbol>[];
          final allCallSites = <DartalyzerRelationship>[];
          final seenCallerIds = <SymbolId>{};

          for (final id in targetIds) {
            final callers = await index.getCallers(id, limit: limit);
            for (final c in callers) {
              if (seenCallerIds.add(c.id)) {
                allCallers.add(c);
              }
            }
            final sites = await index.getCallSites(id, limit: limit);
            allCallSites.addAll(sites);
          }

          ConsoleHelper.write(
            QueryFormatter.formatCallers(
              target: targetStr,
              callers: allCallers,
              callSites: allCallSites,
              isJson: isJson,
            ),
          );
        },
      );
    },
  );
}
