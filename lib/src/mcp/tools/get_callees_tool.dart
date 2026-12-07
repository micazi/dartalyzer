import '../../engines/analysis_engine/models/dart_symbol_model.dart';
import '../../engines/analysis_engine/models/symbol_id_model.dart';
import '../protocol/mcp_handler_contracts.dart';
import '../protocol/mcp_models.dart';
import '../session/mcp_project_session.dart';
import '../validation/mcp_input_validator.dart';
import 'mcp_tool_helpers.dart';

/// MCP tool (`dartalyzer_get_callees`) returning callee declarations invoked
/// by a caller symbol.
final class GetCalleesTool implements McpToolHandler {
  static const int _maxCallerLength = 500;
  static const int _maxLimit = 500;
  static const int _maxOffset = 10000;
  static const Set<String> _allowedKeys = {'caller', 'limit', 'offset'};

  final McpProjectSession _session;

  const GetCalleesTool(this._session);

  @override
  McpToolDefinition get definition => const McpToolDefinition(
    name: 'dartalyzer_get_callees',
    description: 'Finds callee symbols invoked by a caller symbol.',
    inputSchema: {
      'type': 'object',
      'additionalProperties': false,
      'required': ['caller'],
      'properties': {
        'caller': {
          'type': 'string',
          'description': 'Caller symbol name or canonical SymbolId.',
        },
        'limit': {
          'type': 'integer',
          'minimum': 1,
          'maximum': _maxLimit,
          'default': 100,
          'description': 'Maximum callees per resolved symbol.',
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

    final caller = McpInputValidator.requireString(
      arguments,
      'caller',
      maxLength: _maxCallerLength,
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
      final callerIds = await McpSymbolResolver.resolveSymbolIds(index, caller);
      final callees = <DartalyzerSymbol>[];
      final seenCalleeIds = <SymbolId>{};

      for (final id in callerIds) {
        final found = await index.getCallees(id, limit: limit, offset: offset);
        for (final c in found) {
          if (seenCalleeIds.add(c.id)) {
            callees.add(c);
          }
        }
      }

      return McpToolResult.json({
        'caller': caller,
        'resolved_caller_ids': callerIds
            .map((id) => id.canonicalValue)
            .toList(),
        'callees': callees.map((c) => c.toJson()).toList(),
        'index': freshness.toJson(),
      });
    });
  }
}
