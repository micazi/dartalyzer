import '../../engines/analysis_engine/models/dart_symbol_model.dart';
import '../../engines/analysis_engine/models/symbol_id_model.dart';
import '../../engines/index_engine/contracts/dartalyzer_index_contract.dart';
import '../../engines/project_engine/models/dart_project_snapshot_model.dart';
import '../../engines/shared/models/coordinator_status_model.dart';
import '../session/mcp_freshness_metadata.dart';

/// Shared JSON serializers for project context and dependency payloads
/// across MCP tools (`6.3`) and resource providers (`6.4`).
abstract final class McpProjectSerializer {
  /// Serializes high-level project topology and live index status.
  static Map<String, dynamic> serializeProjectContext({
    required DartalyzerProjectSnapshot snapshot,
    required DartalyzerStatus status,
  }) {
    final manifest = snapshot.manifest;
    final workspace = snapshot.workspace;

    final indexEnvelope = status.hasIndex
        ? McpIndexFreshness.fromIndexStatus(status.indexStatus).toJson()
        : <String, dynamic>{
            'exists': false,
            'freshness': 'stale',
            'is_stale': true,
            'warning':
                'No index built yet. Call dartalyzer_reconcile to build the index.',
          };

    return {
      'project_name': snapshot.name,
      'project_root': snapshot.rootPath,
      'project_type': snapshot.projectType.name,
      if (manifest.version != null) 'version': manifest.version,
      if (manifest.description != null) 'description': manifest.description,
      if (manifest.dartSdkConstraint != null)
        'dart_sdk_constraint': manifest.dartSdkConstraint!.raw,
      if (manifest.flutterSdkConstraint != null)
        'flutter_sdk_constraint': manifest.flutterSdkConstraint!.raw,
      'is_workspace_root': manifest.isWorkspaceRoot,
      'is_workspace_member': manifest.isWorkspaceMember,
      if (workspace != null)
        'workspace': {
          'root_path': workspace.rootPath,
          'members': workspace.members
              .map(
                (m) => {
                  'name': m.name,
                  'declared_path': m.declaredPath,
                  'resolved_path': m.resolvedPath,
                  'exists': m.exists,
                },
              )
              .toList(),
        },
      'source_roots': snapshot.sourceRoots
          .map(
            (r) => {
              'kind': r.kind.name,
              'relative_path': r.relativePath,
              'exists': r.exists,
            },
          )
          .toList(),
      'source_file_count': snapshot.sourceFileCount,
      'generated_file_count': snapshot.generatedFileCount,
      'dependency_counts': {
        'main': snapshot.mainDependencies.length,
        'dev': snapshot.devDependencies.length,
        'override': snapshot.dependencyOverrides.length,
        if (snapshot.resolvedDependencies != null)
          'resolved': snapshot.resolvedDependencies!.length,
      },
      'is_initialized': status.isInitialized,
      'has_documentation': status.hasDocumentation,
      'index_status': status.indexStatus.toJson(),
      'index': indexEnvelope,
    };
  }

  /// Serializes declared and resolved dependencies for a project snapshot.
  static Map<String, dynamic> serializeDependencies(
    DartalyzerProjectSnapshot snapshot,
  ) {
    return {
      'project_name': snapshot.name,
      'declared_dependencies': snapshot.dependencies
          .map(
            (d) => {
              'name': d.name,
              'scope': d.scope.name,
              'source': d.source.name,
              if (d.versionConstraint != null)
                'version_constraint': d.versionConstraint,
              if (d.declaredPath != null) 'declared_path': d.declaredPath,
              if (d.gitUrl != null) 'git_url': d.gitUrl,
              if (d.gitRef != null) 'git_ref': d.gitRef,
              if (d.sdkName != null) 'sdk_name': d.sdkName,
            },
          )
          .toList(),
      'resolved_dependencies': snapshot.resolvedDependencies
          ?.map(
            (r) => {
              'name': r.name,
              'version': r.version,
              'source': r.source,
              'is_direct': r.isDirect,
              'description': r.description,
            },
          )
          .toList(),
    };
  }
}

/// Deterministic symbol resolution helpers for MCP query tools.
abstract final class McpSymbolResolver {
  /// Resolves [input] (canonical `SymbolId` or declaration name) to matching
  /// [DartalyzerSymbol] records, sorted deterministically by `canonicalValue`.
  static Future<List<DartalyzerSymbol>> resolveSymbols(
    DartalyzerIndex index,
    String input,
  ) async {
    final trimmed = input.trim();
    if (trimmed.startsWith('package:') || trimmed.startsWith('dart:')) {
      final SymbolId id;
      try {
        id = SymbolId.parse(trimmed);
      } on FormatException {
        final rawSym = await index.getSymbol(SymbolId.raw(trimmed));
        return rawSym != null ? [rawSym] : const [];
      }
      final sym = await index.getSymbol(id);
      return sym != null ? [sym] : const [];
    }

    if (trimmed.contains('.')) {
      final byQualified = await index.findByQualifiedName(trimmed);
      if (byQualified.isNotEmpty) {
        final sorted = [...byQualified]
          ..sort((a, b) => a.id.canonicalValue.compareTo(b.id.canonicalValue));
        return sorted;
      }
    }

    final byName = await index.findByName(trimmed);
    if (byName.isNotEmpty) {
      final sorted = [...byName]
        ..sort((a, b) => a.id.canonicalValue.compareTo(b.id.canonicalValue));
      return sorted;
    }

    final hits = await index.searchLexical(trimmed, limit: 10);
    return hits.map((h) => h.symbol).toList();
  }

  /// Resolves [input] to matching [SymbolId]s for graph/relationship queries.
  static Future<List<SymbolId>> resolveSymbolIds(
    DartalyzerIndex index,
    String input,
  ) async {
    final resolved = await resolveSymbols(index, input);
    if (resolved.isNotEmpty) {
      return resolved.map((s) => s.id).toList();
    }
    final trimmed = input.trim();
    if (trimmed.startsWith('package:') || trimmed.startsWith('dart:')) {
      return [SymbolId.raw(trimmed)];
    }
    return const [];
  }
}
