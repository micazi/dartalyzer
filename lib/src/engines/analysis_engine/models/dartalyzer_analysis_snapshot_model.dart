import '../../project_engine/models/dart_project_snapshot_model.dart';
import '../../shared/enums/completeness_enum.dart';
import '../../shared/enums/freshness_enum.dart';
import '../../shared/models/snapshot_metadata_model.dart';
import '../enums/diagnostic_severity_enum.dart';
import '../enums/symbol_kind_enum.dart';
import 'dart_diagnostic_model.dart';
import 'dart_relationship_model.dart';
import 'dart_symbol_model.dart';
import 'symbol_id_model.dart';

/// An immutable snapshot of a project's Dart code intelligence and semantic analysis.
///
/// Produced by Engine 2 (Analysis Engine). Contains all discovered symbols,
/// structural & semantic relationships, compiler diagnostics, and completeness metadata.
final class DartalyzerAnalysisSnapshot {
  /// The underlying project snapshot produced by Engine 1.
  final DartalyzerProjectSnapshot projectSnapshot;

  /// All declared symbols across the analyzed source files.
  final List<DartalyzerSymbol> symbols;

  /// All resolved relationships (inheritance, calls, references, etc.) between symbols.
  final List<DartalyzerRelationship> relationships;

  /// All compiler diagnostics (lints, warnings, errors) found during analysis.
  final List<DartalyzerDiagnostic> diagnostics;

  /// When this analysis snapshot was created.
  final DateTime createdAt;

  /// Lifecycle, provenance, and operational metadata.
  final SnapshotMetadata metadata;

  /// Source files that could not be analyzed or resolved.
  final List<String> unanalyzedFiles;

  DartalyzerAnalysisSnapshot({
    required this.projectSnapshot,
    required this.symbols,
    required this.relationships,
    required this.diagnostics,
    DateTime? createdAt,
    SnapshotMetadata? metadata,
    List<String> unanalyzedFiles = const [],
  }) : createdAt = createdAt ?? DateTime.now(),
       unanalyzedFiles = List.unmodifiable(
         metadata?.unanalyzedFiles ?? unanalyzedFiles,
       ),
       metadata =
           metadata ??
           SnapshotMetadata.ready(
             generationId:
                 'analysis_${(createdAt ?? DateTime.now()).microsecondsSinceEpoch}',
             inputFingerprint: projectSnapshot.metadata.inputFingerprint,
             freshness: Freshness.current,
             completeness: unanalyzedFiles.isEmpty
                 ? Completeness.complete
                 : Completeness.partial,
             timestamp: createdAt ?? DateTime.now(),
             unanalyzedFiles: unanalyzedFiles,
           );

  /// Convenience accessor for snapshot freshness.
  Freshness get freshness => metadata.freshness;

  /// Convenience accessor for snapshot completeness.
  Completeness get completeness => metadata.completeness;

  /// Convenience accessor for generation ID.
  String get generationId => metadata.generationId;

  /// Whether this snapshot contains only partial results due to unanalyzed files.
  bool get isPartial => metadata.isPartial;

  /// Whether this snapshot is both fully current and completely analyzed.
  bool get isCurrentAndComplete => metadata.isCurrentAndComplete;

  // ─── Filtered Symbol Accessors ──────────────────────────────────────

  /// All discovered class declarations.
  List<DartalyzerSymbol> get classes =>
      symbols.where((s) => s.kind == SymbolKind.class_).toList(growable: false);

  /// All discovered mixin declarations.
  List<DartalyzerSymbol> get mixins =>
      symbols.where((s) => s.kind == SymbolKind.mixin_).toList(growable: false);

  /// All discovered enum declarations.
  List<DartalyzerSymbol> get enums =>
      symbols.where((s) => s.kind == SymbolKind.enum_).toList(growable: false);

  /// All discovered extension declarations.
  List<DartalyzerSymbol> get extensions => symbols
      .where((s) => s.kind == SymbolKind.extension_)
      .toList(growable: false);

  /// All discovered extension type declarations.
  List<DartalyzerSymbol> get extensionTypes => symbols
      .where((s) => s.kind == SymbolKind.extensionType_)
      .toList(growable: false);

  /// All discovered typedef / type alias declarations.
  List<DartalyzerSymbol> get typedefs => symbols
      .where((s) => s.kind == SymbolKind.typedef_)
      .toList(growable: false);

  /// All discovered top-level function declarations.
  List<DartalyzerSymbol> get topLevelFunctions => symbols
      .where((s) => s.kind == SymbolKind.function_)
      .toList(growable: false);

  /// All discovered methods.
  List<DartalyzerSymbol> get methods => symbols
      .where((s) => s.kind == SymbolKind.method_)
      .toList(growable: false);

  /// All discovered fields.
  List<DartalyzerSymbol> get fields =>
      symbols.where((s) => s.kind == SymbolKind.field_).toList(growable: false);

  // ─── Lookup Helpers ────────────────────────────────────────────────

  /// Finds a symbol by its canonical ID, or returns null if not found.
  DartalyzerSymbol? findSymbol(SymbolId id) {
    for (final s in symbols) {
      if (s.id == id) return s;
    }
    return null;
  }

  /// Returns all symbols declared in a given project-relative file path.
  List<DartalyzerSymbol> symbolsInFile(String relativePath) {
    return symbols
        .where((s) => s.relativePath == relativePath)
        .toList(growable: false);
  }

  /// Returns all relationships originating from [fromId].
  List<DartalyzerRelationship> relationshipsFrom(SymbolId fromId) {
    return relationships
        .where((r) => r.fromId == fromId)
        .toList(growable: false);
  }

  /// Returns all relationships targeting [toId].
  List<DartalyzerRelationship> relationshipsTo(SymbolId toId) {
    return relationships.where((r) => r.toId == toId).toList(growable: false);
  }

  // ─── Diagnostic Helpers ────────────────────────────────────────────

  /// Whether any compile errors were encountered.
  bool get hasErrors =>
      diagnostics.any((d) => d.severity == DiagnosticSeverity.error);

  /// Total count of compile errors.
  int get errorCount =>
      diagnostics.where((d) => d.severity == DiagnosticSeverity.error).length;

  /// Total count of warnings.
  int get warningCount =>
      diagnostics.where((d) => d.severity == DiagnosticSeverity.warning).length;

  /// Total count of lints.
  int get lintCount =>
      diagnostics.where((d) => d.severity == DiagnosticSeverity.lint).length;

  Map<String, dynamic> toJson() => {
    'project_name': projectSnapshot.name,
    'created_at': createdAt.toIso8601String(),
    'metadata': metadata.toJson(),
    'symbol_count': symbols.length,
    'relationship_count': relationships.length,
    'diagnostic_count': diagnostics.length,
    if (unanalyzedFiles.isNotEmpty) 'unanalyzed_files': unanalyzedFiles,
    'symbols': symbols.map((s) => s.toJson()).toList(),
    'relationships': relationships.map((r) => r.toJson()).toList(),
    'diagnostics': diagnostics.map((d) => d.toJson()).toList(),
  };

  @override
  String toString() =>
      'DartalyzerAnalysisSnapshot(${projectSnapshot.name}, ${symbols.length} symbols, '
      '${relationships.length} relationships, ${diagnostics.length} diagnostics)';
}
