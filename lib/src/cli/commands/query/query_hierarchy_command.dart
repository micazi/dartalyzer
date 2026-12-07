import 'package:darted_cli/console_helper.dart';
import 'package:darted_cli/darted_cli.dart';

import '../../../engines/analysis_engine/models/dart_symbol_model.dart';
import '../../../engines/analysis_engine/models/symbol_id_model.dart';
import '../../cli_context.dart';
import '../../formatters/query_formatter.dart';
import 'query_helper.dart';

/// Creates the `hierarchy` subcommand for traversing class inheritance and interfaces.
DartedCommand createQueryHierarchyCommand() {
  return DartedCommand(
    name: 'hierarchy',
    helperDescription:
        'Traverses type inheritance (superclass, subclasses, implementations).',
    arguments: [
      DartedArgument(
        name: 'symbol',
        abbreviation: 's',
        isMainReq: true,
        description: 'Class or interface name or canonical SymbolId',
      ),
      CliContext.pathArgument(),
    ],
    flags: [DartedFlag.help, CliContext.jsonFlag(), CliContext.verboseFlag()],
    callback: (arguments, flags) async {
      final targetPath = CliContext.parsePath(arguments);
      final isJson = CliContext.parseJson(flags);
      final verbose = CliContext.parseVerbose(flags);
      CliContext.setupLogging(verbose: verbose);

      final symbolStr = arguments?['symbol']?.toString() ?? '';

      await QueryHelper.executeIndexQuery(
        targetPath: targetPath,
        isJson: isJson,
        action: (_, index) async {
          final symbolIds = await QueryHelper.resolveSymbolIds(
            index,
            symbolStr,
          );

          DartalyzerSymbol? superclass;
          final subclasses = <DartalyzerSymbol>[];
          final implementations = <DartalyzerSymbol>[];
          final seenSubIds = <SymbolId>{};
          final seenImpIds = <SymbolId>{};

          for (final id in symbolIds) {
            final sup = await index.getSuperclass(id);
            if (sup != null && superclass == null) {
              superclass = sup;
            }

            final subs = await index.getSubclasses(id);
            for (final s in subs) {
              if (seenSubIds.add(s.id)) {
                subclasses.add(s);
              }
            }

            final imps = await index.getImplementations(id);
            for (final imp in imps) {
              if (seenImpIds.add(imp.id)) {
                implementations.add(imp);
              }
            }
          }

          ConsoleHelper.write(
            QueryFormatter.formatHierarchy(
              symbol: symbolStr,
              superclass: superclass,
              subclasses: subclasses,
              implementations: implementations,
              isJson: isJson,
            ),
          );
        },
      );
    },
  );
}
