import '../protocol/mcp_handler_contracts.dart';
import '../protocol/mcp_models.dart';
import '../session/mcp_project_session.dart';
import '../tools/mcp_tool_helpers.dart';

/// MCP resource provider (`dartalyzer://context/project`) exposing project
/// topology, SDK constraints, source roots, and live index status.
final class ProjectContextResource implements McpResourceHandler {
  /// Canonical resource URI.
  static const String resourceUri = 'dartalyzer://context/project';

  final McpProjectSession _session;

  const ProjectContextResource(this._session);

  @override
  McpResourceDefinition get definition => const McpResourceDefinition(
    uri: resourceUri,
    name: 'Project Context',
    description:
        'Dart/Flutter project topology, SDK constraints, source roots, and '
        'live SQLite index status.',
  );

  @override
  Future<McpResourceContent> read() async {
    final snapshot = await _session.getProjectSnapshot();
    final status = await _session.getStatus(verifyFreshness: true);
    return McpResourceContent.json(
      uri: resourceUri,
      data: McpProjectSerializer.serializeProjectContext(
        snapshot: snapshot,
        status: status,
      ),
    );
  }
}
