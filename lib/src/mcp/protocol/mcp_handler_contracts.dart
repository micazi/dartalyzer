import 'mcp_models.dart';

/// Contract for an executable MCP tool registered with [DartalyzerMcpServer].
abstract interface class McpToolHandler {
  /// Tool metadata and JSON input schema advertised via `tools/list`.
  McpToolDefinition get definition;

  /// Executes the tool with validated [arguments] and returns an [McpToolResult].
  Future<McpToolResult> execute(Map<String, dynamic> arguments);
}

/// Contract for a read-only MCP resource registered with [DartalyzerMcpServer].
abstract interface class McpResourceHandler {
  /// Resource metadata advertised via `resources/list`.
  McpResourceDefinition get definition;

  /// Reads the current resource content for `resources/read`.
  Future<McpResourceContent> read();
}
