import 'package:darted_cli/console_helper.dart';
import 'package:darted_cli/darted_cli.dart';

import '../../../engines/analysis_engine/enums/relationship_kind_enum.dart';
import '../../../engines/analysis_engine/models/dart_relationship_model.dart';
import '../../../engines/analysis_engine/models/dart_symbol_model.dart';
import '../../../engines/analysis_engine/models/symbol_id_model.dart';
import '../../cli_context.dart';
import '../../formatters/query_formatter.dart';
import 'query_helper.dart';

/// Creates the `references` subcommand for finding all incoming references to a symbol.
DartedCommand createQueryReferencesCommand() {
  return DartedCommand(
    name: 'references',
    helperDescription:
        'Finds all incoming semantic references (calls, reads, writes, instantiations, types) for a target symbol.',
    arguments: [
      DartedArgument(
        name: 'target',
        abbreviation: 't',
        isMainReq: true,
        description:
            'Target symbol name, qualified name (e.g. Class.member), or canonical SymbolId',
      ),
      DartedArgument(
        name: 'kind',
        abbreviation: 'k',
        description:
            'Optional comma-separated relationship kinds (e.g. calls,references,instantiates,implements)',
      ),
      DartedArgument(
        name: 'limit',
        abbreviation: 'l',
        defaultValue: '100',
        description:
            'Maximum referencers/reference sites to return (default: 100)',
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
      final kindRaw = arguments?['kind']?.toString();
      final limit =
          int.tryParse(arguments?['limit']?.toString() ?? '100') ?? 100;

      final Set<RelationshipKind>? kindsFilter;
      if (kindRaw != null && kindRaw.trim().isNotEmpty) {
        kindsFilter = kindRaw
            .split(',')
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .map(RelationshipKind.fromLabel)
            .toSet();
      } else {
        kindsFilter = null;
      }

      await QueryHelper.executeIndexQuery(
        targetPath: targetPath,
        isJson: isJson,
        action: (_, index) async {
          final targetIds = await QueryHelper.resolveSymbolIds(
            index,
            targetStr,
          );

          final allReferencers = <DartalyzerSymbol>[];
          final allReferences = <DartalyzerRelationship>[];
          final seenReferencerIds = <SymbolId>{};
          final seenReferenceKeys = <String>{};

          for (final id in targetIds) {
            final referencers = await index.getReferencers(
              id,
              kinds: kindsFilter,
              limit: limit,
            );
            for (final r in referencers) {
              if (seenReferencerIds.add(r.id)) {
                allReferencers.add(r);
              }
            }

            final refs = await index.getReferences(
              id,
              kinds: kindsFilter,
              limit: limit,
            );
            for (final ref in refs) {
              final loc = ref.location;
              final key =
                  '${ref.fromId}|${ref.toId}|${ref.kind.label}|'
                  '${loc?.filePath ?? ''}|${loc?.offset ?? -1}|${loc?.length ?? -1}';
              if (seenReferenceKeys.add(key)) {
                allReferences.add(ref);
              }
            }
          }

          ConsoleHelper.write(
            QueryFormatter.formatReferences(
              target: targetStr,
              resolvedTargetIds: targetIds
                  .map((id) => id.canonicalValue)
                  .toList(),
              referencers: allReferencers,
              references: allReferences,
              isJson: isJson,
            ),
          );
        },
      );
    },
  );
}
