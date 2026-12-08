import 'dart:convert';

/// Supported Model Context Protocol (MCP) protocol revisions and negotiation.
abstract final class McpProtocolVersion {
  /// MCP 2025-03-26 revision.
  static const String v2025_03_26 = '2025-03-26';

  /// MCP 2024-11-05 revision.
  static const String v2024_11_05 = '2024-11-05';

  /// Preferred latest protocol version advertised by Dartalyzer.
  static const String latest = v2025_03_26;

  /// All supported protocol versions in preference order.
  static const List<String> supported = [v2025_03_26, v2024_11_05];

  /// Negotiates the effective protocol version given the client's [requested] version.
  static String negotiate(String requested) {
    if (supported.contains(requested)) {
      return requested;
    }
    return latest;
  }
}

/// Server identity metadata returned during MCP `initialize`.
final class McpServerInfo {
  /// Server name.
  final String name;

  /// Server semantic version.
  final String version;

  const McpServerInfo({this.name = 'dartalyzer', this.version = '1.1.0'});

  Map<String, dynamic> toJson() => {'name': name, 'version': version};
}

/// MCP server capabilities advertised during `initialize`.
///
/// Serializes capability sub-objects per the MCP schema rather than booleans.
final class McpCapabilities {
  /// Whether `tools/list` and `tools/call` are supported.
  final bool tools;

  /// Whether `resources/list` and `resources/read` are supported.
  final bool resources;

  const McpCapabilities({this.tools = true, this.resources = true});

  Map<String, dynamic> toJson() => {
    if (tools) 'tools': {'listChanged': false},
    if (resources) 'resources': {'subscribe': false, 'listChanged': false},
  };
}

/// Result payload returned for the MCP `initialize` request.
final class McpInitializeResult {
  /// Negotiated MCP protocol version.
  final String protocolVersion;

  /// Advertised server capabilities.
  final McpCapabilities capabilities;

  /// Server identity metadata.
  final McpServerInfo serverInfo;

  const McpInitializeResult({
    required this.protocolVersion,
    required this.capabilities,
    required this.serverInfo,
  });

  Map<String, dynamic> toJson() => {
    'protocolVersion': protocolVersion,
    'capabilities': capabilities.toJson(),
    'serverInfo': serverInfo.toJson(),
  };
}

/// Metadata and JSON Schema describing an MCP tool.
final class McpToolDefinition {
  /// Unique tool name (e.g. `dartalyzer_search_symbols`).
  final String name;

  /// Human/agent-readable description of the tool.
  final String description;

  /// JSON Schema object describing accepted tool arguments.
  final Map<String, dynamic> inputSchema;

  const McpToolDefinition({
    required this.name,
    required this.description,
    required this.inputSchema,
  });

  Map<String, dynamic> toJson() => {
    'name': name,
    'description': description,
    'inputSchema': inputSchema,
  };
}

/// Content item returned inside an [McpToolResult].
sealed class McpToolContent {
  const McpToolContent();

  Map<String, dynamic> toJson();
}

/// Plain-text (or JSON-encoded text) MCP tool content block.
final class McpTextContent extends McpToolContent {
  /// Text payload.
  final String text;

  const McpTextContent(this.text);

  @override
  Map<String, dynamic> toJson() => {'type': 'text', 'text': text};
}

/// Result returned by an MCP tool invocation (`tools/call`).
final class McpToolResult {
  /// Content blocks produced by the tool.
  final List<McpToolContent> content;

  /// Whether the tool execution represents an error condition.
  final bool isError;

  const McpToolResult({required this.content, this.isError = false});

  /// Creates an [McpToolResult] containing JSON-encoded [data] as text content.
  factory McpToolResult.json(
    Map<String, dynamic> data, {
    bool isError = false,
  }) {
    return McpToolResult(
      content: [McpTextContent(jsonEncode(data))],
      isError: isError,
    );
  }

  Map<String, dynamic> toJson() => {
    'content': content.map((c) => c.toJson()).toList(),
    if (isError) 'isError': true,
  };
}

/// Metadata describing an MCP resource URI.
final class McpResourceDefinition {
  /// Canonical resource URI (e.g. `dartalyzer://index/stats`).
  final String uri;

  /// Human-readable resource name.
  final String name;

  /// Description of the resource contents.
  final String description;

  /// MIME type of the resource payload.
  final String mimeType;

  const McpResourceDefinition({
    required this.uri,
    required this.name,
    required this.description,
    this.mimeType = 'application/json',
  });

  Map<String, dynamic> toJson() => {
    'uri': uri,
    'name': name,
    'description': description,
    'mimeType': mimeType,
  };
}

/// Content item returned when reading an MCP resource (`resources/read`).
final class McpResourceContent {
  /// Resource URI.
  final String uri;

  /// MIME type of [text].
  final String mimeType;

  /// Textual resource body.
  final String text;

  const McpResourceContent({
    required this.uri,
    this.mimeType = 'application/json',
    required this.text,
  });

  /// Creates an [McpResourceContent] encoding [data] as `application/json`.
  factory McpResourceContent.json({
    required String uri,
    required Map<String, dynamic> data,
  }) {
    return McpResourceContent(
      uri: uri,
      mimeType: 'application/json',
      text: jsonEncode(data),
    );
  }

  Map<String, dynamic> toJson() => {
    'uri': uri,
    'mimeType': mimeType,
    'text': text,
  };
}
