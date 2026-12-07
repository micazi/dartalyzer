import '../protocol/mcp_handler_contracts.dart';
import '../session/mcp_project_session.dart';
import 'dependencies_resource.dart';
import 'index_stats_resource.dart';
import 'project_context_resource.dart';

/// Builds the complete set of approved Dartalyzer MCP resource providers.
List<McpResourceHandler> createDefaultMcpResources(McpProjectSession session) {
  return [
    ProjectContextResource(session),
    DependenciesResource(session),
    IndexStatsResource(session),
  ];
}
