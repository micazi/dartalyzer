import '../../analysis_engine/enums/diagnostic_severity_enum.dart';
import '../../analysis_engine/enums/relationship_kind_enum.dart';
import '../../analysis_engine/enums/symbol_kind_enum.dart';
import '../../analysis_engine/models/dart_diagnostic_model.dart';
import '../../analysis_engine/models/dart_relationship_model.dart';
import '../../analysis_engine/models/dart_symbol_model.dart';
import '../../analysis_engine/models/dartalyzer_analysis_snapshot_model.dart';
import '../../analysis_engine/models/symbol_id_model.dart';
import '../../project_engine/models/dart_dependency_model.dart';
import '../../project_engine/models/project_source_file_model.dart';
import '../../shared/models/snapshot_metadata_model.dart';

/// Query parameters for filtering symbols in the index.
final class SymbolQuery {
  /// Filter by exact or partial symbol name.
  final String? name;

  /// Filter by symbol kind (class, method, function, enum, etc.).
  final SymbolKind? kind;

  /// Filter by project-relative file path.
  final String? filePath;

  /// Filter by public vs private visibility.
  final bool? isPublic;

  /// Maximum number of records to return.
  final int limit;

  /// Pagination offset.
  final int offset;

  const SymbolQuery({
    this.name,
    this.kind,
    this.filePath,
    this.isPublic,
    this.limit = 100,
    this.offset = 0,
  });
}

/// A lexical search hit produced by SQLite FTS5.
final class SymbolSearchResult {
  /// The matched symbol.
  final DartalyzerSymbol symbol;

  /// Optional snippet or matched context.
  final String? matchSnippet;

  /// Lexical ranking score (e.g. SQLite bm25 score).
  final double rank;

  const SymbolSearchResult({
    required this.symbol,
    this.matchSnippet,
    this.rank = 0.0,
  });

  @override
  String toString() =>
      'SymbolSearchResult(${symbol.id.canonicalValue}, rank: $rank)';
}

/// Aggregate statistics and entity counts from the index.
final class IndexStatistics {
  /// Total number of indexed source files.
  final int fileCount;

  /// Total number of indexed declarations/symbols.
  final int symbolCount;

  /// Total number of indexed relationships.
  final int relationshipCount;

  /// Total number of compiler diagnostics.
  final int diagnosticCount;

  const IndexStatistics({
    required this.fileCount,
    required this.symbolCount,
    required this.relationshipCount,
    required this.diagnosticCount,
  });

  Map<String, dynamic> toJson() => {
    'file_count': fileCount,
    'symbol_count': symbolCount,
    'relationship_count': relationshipCount,
    'diagnostic_count': diagnosticCount,
  };

  @override
  String toString() =>
      'IndexStatistics(files: $fileCount, symbols: $symbolCount, '
      'relationships: $relationshipCount, diagnostics: $diagnosticCount)';
}

/// Authoritative contract for Engine 3 (Index Engine).
///
/// Exposes high-performance structural queries, relationship traversal,
/// compiler diagnostics, and lexical search over SQLite.
abstract interface class DartalyzerIndex {
  /// Absolute project root path associated with this index, if known.
  String? get projectRoot;

  /// Metadata of the index and the analysis generation it reflects.
  SnapshotMetadata get metadata;

  /// Inspects and returns aggregate entity counts from the index.
  Future<IndexStatistics> getStatistics();

  /// Look up a symbol by its canonical ID.
  Future<DartalyzerSymbol?> getSymbol(SymbolId id);

  /// Find symbols matching query filters.
  Future<List<DartalyzerSymbol>> findSymbols(SymbolQuery query);

  /// Finds symbols with matching name.
  Future<List<DartalyzerSymbol>> findByName(String name);

  /// Finds symbols matching a qualified name (e.g. `ClassName.memberName`).
  Future<List<DartalyzerSymbol>> findByQualifiedName(String qualifiedName);

  /// Finds symbols of a specific kind.
  Future<List<DartalyzerSymbol>> findByKind(SymbolKind kind);

  /// Finds symbols defined in [filePath] (accepts relative or absolute paths).
  Future<List<DartalyzerSymbol>> findInFile(String filePath);

  /// Finds the direct superclass of [classId], if any.
  Future<DartalyzerSymbol?> getSuperclass(SymbolId classId);

  /// Finds direct subclasses extending [classId].
  Future<List<DartalyzerSymbol>> getSubclasses(
    SymbolId classId, {
    int limit = 100,
    int offset = 0,
  });

  /// Finds classes implementing the interface [interfaceId].
  Future<List<DartalyzerSymbol>> getImplementations(
    SymbolId interfaceId, {
    int limit = 100,
    int offset = 0,
  });

  /// Finds declarations that override [memberId].
  Future<List<DartalyzerSymbol>> getOverrides(
    SymbolId memberId, {
    int limit = 100,
    int offset = 0,
  });

  /// Finds caller symbols that invoke [targetId].
  Future<List<DartalyzerSymbol>> getCallers(
    SymbolId targetId, {
    int limit = 100,
    int offset = 0,
  });

  /// Finds discrete call sites targeting [targetId].
  Future<List<DartalyzerRelationship>> getCallSites(
    SymbolId targetId, {
    int limit = 100,
    int offset = 0,
  });

  /// Finds callee symbols invoked by [callerId].
  Future<List<DartalyzerSymbol>> getCallees(
    SymbolId callerId, {
    int limit = 100,
    int offset = 0,
  });

  /// Finds declaration symbols that reference [targetId].
  Future<List<DartalyzerSymbol>> getReferencers(
    SymbolId targetId, {
    Set<RelationshipKind>? kinds,
    int limit = 100,
    int offset = 0,
  });

  /// Finds discrete reference sites targeting [targetId].
  Future<List<DartalyzerRelationship>> getReferences(
    SymbolId targetId, {
    Set<RelationshipKind>? kinds,
    int limit = 100,
    int offset = 0,
  });

  /// Returns declared dependencies recorded in the index.
  Future<List<DartDependency>> getDeclaredDependencies();

  /// Traverses outgoing relationships from [id].
  Future<List<DartalyzerRelationship>> getRelationshipsFrom(
    SymbolId id, {
    RelationshipKind? kind,
    int limit = 100,
    int offset = 0,
  });

  /// Traverses incoming relationships to [id] (e.g. callers, implementers).
  Future<List<DartalyzerRelationship>> getRelationshipsTo(
    SymbolId id, {
    RelationshipKind? kind,
    int limit = 100,
    int offset = 0,
  });

  /// Lexical search over symbol names and signatures using SQLite FTS5.
  Future<List<SymbolSearchResult>> searchLexical(
    String query, {
    int limit = 20,
    int offset = 0,
  });

  /// Returns diagnostics matching optional severity and file filters.
  Future<List<DartalyzerDiagnostic>> getDiagnostics({
    DiagnosticSeverity? severity,
    String? filePath,
    int limit = 100,
    int offset = 0,
  });

  /// Returns project-relative file paths that have relationships referencing any of [symbolIds].
  Future<List<String>> getInboundFilesForSymbols(List<SymbolId> symbolIds);

  /// Returns project-relative file paths that have relationships referencing any symbol in [filePath].
  Future<List<String>> getInboundFilesForFile(String filePath);

  /// Atomically updates indexed records for [updatedSourceFiles] and removes [deletedFiles].
  Future<void> applyIncrementalUpdate({
    required List<ProjectSourceFile> updatedSourceFiles,
    required DartalyzerAnalysisSnapshot updatedAnalysis,
    required SnapshotMetadata newMetadata,
    List<String> deletedFiles = const [],
    List<DartDependency>? updatedDependencies,
  });

  /// Atomically updates index metadata in SQLite.
  Future<void> updateMetadata(SnapshotMetadata metadata);

  /// Closes database connection.
  Future<void> close();
}
