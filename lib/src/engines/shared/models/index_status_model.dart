import '../enums/completeness_enum.dart';
import '../enums/freshness_enum.dart';
import '../enums/processing_status_enum.dart';

/// Structured inspection model representing the current status and health of the index.
final class IndexStatus {
  /// Whether the SQLite index database file exists on disk.
  final bool exists;

  /// Current processing status (ready, building, failed, missing).
  final ProcessingStatus status;

  /// Temporal freshness relative to known project inputs.
  final Freshness freshness;

  /// Scope coverage of the index.
  final Completeness completeness;

  /// The active committed generation ID, if built.
  final String? generationId;

  /// Timestamp when the index was last committed.
  final DateTime? lastCommittedAt;

  /// Total number of indexed source files.
  final int fileCount;

  /// Total number of indexed declarations.
  final int symbolCount;

  /// Total number of indexed relationships.
  final int relationshipCount;

  /// Total number of compiler diagnostics recorded in the index.
  final int diagnosticCount;

  /// Operational errors or diagnostics recorded during the last update attempt.
  final List<String> operationalErrors;

  const IndexStatus({
    required this.exists,
    required this.status,
    required this.freshness,
    required this.completeness,
    this.generationId,
    this.lastCommittedAt,
    this.fileCount = 0,
    this.symbolCount = 0,
    this.relationshipCount = 0,
    this.diagnosticCount = 0,
    this.operationalErrors = const [],
  });

  /// Factory for a project that has never built an index.
  factory IndexStatus.missing() {
    return const IndexStatus(
      exists: false,
      status: ProcessingStatus.missing,
      freshness: Freshness.stale,
      completeness: Completeness.empty,
      fileCount: 0,
      symbolCount: 0,
      relationshipCount: 0,
      diagnosticCount: 0,
      operationalErrors: [],
    );
  }

  /// Whether the index exists, is ready, current, and completely covers the project.
  bool get isHealthy =>
      exists &&
      status == ProcessingStatus.ready &&
      freshness == Freshness.current &&
      completeness == Completeness.complete;

  Map<String, dynamic> toJson() => {
    'exists': exists,
    'status': status.name,
    'freshness': freshness.name,
    'completeness': completeness.name,
    'generation_id': generationId,
    'last_committed_at': lastCommittedAt?.toIso8601String(),
    'file_count': fileCount,
    'symbol_count': symbolCount,
    'relationship_count': relationshipCount,
    'diagnostic_count': diagnosticCount,
    if (operationalErrors.isNotEmpty) 'operational_errors': operationalErrors,
  };

  @override
  String toString() =>
      'IndexStatus(exists: $exists, status: $status, freshness: $freshness, '
      'completeness: $completeness, gen: $generationId, symbols: $symbolCount)';
}
