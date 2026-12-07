import '../protocol/mcp_handler_contracts.dart';
import '../protocol/mcp_models.dart';
import '../session/mcp_project_session.dart';
import '../validation/mcp_input_validator.dart';
import 'mcp_tool_helpers.dart';

/// MCP tool (`dartalyzer_get_project_context`) returning project topology,
/// SDK constraints, source roots, dependency counts, and live index status.
final class GetProjectContextTool implements McpToolHandler {
  static const Set<String> _allowedKeys = <String>{};

  final McpProjectSession _session;

  const GetProjectContextTool(this._session);

  @override
  McpToolDefinition get definition => const McpToolDefinition(
    name: 'dartalyzer_get_project_context',
    description:
        'Returns Dart/Flutter project topology, SDK constraints, source roots, '
        'dependency counts, and live SQLite index status.',
    inputSchema: {
      'type': 'object',
      'additionalProperties': false,
      'properties': <String, dynamic>{},
    },
  );

  @override
  Future<McpToolResult> execute(Map<String, dynamic> arguments) async {
    McpInputValidator.rejectUnknownKeys(arguments, _allowedKeys);
    final snapshot = await _session.getProjectSnapshot();
    final status = await _session.getStatus(verifyFreshness: true);
    return McpToolResult.json(
      McpProjectSerializer.serializeProjectContext(
        snapshot: snapshot,
        status: status,
      ),
    );
  }
}
