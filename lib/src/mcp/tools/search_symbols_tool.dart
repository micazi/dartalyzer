import '../protocol/mcp_handler_contracts.dart';
import '../protocol/mcp_models.dart';
import '../session/mcp_project_session.dart';
import '../validation/mcp_input_validator.dart';

/// MCP tool (`dartalyzer_search_symbols`) performing ranked FTS5 lexical search.
final class SearchSymbolsTool implements McpToolHandler {
  static const int _maxQueryLength = 500;
  static const int _maxLimit = 200;
  static const int _maxOffset = 10000;
  static const Set<String> _allowedKeys = {'query', 'limit', 'offset'};

  final McpProjectSession _session;

  const SearchSymbolsTool(this._session);

  @override
  McpToolDefinition get definition => const McpToolDefinition(
    name: 'dartalyzer_search_symbols',
    description:
        'Performs FTS5 BM25 lexical search across indexed Dart symbols, '
        'type signatures, and doc comments.',
    inputSchema: {
      'type': 'object',
      'additionalProperties': false,
      'required': ['query'],
      'properties': {
        'query': {
          'type': 'string',
          'description': 'Lexical search term or CamelCase pattern.',
        },
        'limit': {
          'type': 'integer',
          'minimum': 1,
          'maximum': _maxLimit,
          'default': 20,
          'description': 'Maximum number of results to return (1-200).',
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

    final query = McpInputValidator.requireString(
      arguments,
      'query',
      maxLength: _maxQueryLength,
    );
    final limit =
        McpInputValidator.optionalInt(
          arguments,
          'limit',
          min: 1,
          max: _maxLimit,
          defaultValue: 20,
        ) ??
        20;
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
      final hits = await index.searchLexical(
        query,
        limit: limit,
        offset: offset,
      );
      return McpToolResult.json({
        'query': query,
        'count': hits.length,
        'results': hits
            .map(
              (r) => {
                'symbol': r.symbol.toJson(),
                if (r.matchSnippet != null) 'match_snippet': r.matchSnippet,
                'rank': r.rank,
              },
            )
            .toList(),
        'index': freshness.toJson(),
      });
    });
  }
}
