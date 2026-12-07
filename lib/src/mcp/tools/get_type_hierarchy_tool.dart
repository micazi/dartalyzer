import '../../engines/analysis_engine/models/dart_symbol_model.dart';
import '../../engines/analysis_engine/models/symbol_id_model.dart';
import '../protocol/mcp_handler_contracts.dart';
import '../protocol/mcp_models.dart';
import '../session/mcp_project_session.dart';
import '../validation/mcp_input_validator.dart';
import 'mcp_tool_helpers.dart';

/// MCP tool (`dartalyzer_get_type_hierarchy`) traversing superclass,
/// direct subclasses, and interface implementations.
final class GetTypeHierarchyTool implements McpToolHandler {
  static const int _maxSymbolLength = 500;
  static const int _maxLimit = 500;
  static const int _maxOffset = 10000;
  static const Set<String> _allowedKeys = {'symbol', 'limit', 'offset'};

  final McpProjectSession _session;

  const GetTypeHierarchyTool(this._session);

  @override
  McpToolDefinition get definition => const McpToolDefinition(
    name: 'dartalyzer_get_type_hierarchy',
    description:
        'Traverses type inheritance (superclass, direct subclasses, and '
        'interface implementations) for a class or interface.',
    inputSchema: {
      'type': 'object',
      'additionalProperties': false,
      'required': ['symbol'],
      'properties': {
        'symbol': {
          'type': 'string',
          'description': 'Class or interface name or canonical SymbolId.',
        },
        'limit': {
          'type': 'integer',
          'minimum': 1,
          'maximum': _maxLimit,
          'default': 100,
          'description':
              'Maximum subclasses/implementations per resolved symbol.',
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

    final symbolQuery = McpInputValidator.requireString(
      arguments,
      'symbol',
      maxLength: _maxSymbolLength,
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

    return _session.withIndex((index, freshness) async {
      final symbolIds = await McpSymbolResolver.resolveSymbolIds(
        index,
        symbolQuery,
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

        final subs = await index.getSubclasses(
          id,
          limit: limit,
          offset: offset,
        );
        for (final s in subs) {
          if (seenSubIds.add(s.id)) {
            subclasses.add(s);
          }
        }

        final imps = await index.getImplementations(
          id,
          limit: limit,
          offset: offset,
        );
        for (final imp in imps) {
          if (seenImpIds.add(imp.id)) {
            implementations.add(imp);
          }
        }
      }

      return McpToolResult.json({
        'symbol': symbolQuery,
        'resolved_symbol_ids': symbolIds
            .map((id) => id.canonicalValue)
            .toList(),
        'superclass': superclass?.toJson(),
        'subclasses': subclasses.map((s) => s.toJson()).toList(),
        'implementations': implementations.map((i) => i.toJson()).toList(),
        'index': freshness.toJson(),
      });
    });
  }
}
