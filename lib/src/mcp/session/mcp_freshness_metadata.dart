import '../../engines/shared/enums/completeness_enum.dart';
import '../../engines/shared/enums/freshness_enum.dart';
import '../../engines/shared/models/index_status_model.dart';
import '../../engines/shared/models/snapshot_metadata_model.dart';

/// Structured index freshness and completeness envelope included in MCP responses.
final class McpIndexFreshness {
  /// Default warning emitted whenever the index is stale relative to disk files.
  static const String staleWarning =
      'Index is stale relative to disk files. '
      'Call dartalyzer_reconcile to refresh before relying on results.';

  /// Temporal freshness (`current` or `stale`).
  final Freshness freshness;

  /// Scope completeness (`complete`, `partial`, or `empty`).
  final Completeness completeness;

  /// Committed index generation ID, if available.
  final String? generationId;

  /// Timestamp when the index was last committed, if available.
  final DateTime? lastCommittedAt;

  /// Actionable warning when the index is stale or incomplete.
  final String? warning;

  /// Whether [freshness] is [Freshness.stale].
  bool get isStale => freshness == Freshness.stale;

  const McpIndexFreshness({
    required this.freshness,
    required this.completeness,
    this.generationId,
    this.lastCommittedAt,
    this.warning,
  });

  /// Builds [McpIndexFreshness] from an [IndexStatus] snapshot.
  factory McpIndexFreshness.fromIndexStatus(
    IndexStatus status, {
    String? warningOverride,
  }) {
    final warning =
        warningOverride ??
        (status.freshness == Freshness.stale ? staleWarning : null);
    return McpIndexFreshness(
      freshness: status.freshness,
      completeness: status.completeness,
      generationId: status.generationId,
      lastCommittedAt: status.lastCommittedAt,
      warning: warning,
    );
  }

  /// Builds [McpIndexFreshness] from [SnapshotMetadata].
  factory McpIndexFreshness.fromMetadata(
    SnapshotMetadata metadata, {
    String? warningOverride,
  }) {
    final warning =
        warningOverride ??
        (metadata.freshness == Freshness.stale ? staleWarning : null);
    return McpIndexFreshness(
      freshness: metadata.freshness,
      completeness: metadata.completeness,
      generationId: metadata.generationId,
      lastCommittedAt: metadata.timestamp,
      warning: warning,
    );
  }

  /// Serializes freshness metadata using `snake_case` JSON keys.
  Map<String, dynamic> toJson() => {
    'freshness': freshness.name,
    'completeness': completeness.name,
    'is_stale': isStale,
    if (generationId != null) 'generation_id': generationId,
    if (lastCommittedAt != null)
      'last_committed_at': lastCommittedAt!.toIso8601String(),
    if (warning != null) 'warning': warning,
  };
}
