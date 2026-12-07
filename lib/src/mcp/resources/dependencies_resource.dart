import '../protocol/mcp_handler_contracts.dart';
import '../protocol/mcp_models.dart';
import '../session/mcp_project_session.dart';
import '../tools/mcp_tool_helpers.dart';

/// MCP resource provider (`dartalyzer://context/dependencies`) exposing
/// declared and resolved package dependencies.
final class DependenciesResource implements McpResourceHandler {
  /// Canonical resource URI.
  static const String resourceUri = 'dartalyzer://context/dependencies';

  final McpProjectSession _session;

  const DependenciesResource(this._session);

  @override
  McpResourceDefinition get definition => const McpResourceDefinition(
    uri: resourceUri,
    name: 'Project Dependencies',
    description:
        'Declared dependencies from pubspec.yaml and resolved packages from '
        'pubspec.lock.',
  );

  @override
  Future<McpResourceContent> read() async {
    final snapshot = await _session.getProjectSnapshot();
    return McpResourceContent.json(
      uri: resourceUri,
      data: McpProjectSerializer.serializeDependencies(snapshot),
    );
  }
}
