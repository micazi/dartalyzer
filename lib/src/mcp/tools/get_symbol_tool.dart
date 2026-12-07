import '../protocol/mcp_handler_contracts.dart';
import '../protocol/mcp_models.dart';
import '../session/mcp_project_session.dart';
import '../validation/mcp_input_validator.dart';
import 'mcp_tool_helpers.dart';

/// MCP tool (`dartalyzer_get_symbol`) looking up declarations by canonical
/// `SymbolId` or declaration name.
final class GetSymbolTool implements McpToolHandler {
  static const int _maxSymbolLength = 500;
  static const Set<String> _allowedKeys = {'symbol'};

  final McpProjectSession _session;

  const GetSymbolTool(this._session);

  @override
  McpToolDefinition get definition => const McpToolDefinition(
    name: 'dartalyzer_get_symbol',
    description:
        'Looks up Dart symbol declarations by canonical SymbolId or name.',
    inputSchema: {
      'type': 'object',
      'additionalProperties': false,
      'required': ['symbol'],
      'properties': {
        'symbol': {
          'type': 'string',
          'description': 'Symbol name or canonical SymbolId.',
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

    return _session.withIndex((index, freshness) async {
      final symbols = await McpSymbolResolver.resolveSymbols(
        index,
        symbolQuery,
      );
      return McpToolResult.json({
        'query': symbolQuery,
        'count': symbols.length,
        'symbols': symbols.map((s) => s.toJson()).toList(),
        'index': freshness.toJson(),
      });
    });
  }
}
