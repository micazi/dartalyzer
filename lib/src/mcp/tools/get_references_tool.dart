import '../../engines/analysis_engine/enums/relationship_kind_enum.dart';
import '../../engines/analysis_engine/models/dart_relationship_model.dart';
import '../../engines/analysis_engine/models/dart_symbol_model.dart';
import '../../engines/analysis_engine/models/symbol_id_model.dart';
import '../protocol/mcp_handler_contracts.dart';
import '../protocol/mcp_models.dart';
import '../session/mcp_project_session.dart';
import '../validation/mcp_input_validator.dart';
import 'mcp_tool_helpers.dart';

/// MCP tool (`dartalyzer_get_references`) returning all incoming semantic
/// references (calls, reads, writes, instantiations, types, hierarchy, annotations)
/// targeting a symbol.
final class GetReferencesTool implements McpToolHandler {
  static const int _maxTargetLength = 500;
  static const int _maxKindsCount = 20;
  static const int _maxLimit = 500;
  static const int _maxOffset = 10000;
  static const Set<String> _allowedKeys = {
    'target',
    'kinds',
    'limit',
    'offset',
  };

  final McpProjectSession _session;

  const GetReferencesTool(this._session);

  @override
  McpToolDefinition get definition => const McpToolDefinition(
    name: 'dartalyzer_get_references',
    description:
        'Finds all incoming semantic references (calls, reads, writes, tear-offs, '
        'instantiations, type references, inheritance, annotations) targeting a symbol.',
    inputSchema: {
      'type': 'object',
      'additionalProperties': false,
      'required': ['target'],
      'properties': {
        'target': {
          'type': 'string',
          'description':
              'Target symbol name, qualified name (e.g. Class.member), or canonical SymbolId.',
        },
        'kinds': {
          'type': 'array',
          'items': {'type': 'string'},
          'description':
              'Optional list of relationship kinds to filter by (e.g. calls, references, instantiates, implements).',
        },
        'limit': {
          'type': 'integer',
          'minimum': 1,
          'maximum': _maxLimit,
          'default': 100,
          'description': 'Maximum referencers/references per resolved symbol.',
        },
        'offset': {
          'type': 'integer',
          'minimum': 0,
          'maximum': _maxOffset,
          'default': 0,
          'description': 'Pagination offset (default: 0).',
        },
      },
    },
  );

  @override
  Future<McpToolResult> execute(Map<String, dynamic> arguments) async {
    McpInputValidator.rejectUnknownKeys(arguments, _allowedKeys);

    final target = McpInputValidator.requireString(
      arguments,
      'target',
      maxLength: _maxTargetLength,
    );
    final rawKinds = McpInputValidator.optionalStringList(
      arguments,
      'kinds',
      maxItems: _maxKindsCount,
    );
    final limit =
        McpInputValidator.optionalInt(
          arguments,
          'limit',
          min: 1,
          max: _maxLimit,
          defaultValue: 100,
        ) ??
        100;
    final offset =
        McpInputValidator.optionalInt(
          arguments,
          'offset',
          min: 0,
          max: _maxOffset,
          defaultValue: 0,
        ) ??
        0;

    final Set<RelationshipKind>? kindsFilter;
    if (rawKinds != null && rawKinds.isNotEmpty) {
      final parsed = <RelationshipKind>{};
      for (var i = 0; i < rawKinds.length; i++) {
        final label = rawKinds[i].trim();
        try {
          parsed.add(RelationshipKind.fromLabel(label));
        } on ArgumentError {
          final allowed = RelationshipKind.values
              .map((k) => k.label)
              .join(', ');
          throw McpValidationException(
            'Parameter "kinds[$i]" must be one of: $allowed.',
            field: 'kinds',
          );
        }
      }
      kindsFilter = parsed;
    } else {
      kindsFilter = null;
    }

    return _session.withIndex((index, freshness) async {
      final targetIds = await McpSymbolResolver.resolveSymbolIds(index, target);
      final referencers = <DartalyzerSymbol>[];
      final references = <DartalyzerRelationship>[];
      final seenReferencerIds = <SymbolId>{};
      final seenReferenceKeys = <String>{};

      for (final id in targetIds) {
        final foundReferencers = await index.getReferencers(
          id,
          kinds: kindsFilter,
          limit: limit,
          offset: offset,
        );
        for (final r in foundReferencers) {
          if (seenReferencerIds.add(r.id)) {
            referencers.add(r);
          }
        }

        final foundRefs = await index.getReferences(
          id,
          kinds: kindsFilter,
          limit: limit,
          offset: offset,
        );
        for (final ref in foundRefs) {
          final loc = ref.location;
          final key =
              '${ref.fromId}|${ref.toId}|${ref.kind.label}|'
              '${loc?.filePath ?? ''}|${loc?.offset ?? -1}|${loc?.length ?? -1}';
          if (seenReferenceKeys.add(key)) {
            references.add(ref);
          }
        }
      }

      final countsByKind = <String, int>{};
      for (final r in references) {
        final label = r.kind.label;
        countsByKind[label] = (countsByKind[label] ?? 0) + 1;
      }
      final sortedCounts = Map<String, int>.fromEntries(
        countsByKind.entries.toList()..sort((a, b) => a.key.compareTo(b.key)),
      );

      return McpToolResult.json({
        'target': target,
        'resolved_target_ids': targetIds
            .map((id) => id.canonicalValue)
            .toList(),
        'referencers': referencers.map((r) => r.toJson()).toList(),
        'references': references.map((r) => r.toJson()).toList(),
        'counts_by_kind': sortedCounts,
        'index': freshness.toJson(),
      });
    });
  }
}
