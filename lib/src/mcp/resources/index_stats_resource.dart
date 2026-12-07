import '../protocol/mcp_handler_contracts.dart';
import '../protocol/mcp_models.dart';
import '../session/mcp_project_session.dart';

/// MCP resource provider (`dartalyzer://index/stats`) exposing typed
/// `IndexStatistics` and live index freshness metadata.
final class IndexStatsResource implements McpResourceHandler {
  /// Canonical resource URI.
  static const String resourceUri = 'dartalyzer://index/stats';

  final McpProjectSession _session;

  const IndexStatsResource(this._session);

  @override
  McpResourceDefinition get definition => const McpResourceDefinition(
    uri: resourceUri,
    name: 'Index Statistics',
    description:
        'Aggregate file, symbol, relationship, and diagnostic counts plus '
        'live freshness metadata for the SQLite index.',
  );

  @override
  Future<McpResourceContent> read() {
    return _session.withIndex((index, freshness) async {
      final stats = await index.getStatistics();
      return McpResourceContent.json(
        uri: resourceUri,
        data: {'statistics': stats.toJson(), 'index': freshness.toJson()},
      );
    });
  }
}
