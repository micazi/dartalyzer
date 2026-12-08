import 'dart:convert';

import 'package:logging/logging.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../analysis_engine/enums/diagnostic_severity_enum.dart';
import '../../analysis_engine/enums/relationship_kind_enum.dart';
import '../../analysis_engine/enums/symbol_kind_enum.dart';
import '../../analysis_engine/models/dart_diagnostic_model.dart';
import '../../analysis_engine/models/dart_relationship_model.dart';
import '../../analysis_engine/models/dart_symbol_model.dart';
import '../../analysis_engine/models/dartalyzer_analysis_snapshot_model.dart';
import '../../analysis_engine/models/source_span_model.dart';
import '../../analysis_engine/models/symbol_id_model.dart';
import '../../project_engine/enums/dependency_scope_enum.dart';
import '../../project_engine/enums/dependency_source_enum.dart';
import '../../project_engine/models/dart_dependency_model.dart';
import '../../project_engine/models/project_source_file_model.dart';
import '../../project_engine/models/resolved_dependency_model.dart';
import '../../shared/enums/completeness_enum.dart';
import '../../shared/enums/freshness_enum.dart';
import '../../shared/enums/processing_status_enum.dart';
import '../../shared/helpers/path_helper.dart';
import '../../shared/models/dartalyzer_exception_model.dart';
import '../../shared/models/snapshot_metadata_model.dart';
import '../contracts/dartalyzer_index_contract.dart';
import '../writer/incremental_index_updater.dart';

final _log = Logger('dartalyzer.index.query');

/// Authoritative SQLite implementation of the [DartalyzerIndex] contract.
final class SqliteIndex implements DartalyzerIndex {
  final Database _db;
  @override
  final String? projectRoot;
  bool _isClosed = false;

  SqliteIndex(this._db, {this.projectRoot});

  Database get database => _db;

  void _checkOpen() {
    if (_isClosed) {
      throw StateError('Cannot query a closed DartalyzerIndex.');
    }
  }

  String _normalizeFilePath(String filePath) {
    if (projectRoot != null) {
      try {
        return PathHelper.toProjectRelative(
          filePath,
          projectRoot: projectRoot!,
        );
      } catch (_) {
        return filePath.replaceAll(r'\', '/');
      }
    }
    return filePath.replaceAll(r'\', '/');
  }

  @override
  SnapshotMetadata get metadata {
    _checkOpen();
    final rows = _db.select('SELECT key, value FROM index_meta');
    final map = {
      for (final r in rows) r['key'] as String: r['value'] as String,
    };

    final unanalyzedJson = map['unanalyzed_files'];
    final unanalyzed = unanalyzedJson != null
        ? (jsonDecode(unanalyzedJson) as List<dynamic>).cast<String>()
        : const <String>[];

    final errorsJson = map['operational_errors'];
    final operationalErrors = errorsJson != null
        ? (jsonDecode(errorsJson) as List<dynamic>).cast<String>()
        : const <String>[];

    final hasCommittedData = map.containsKey('generation_id');

    return SnapshotMetadata(
      generationId: map['generation_id'] ?? 'unknown',
      inputFingerprint: map['input_fingerprint'] ?? '',
      engineVersion: map['engine_version'] ?? '0.2.0',
      status: ProcessingStatus.values.firstWhere(
        (s) => s.name == map['status'],
        orElse: () => hasCommittedData
            ? ProcessingStatus.ready
            : ProcessingStatus.missing,
      ),
      freshness: Freshness.values.firstWhere(
        (f) => f.name == map['freshness'],
        orElse: () => hasCommittedData ? Freshness.current : Freshness.stale,
      ),
      completeness: Completeness.values.firstWhere(
        (c) => c.name == map['completeness'],
        orElse: () =>
            hasCommittedData ? Completeness.complete : Completeness.empty,
      ),
      timestamp: DateTime.tryParse(map['indexed_at'] ?? '') ?? DateTime.now(),
      unanalyzedFiles: unanalyzed,
      operationalErrors: operationalErrors,
    );
  }

  @override
  Future<IndexStatistics> getStatistics() async {
    _checkOpen();
    try {
      final fRow = _db.select('SELECT COUNT(*) as c FROM files');
      final sRow = _db.select('SELECT COUNT(*) as c FROM symbols');
      final rRow = _db.select('SELECT COUNT(*) as c FROM relationships');
      final dRow = _db.select('SELECT COUNT(*) as c FROM diagnostics');

      return IndexStatistics(
        fileCount: fRow.first['c'] as int,
        symbolCount: sRow.first['c'] as int,
        relationshipCount: rRow.first['c'] as int,
        diagnosticCount: dRow.first['c'] as int,
      );
    } catch (e) {
      throw IndexQueryException(
        path: projectRoot ?? '',
        message: 'Failed to retrieve index statistics: $e',
        cause: e,
      );
    }
  }

  // ─── Symbol Queries ────────────────────────────────────────────────

  @override
  Future<DartalyzerSymbol?> getSymbol(SymbolId id) async {
    _checkOpen();
    final rows = _db.select('SELECT * FROM symbols WHERE id = ?', [
      id.canonicalValue,
    ]);
    if (rows.isEmpty) return null;
    return _rowToSymbol(rows.first);
  }

  @override
  Future<List<DartalyzerSymbol>> findSymbols(SymbolQuery query) async {
    _checkOpen();
    final whereClauses = <String>[];
    final parameters = <Object?>[];

    if (query.name != null) {
      whereClauses.add('name = ?');
      parameters.add(query.name);
    }
    if (query.kind != null) {
      whereClauses.add('kind = ?');
      parameters.add(query.kind!.label);
    }
    if (query.filePath != null) {
      whereClauses.add('file_path = ?');
      parameters.add(_normalizeFilePath(query.filePath!));
    }
    if (query.isPublic != null) {
      whereClauses.add('is_public = ?');
      parameters.add(query.isPublic! ? 1 : 0);
    }

    final whereSql = whereClauses.isNotEmpty
        ? 'WHERE ${whereClauses.join(' AND ')}'
        : '';
    final sql =
        '''
      SELECT * FROM symbols
      $whereSql
      ORDER BY id ASC
      LIMIT ? OFFSET ?
    ''';

    parameters.add(query.limit);
    parameters.add(query.offset);

    final rows = _db.select(sql, parameters);
    return rows.map(_rowToSymbol).toList(growable: false);
  }

  /// Convenience lookup by exact symbol name.
  @override
  Future<List<DartalyzerSymbol>> findByName(String name) {
    return findSymbols(SymbolQuery(name: name));
  }

  /// Lookup by exact qualified name (e.g. `ClassName.memberName`).
  @override
  Future<List<DartalyzerSymbol>> findByQualifiedName(
    String qualifiedName,
  ) async {
    _checkOpen();
    final trimmed = qualifiedName.trim();
    if (trimmed.isEmpty) return const [];
    final rows = _db.select(
      '''
      SELECT * FROM symbols
      WHERE instr(id, '#') > 0
        AND substr(id, instr(id, '#') + 1) = ?
      ORDER BY id ASC
      ''',
      [trimmed],
    );
    return rows.map(_rowToSymbol).toList(growable: false);
  }

  /// Convenience lookup by symbol kind.
  @override
  Future<List<DartalyzerSymbol>> findByKind(SymbolKind kind) {
    return findSymbols(SymbolQuery(kind: kind));
  }

  /// Convenience lookup for symbols in a file (accepts relative or absolute paths).
  @override
  Future<List<DartalyzerSymbol>> findInFile(String filePath) {
    return findSymbols(SymbolQuery(filePath: _normalizeFilePath(filePath)));
  }

  // ─── Lexical Search (FTS5) ──────────────────────────────────────────

  @override
  Future<List<SymbolSearchResult>> searchLexical(
    String query, {
    int limit = 20,
    int offset = 0,
  }) async {
    _checkOpen();
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];

    // Clean and tokenize query for FTS5 (supporting exact, stemmed, and prefix matches)
    final sanitized = trimmed.replaceAll(RegExp(r'[^\w\s]'), ' ');
    final rawTokens = sanitized
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty)
        .toList();

    if (rawTokens.isEmpty) return const [];

    final tokenClauses = rawTokens
        .map((t) {
          final upper = t.toUpperCase();
          if (upper == 'AND' || upper == 'OR' || upper == 'NOT') {
            return '"$t"';
          }
          return '($t OR $t*)';
        })
        .join(' OR ');

    try {
      final sql = '''
        SELECT s.*, bm25(symbols_fts) as rank,
               snippet(symbols_fts, 1, '<b>', '</b>', '...', 10) as match_snippet
        FROM symbols_fts fts
        JOIN symbols s ON fts.id = s.id
        WHERE symbols_fts MATCH ?
        ORDER BY rank ASC
        LIMIT ? OFFSET ?
      ''';

      final rows = _db.select(sql, [tokenClauses, limit, offset]);

      return rows
          .map((r) {
            final symbol = _rowToSymbol(r);
            final rank = (r['rank'] as num?)?.toDouble() ?? 0.0;
            final snippet = r['match_snippet'] as String?;
            return SymbolSearchResult(
              symbol: symbol,
              matchSnippet: snippet,
              rank: rank,
            );
          })
          .toList(growable: false);
    } catch (e) {
      _log.warning('Lexical search error for "$query": $e');
      throw IndexQueryException(
        path: projectRoot ?? '',
        message: 'Lexical search failed for query "$query": $e',
        cause: e,
      );
    }
  }

  // ─── Relationships ──────────────────────────────────────────────────

  @override
  Future<List<DartalyzerRelationship>> getRelationshipsFrom(
    SymbolId id, {
    RelationshipKind? kind,
    int limit = 100,
    int offset = 0,
  }) async {
    _checkOpen();
    final sql = kind != null
        ? 'SELECT * FROM relationships WHERE from_id = ? AND kind = ? ORDER BY id ASC LIMIT ? OFFSET ?'
        : 'SELECT * FROM relationships WHERE from_id = ? ORDER BY id ASC LIMIT ? OFFSET ?';
    final params = kind != null
        ? [id.canonicalValue, kind.label, limit, offset]
        : [id.canonicalValue, limit, offset];

    final rows = _db.select(sql, params);
    return rows.map(_rowToRelationship).toList(growable: false);
  }

  @override
  Future<List<DartalyzerRelationship>> getRelationshipsTo(
    SymbolId id, {
    RelationshipKind? kind,
    int limit = 100,
    int offset = 0,
  }) async {
    _checkOpen();
    final sql = kind != null
        ? 'SELECT * FROM relationships WHERE to_id = ? AND kind = ? ORDER BY id ASC LIMIT ? OFFSET ?'
        : 'SELECT * FROM relationships WHERE to_id = ? ORDER BY id ASC LIMIT ? OFFSET ?';
    final params = kind != null
        ? [id.canonicalValue, kind.label, limit, offset]
        : [id.canonicalValue, limit, offset];

    final rows = _db.select(sql, params);
    return rows.map(_rowToRelationship).toList(growable: false);
  }

  // ─── Hierarchy Queries ──────────────────────────────────────────────

  List<DartalyzerSymbol> _queryRelatedSymbols({
    required SymbolId id,
    required RelationshipKind kind,
    required bool incoming,
    required int limit,
    required int offset,
    bool deduplicate = false,
  }) {
    _checkOpen();
    final joinCol = incoming ? 'r.from_id' : 'r.to_id';
    final filterCol = incoming ? 'r.to_id' : 'r.from_id';
    if (deduplicate) {
      final rows = _db.select(
        '''
        SELECT s.*
        FROM relationships r
        JOIN symbols s ON s.id = $joinCol
        WHERE $filterCol = ? AND r.kind = ?
        GROUP BY s.id
        ORDER BY MIN(r.id) ASC
        LIMIT ? OFFSET ?
        ''',
        [id.canonicalValue, kind.label, limit, offset],
      );
      return rows.map(_rowToSymbol).toList(growable: false);
    }

    final rows = _db.select(
      '''
      SELECT s.*
      FROM relationships r
      JOIN symbols s ON s.id = $joinCol
      WHERE $filterCol = ? AND r.kind = ?
      ORDER BY r.id ASC
      LIMIT ? OFFSET ?
      ''',
      [id.canonicalValue, kind.label, limit, offset],
    );

    return rows.map(_rowToSymbol).toList(growable: false);
  }

  /// Finds the direct superclass of [classId], if any.
  @override
  Future<DartalyzerSymbol?> getSuperclass(SymbolId classId) async {
    final results = _queryRelatedSymbols(
      id: classId,
      kind: RelationshipKind.extends_,
      incoming: false,
      limit: 1,
      offset: 0,
    );
    return results.isEmpty ? null : results.first;
  }

  /// Finds direct subclasses extending [classId].
  @override
  Future<List<DartalyzerSymbol>> getSubclasses(
    SymbolId classId, {
    int limit = 100,
    int offset = 0,
  }) async {
    return _queryRelatedSymbols(
      id: classId,
      kind: RelationshipKind.extends_,
      incoming: true,
      limit: limit,
      offset: offset,
    );
  }

  /// Finds all classes implementing the interface [interfaceId].
  @override
  Future<List<DartalyzerSymbol>> getImplementations(
    SymbolId interfaceId, {
    int limit = 100,
    int offset = 0,
  }) async {
    return _queryRelatedSymbols(
      id: interfaceId,
      kind: RelationshipKind.implements_,
      incoming: true,
      limit: limit,
      offset: offset,
    );
  }

  /// Finds all declarations that override [memberId] (or overrides declared in a class [memberId]).
  @override
  Future<List<DartalyzerSymbol>> getOverrides(
    SymbolId memberId, {
    int limit = 100,
    int offset = 0,
  }) async {
    _checkOpen();
    final rows = _db.select(
      '''
      SELECT s.*
      FROM relationships r
      JOIN symbols s ON s.id = r.from_id
      WHERE (r.to_id = ? OR s.parent_id = ?) AND r.kind = ?
      ORDER BY r.id ASC
      LIMIT ? OFFSET ?
      ''',
      [
        memberId.canonicalValue,
        memberId.canonicalValue,
        RelationshipKind.overrides_.label,
        limit,
        offset,
      ],
    );
    return rows.map(_rowToSymbol).toList(growable: false);
  }

  // ─── Call Graph & Reference Queries ──────────────────────────────────

  static final Set<RelationshipKind> _defaultReferenceKinds = Set.unmodifiable(
    RelationshipKind.values.where((k) => k != RelationshipKind.contains_),
  );

  SymbolKind? _lookupSymbolKind(SymbolId id) {
    final rows = _db.select('SELECT kind FROM symbols WHERE id = ? LIMIT 1', [
      id.canonicalValue,
    ]);
    if (rows.isEmpty) return null;
    return SymbolKind.fromLabel(rows.first['kind'] as String);
  }

  ({Set<RelationshipKind> kinds, bool includeConstructorChildren})
  _callerQuerySpec(SymbolId targetId) {
    final kind = _lookupSymbolKind(targetId);
    switch (kind) {
      case SymbolKind.getter_:
      case SymbolKind.setter_:
      case SymbolKind.field_:
      case SymbolKind.topLevelVariable_:
      case SymbolKind.enumConstant_:
        return (
          kinds: const {RelationshipKind.calls_, RelationshipKind.references_},
          includeConstructorChildren: false,
        );
      case SymbolKind.constructor_:
        return (
          kinds: const {
            RelationshipKind.calls_,
            RelationshipKind.instantiates_,
          },
          includeConstructorChildren: false,
        );
      case SymbolKind.class_:
      case SymbolKind.enum_:
      case SymbolKind.extensionType_:
        return (
          kinds: const {
            RelationshipKind.calls_,
            RelationshipKind.instantiates_,
          },
          includeConstructorChildren: true,
        );
      case SymbolKind.function_:
      case SymbolKind.method_:
        return (
          kinds: const {RelationshipKind.calls_},
          includeConstructorChildren: false,
        );
      case null:
      case SymbolKind.mixin_:
      case SymbolKind.extension_:
      case SymbolKind.typedef_:
        return (
          kinds: const {
            RelationshipKind.calls_,
            RelationshipKind.instantiates_,
          },
          includeConstructorChildren: false,
        );
    }
  }

  ({String whereSql, List<Object?> params}) _buildTargetWhereClause({
    required SymbolId targetId,
    required Set<RelationshipKind> kinds,
    required bool includeConstructorChildren,
  }) {
    final sortedLabels = kinds.map((k) => k.label).toList()..sort();
    final kindPlaceholders = List.filled(sortedLabels.length, '?').join(', ');
    final params = <Object?>[targetId.canonicalValue, ...sortedLabels];

    if (!includeConstructorChildren) {
      return (
        whereSql: 'r.to_id = ? AND r.kind IN ($kindPlaceholders)',
        params: params,
      );
    }

    final childKinds = kinds.intersection(const {
      RelationshipKind.calls_,
      RelationshipKind.instantiates_,
      RelationshipKind.references_,
      RelationshipKind.annotatedWith_,
    });
    if (childKinds.isEmpty) {
      return (
        whereSql: 'r.to_id = ? AND r.kind IN ($kindPlaceholders)',
        params: params,
      );
    }

    final sortedChildLabels = childKinds.map((k) => k.label).toList()..sort();
    final childPlaceholders = List.filled(
      sortedChildLabels.length,
      '?',
    ).join(', ');
    params.add(targetId.canonicalValue);
    params.addAll(sortedChildLabels);

    return (
      whereSql:
          '((r.to_id = ? AND r.kind IN ($kindPlaceholders)) '
          "OR (r.to_id IN (SELECT id FROM symbols WHERE parent_id = ? AND kind = 'constructor') "
          'AND r.kind IN ($childPlaceholders)))',
      params: params,
    );
  }

  /// Finds caller symbols that invoke or access [targetId].
  @override
  Future<List<DartalyzerSymbol>> getCallers(
    SymbolId targetId, {
    int limit = 100,
    int offset = 0,
  }) async {
    _checkOpen();
    final spec = _callerQuerySpec(targetId);
    final clause = _buildTargetWhereClause(
      targetId: targetId,
      kinds: spec.kinds,
      includeConstructorChildren: spec.includeConstructorChildren,
    );
    final rows = _db.select(
      '''
      SELECT s.*
      FROM relationships r
      JOIN symbols s ON s.id = r.from_id
      WHERE ${clause.whereSql}
      GROUP BY s.id
      ORDER BY MIN(r.id) ASC
      LIMIT ? OFFSET ?
      ''',
      [...clause.params, limit, offset],
    );
    return rows.map(_rowToSymbol).toList(growable: false);
  }

  /// Finds discrete call or access sites targeting [targetId] with exact line coordinates.
  @override
  Future<List<DartalyzerRelationship>> getCallSites(
    SymbolId targetId, {
    int limit = 100,
    int offset = 0,
  }) async {
    _checkOpen();
    final spec = _callerQuerySpec(targetId);
    final clause = _buildTargetWhereClause(
      targetId: targetId,
      kinds: spec.kinds,
      includeConstructorChildren: spec.includeConstructorChildren,
    );
    final rows = _db.select(
      '''
      SELECT r.*
      FROM relationships r
      WHERE ${clause.whereSql}
      ORDER BY r.id ASC
      LIMIT ? OFFSET ?
      ''',
      [...clause.params, limit, offset],
    );
    return rows.map(_rowToRelationship).toList(growable: false);
  }

  /// Finds callee symbols invoked by [callerId].
  @override
  Future<List<DartalyzerSymbol>> getCallees(
    SymbolId callerId, {
    int limit = 100,
    int offset = 0,
  }) async {
    return _queryRelatedSymbols(
      id: callerId,
      kind: RelationshipKind.calls_,
      incoming: false,
      limit: limit,
      offset: offset,
      deduplicate: true,
    );
  }

  /// Finds declaration symbols that reference [targetId].
  @override
  Future<List<DartalyzerSymbol>> getReferencers(
    SymbolId targetId, {
    Set<RelationshipKind>? kinds,
    int limit = 100,
    int offset = 0,
  }) async {
    _checkOpen();
    final effectiveKinds = (kinds == null || kinds.isEmpty)
        ? _defaultReferenceKinds
        : kinds;
    final targetKind = _lookupSymbolKind(targetId);
    final includeConstructorChildren =
        targetKind == SymbolKind.class_ ||
        targetKind == SymbolKind.enum_ ||
        targetKind == SymbolKind.extensionType_;

    final clause = _buildTargetWhereClause(
      targetId: targetId,
      kinds: effectiveKinds,
      includeConstructorChildren: includeConstructorChildren,
    );
    final rows = _db.select(
      '''
      SELECT s.*
      FROM relationships r
      JOIN symbols s ON s.id = r.from_id
      WHERE ${clause.whereSql}
      GROUP BY s.id
      ORDER BY MIN(r.id) ASC
      LIMIT ? OFFSET ?
      ''',
      [...clause.params, limit, offset],
    );
    return rows.map(_rowToSymbol).toList(growable: false);
  }

  /// Finds discrete reference sites targeting [targetId].
  @override
  Future<List<DartalyzerRelationship>> getReferences(
    SymbolId targetId, {
    Set<RelationshipKind>? kinds,
    int limit = 100,
    int offset = 0,
  }) async {
    _checkOpen();
    final effectiveKinds = (kinds == null || kinds.isEmpty)
        ? _defaultReferenceKinds
        : kinds;
    final targetKind = _lookupSymbolKind(targetId);
    final includeConstructorChildren =
        targetKind == SymbolKind.class_ ||
        targetKind == SymbolKind.enum_ ||
        targetKind == SymbolKind.extensionType_;

    final clause = _buildTargetWhereClause(
      targetId: targetId,
      kinds: effectiveKinds,
      includeConstructorChildren: includeConstructorChildren,
    );
    final rows = _db.select(
      '''
      SELECT r.*
      FROM relationships r
      WHERE ${clause.whereSql}
      ORDER BY r.id ASC
      LIMIT ? OFFSET ?
      ''',
      [...clause.params, limit, offset],
    );
    return rows.map(_rowToRelationship).toList(growable: false);
  }

  /// Finds symbols that instantiate [targetId] via new or const constructors.
  Future<List<DartalyzerSymbol>> getInstantiators(
    SymbolId targetId, {
    int limit = 100,
    int offset = 0,
  }) async {
    return _queryRelatedSymbols(
      id: targetId,
      kind: RelationshipKind.instantiates_,
      incoming: true,
      limit: limit,
      offset: offset,
      deduplicate: true,
    );
  }

  // ─── Dependencies & Diagnostics ────────────────────────────────────

  /// Returns all declared project dependencies.
  @override
  Future<List<DartDependency>> getDeclaredDependencies() async {
    _checkOpen();
    final rows = _db.select(
      'SELECT * FROM declared_dependencies ORDER BY name ASC',
    );
    return rows
        .map((r) {
          return DartDependency(
            name: r['name'] as String,
            scope: DependencyScope.values.firstWhere(
              (s) => s.name == r['scope'],
              orElse: () => DependencyScope.dependency,
            ),
            source: DependencySource.values.firstWhere(
              (s) => s.name == r['source'],
              orElse: () => DependencySource.hosted,
            ),
            versionConstraint: r['version_constraint'] as String?,
            declaredPath: r['declared_path'] as String?,
          );
        })
        .toList(growable: false);
  }

  /// Returns all resolved packages.
  Future<List<ResolvedDependency>> getResolvedPackages() async {
    _checkOpen();
    final rows = _db.select(
      'SELECT * FROM resolved_packages ORDER BY name ASC',
    );
    return rows
        .map((r) {
          final descRaw = (r['description'] ?? r['root_path']) as String?;
          Map<String, dynamic> desc = {};
          if (descRaw != null && descRaw.isNotEmpty) {
            try {
              desc = (jsonDecode(descRaw) as Map<dynamic, dynamic>)
                  .cast<String, dynamic>();
            } catch (_) {}
          }
          final source =
              (r['source'] ?? r['package_uri']) as String? ?? 'hosted';
          final isDirectVal = r['is_direct'];
          final isDirect = isDirectVal != null
              ? (isDirectVal as int) == 1
              : true;

          return ResolvedDependency(
            name: r['name'] as String,
            version: r['version'] as String,
            source: source,
            description: desc,
            isDirect: isDirect,
          );
        })
        .toList(growable: false);
  }

  @override
  Future<List<DartalyzerDiagnostic>> getDiagnostics({
    DiagnosticSeverity? severity,
    String? filePath,
    int limit = 100,
    int offset = 0,
  }) async {
    _checkOpen();
    final where = <String>[];
    final params = <Object?>[];

    if (severity != null) {
      where.add('severity = ?');
      params.add(severity.name);
    }
    if (filePath != null) {
      where.add('file_path = ?');
      params.add(_normalizeFilePath(filePath));
    }

    final whereSql = where.isNotEmpty ? 'WHERE ${where.join(' AND ')}' : '';
    final sql =
        '''
      SELECT * FROM diagnostics 
      $whereSql 
      ORDER BY file_path, start_line ASC 
      LIMIT ? OFFSET ?
    ''';
    params.add(limit);
    params.add(offset);

    final rows = _db.select(sql, params);
    return rows.map(_rowToDiagnostic).toList(growable: false);
  }

  @override
  Future<List<String>> getInboundFilesForSymbols(
    List<SymbolId> symbolIds,
  ) async {
    _checkOpen();
    if (symbolIds.isEmpty) return const [];

    final placeholders = List.filled(symbolIds.length, '?').join(', ');
    final sql =
        '''
      SELECT DISTINCT file_path
      FROM relationships
      WHERE to_id IN ($placeholders)
      ORDER BY file_path ASC;
    ''';

    final rows = _db.select(
      sql,
      symbolIds.map((id) => id.canonicalValue).toList(),
    );
    return rows.map((r) => r['file_path'] as String).toList();
  }

  @override
  Future<List<String>> getInboundFilesForFile(String filePath) async {
    _checkOpen();
    final normPath = _normalizeFilePath(filePath);
    final sql = '''
      SELECT DISTINCT file_path
      FROM relationships
      WHERE to_id IN (SELECT id FROM symbols WHERE file_path = ?)
      ORDER BY file_path ASC;
    ''';

    final rows = _db.select(sql, [normPath]);
    return rows.map((r) => r['file_path'] as String).toList();
  }

  @override
  Future<void> applyIncrementalUpdate({
    required List<ProjectSourceFile> updatedSourceFiles,
    required DartalyzerAnalysisSnapshot updatedAnalysis,
    required SnapshotMetadata newMetadata,
    List<String> deletedFiles = const [],
    List<DartDependency>? updatedDependencies,
  }) async {
    _checkOpen();
    const IncrementalIndexUpdater().update(
      db: _db,
      updatedSourceFiles: updatedSourceFiles,
      updatedAnalysis: updatedAnalysis,
      newMetadata: newMetadata,
      deletedFiles: deletedFiles,
      updatedDependencies: updatedDependencies,
    );
  }

  @override
  Future<void> updateMetadata(SnapshotMetadata metadata) async {
    _checkOpen();
    IncrementalIndexUpdater.writeMetadata(_db, metadata);
  }

  @override
  Future<void> close() async {
    if (!_isClosed) {
      _db.close();
      _isClosed = true;
    }
  }

  // ─── Row Mappers ───────────────────────────────────────────────────

  DartalyzerSymbol _rowToSymbol(Row row) {
    final rawAnnotations = row['annotations'] as String?;
    final rawTypeParams = row['type_parameters'] as String?;
    final rawParams = row['parameters'] as String?;

    return DartalyzerSymbol(
      id: SymbolId.parse(row['id'] as String),
      name: row['name'] as String,
      kind: SymbolKind.fromLabel(row['kind'] as String),
      relativePath: row['file_path'] as String,
      location: SourceSpan(
        filePath: row['file_path'] as String,
        startLine: row['start_line'] as int,
        startColumn: row['start_column'] as int,
        endLine: row['end_line'] as int,
        endColumn: row['end_column'] as int,
        offset: row['offset'] as int,
        length: row['length'] as int,
      ),
      parentId: row['parent_id'] != null
          ? SymbolId.parse(row['parent_id'] as String)
          : null,
      isPublic: (row['is_public'] as int) == 1,
      isStatic: (row['is_static'] as int) == 1,
      isAbstract: (row['is_abstract'] as int) == 1,
      isConst: (row['is_const'] as int) == 1,
      isFinal: (row['is_final'] as int) == 1,
      returnType: row['return_type'] as String?,
      typeSignature: row['type_signature'] as String?,
      docComment: row['doc_comment'] as String?,
      annotations: rawAnnotations != null
          ? (jsonDecode(rawAnnotations) as List<dynamic>).cast<String>()
          : const [],
      typeParameters: rawTypeParams != null
          ? (jsonDecode(rawTypeParams) as List<dynamic>).cast<String>()
          : const [],
      parameters: rawParams != null
          ? (jsonDecode(rawParams) as List<dynamic>).cast<String>()
          : const [],
    );
  }

  DartalyzerRelationship _rowToRelationship(Row row) {
    final startLine = row['start_line'] as int;
    final startColumn = row['start_column'] as int;
    final endLine = (row['end_line'] as int?) ?? startLine;
    final endColumn = (row['end_column'] as int?) ?? startColumn;

    return DartalyzerRelationship(
      fromId: SymbolId.parse(row['from_id'] as String),
      toId: SymbolId.parse(row['to_id'] as String),
      kind: RelationshipKind.fromLabel(row['kind'] as String),
      location: SourceSpan(
        filePath: row['file_path'] as String,
        startLine: startLine,
        startColumn: startColumn,
        endLine: endLine,
        endColumn: endColumn,
        offset: row['offset'] as int,
        length: row['length'] as int,
      ),
      description: row['description'] as String?,
    );
  }

  DartalyzerDiagnostic _rowToDiagnostic(Row row) {
    return DartalyzerDiagnostic(
      code: row['code'] as String,
      message: row['message'] as String,
      severity: DiagnosticSeverity.values.firstWhere(
        (s) => s.name == row['severity'],
        orElse: () => DiagnosticSeverity.info,
      ),
      location: SourceSpan(
        filePath: row['file_path'] as String,
        startLine: row['start_line'] as int,
        startColumn: row['start_column'] as int,
        endLine: row['end_line'] as int,
        endColumn: row['end_column'] as int,
        offset: 0,
        length: 0,
      ),
      correction: row['correction'] as String?,
    );
  }
}
