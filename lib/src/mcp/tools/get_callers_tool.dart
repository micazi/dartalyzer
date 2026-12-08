import '../../engines/analysis_engine/models/dart_relationship_model.dart';
import '../../engines/analysis_engine/models/dart_symbol_model.dart';
import '../../engines/analysis_engine/models/symbol_id_model.dart';
import '../protocol/mcp_handler_contracts.dart';
import '../protocol/mcp_models.dart';
import '../session/mcp_project_session.dart';
import '../validation/mcp_input_validator.dart';
import 'mcp_tool_helpers.dart';

/// MCP tool (`dartalyzer_get_callers`) returning caller declarations and
/// discrete call sites targeting a symbol.
final class GetCallersTool implements McpToolHandler {
  static const int _maxTargetLength = 500;
  static const int _maxLimit = 500;
  static const int _maxOffset = 10000;
  static const Set<String> _allowedKeys = {'target', 'limit', 'offset'};

  final McpProjectSession _session;

  const GetCallersTool(this._session);

  @override
  McpToolDefinition get definition => const McpToolDefinition(
    name: 'dartalyzer_get_callers',
    description:
        'Finds caller declarations and discrete call/access sites targeting a symbol '
        '(supports function/method/constructor calls and getter/setter/field accesses).',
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
        'limit': {
          'type': 'integer',
          'minimum': 1,
          'maximum': _maxLimit,
          'default': 100,
          'description': 'Maximum callers/call sites per resolved symbol.',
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
      final targetIds = await McpSymbolResolver.resolveSymbolIds(index, target);
      final callers = <DartalyzerSymbol>[];
      final callSites = <DartalyzerRelationship>[];
      final seenCallerIds = <SymbolId>{};

      for (final id in targetIds) {
        final foundCallers = await index.getCallers(
          id,
          limit: limit,
          offset: offset,
        );
        for (final c in foundCallers) {
          if (seenCallerIds.add(c.id)) {
            callers.add(c);
          }
        }
        final sites = await index.getCallSites(
          id,
          limit: limit,
          offset: offset,
        );
        callSites.addAll(sites);
      }

      return McpToolResult.json({
        'target': target,
        'resolved_target_ids': targetIds
            .map((id) => id.canonicalValue)
            .toList(),
        'callers': callers.map((c) => c.toJson()).toList(),
        'call_sites': callSites.map((cs) => cs.toJson()).toList(),
        'index': freshness.toJson(),
      });
    });
  }
}
