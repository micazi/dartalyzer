import '../../engines/shared/enums/freshness_enum.dart';
import '../protocol/mcp_handler_contracts.dart';
import '../protocol/mcp_models.dart';
import '../session/mcp_freshness_metadata.dart';
import '../session/mcp_project_session.dart';
import '../validation/mcp_input_validator.dart';

/// MCP tool (`dartalyzer_reconcile`) that builds or authoritatively reconciles
/// the persistent SQLite index against current disk files.
final class ReconcileTool implements McpToolHandler {
  static const int _maxPathHints = 500;
  static const Set<String> _allowedKeys = {
    'path_hints',
    'force',
    'include_generated',
  };

  final McpProjectSession _session;

  const ReconcileTool(this._session);

  @override
  McpToolDefinition get definition => const McpToolDefinition(
    name: 'dartalyzer_reconcile',
    description:
        'Builds the Dartalyzer SQLite index if missing, or authoritatively '
        'reconciles on-disk changes into the index.',
    inputSchema: {
      'type': 'object',
      'additionalProperties': false,
      'properties': {
        'path_hints': {
          'type': 'array',
          'items': {'type': 'string'},
          'description':
              'Optional list of relative or absolute file paths to prioritize.',
        },
        'force': {
          'type': 'boolean',
          'default': false,
          'description': 'Forces a full index rebuild from scratch.',
        },
        'include_generated': {
          'type': 'boolean',
          'description':
              'Overrides whether generated Dart files (*.g.dart, etc.) are indexed.',
        },
      },
    },
  );

  @override
  Future<McpToolResult> execute(Map<String, dynamic> arguments) async {
    McpInputValidator.rejectUnknownKeys(arguments, _allowedKeys);

    final pathHints = McpInputValidator.optionalStringList(
      arguments,
      'path_hints',
      maxItems: _maxPathHints,
    );
    final force =
        McpInputValidator.optionalBool(
          arguments,
          'force',
          defaultValue: false,
        ) ??
        false;
    final includeGenerated = McpInputValidator.optionalBool(
      arguments,
      'include_generated',
    );

    final result = await _session.reconcile(
      pathHints: pathHints,
      force: force,
      includeGenerated: includeGenerated,
    );

    final freshnessMeta = result.wasObsolete
        ? McpIndexFreshness(
            freshness: Freshness.stale,
            completeness: result.metadata.completeness,
            generationId: result.metadata.generationId,
            lastCommittedAt: result.metadata.timestamp,
            warning:
                'Files on disk changed during reconciliation; commit was '
                'aborted to preserve consistency. Run dartalyzer_reconcile again.',
          )
        : McpIndexFreshness.fromMetadata(result.metadata);

    return McpToolResult.json({
      'operation_kind': result.operationKind.name,
      'is_success': result.isSuccess,
      'was_obsolete': result.wasObsolete,
      'updated_files': result.updatedFiles,
      'deleted_files': result.deletedFiles,
      'elapsed_ms': result.elapsed.inMilliseconds,
      'index': freshnessMeta.toJson(),
    });
  }
}
