import '../../engines/analysis_engine/enums/diagnostic_severity_enum.dart';
import '../protocol/mcp_handler_contracts.dart';
import '../protocol/mcp_models.dart';
import '../session/mcp_project_session.dart';
import '../validation/mcp_input_validator.dart';

/// MCP tool (`dartalyzer_get_diagnostics`) querying compiler errors, warnings,
/// info, and lint diagnostics from the persistent index.
final class GetDiagnosticsTool implements McpToolHandler {
  static const int _maxFilePathLength = 1000;
  static const int _maxLimit = 500;
  static const int _maxOffset = 10000;
  static const Set<String> _allowedKeys = {
    'severity',
    'file_path',
    'limit',
    'offset',
  };
  static final Map<String, DiagnosticSeverity> _severityMap = {
    for (final s in DiagnosticSeverity.values) s.label: s,
  };

  final McpProjectSession _session;

  const GetDiagnosticsTool(this._session);

  @override
  McpToolDefinition get definition => const McpToolDefinition(
    name: 'dartalyzer_get_diagnostics',
    description:
        'Returns indexed Dart compiler diagnostics filtered by optional '
        'severity and file_path.',
    inputSchema: {
      'type': 'object',
      'additionalProperties': false,
      'properties': {
        'severity': {
          'type': 'string',
          'enum': ['error', 'warning', 'info', 'lint'],
          'description': 'Filter diagnostics by severity level.',
        },
        'file_path': {
          'type': 'string',
          'description':
              'Filter diagnostics by project-relative or absolute path.',
        },
        'limit': {
          'type': 'integer',
          'minimum': 1,
          'maximum': _maxLimit,
          'default': 100,
          'description': 'Maximum diagnostics to return (1-500).',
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

    final severity = McpInputValidator.optionalEnum(
      arguments,
      'severity',
      _severityMap,
    );
    final filePath = McpInputValidator.optionalString(
      arguments,
      'file_path',
      maxLength: _maxFilePathLength,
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
      final diagnostics = await index.getDiagnostics(
        severity: severity,
        filePath: filePath,
        limit: limit,
        offset: offset,
      );
      return McpToolResult.json({
        'count': diagnostics.length,
        'diagnostics': diagnostics.map((d) => d.toJson()).toList(),
        'index': freshness.toJson(),
      });
    });
  }
}
