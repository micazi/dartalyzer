import '../engines/shared/enums/freshness_enum.dart';
import '../engines/shared/enums/processing_status_enum.dart';
import '../engines/shared/models/snapshot_metadata_model.dart';

/// The result of an authoritative reconciliation pass.
final class ReconciliationResult {
  /// Whether the reconciliation pass successfully updated the index.
  final bool isSuccess;

  /// Whether the reconciliation was aborted prior to commit due to files changing
  /// on disk while the analyzer was running.
  final bool wasObsolete;

  /// Project-relative paths of files that were reanalyzed and updated in SQLite.
  final List<String> updatedFiles;

  /// Project-relative paths of files that were deleted and purged from SQLite.
  final List<String> deletedFiles;

  /// Current snapshot metadata in the index following this pass.
  final SnapshotMetadata metadata;

  /// Time taken to execute this reconciliation pass.
  final Duration elapsed;

  /// Error message if reconciliation failed.
  final String? errorMessage;

  const ReconciliationResult({
    required this.isSuccess,
    this.wasObsolete = false,
    this.updatedFiles = const [],
    this.deletedFiles = const [],
    required this.metadata,
    required this.elapsed,
    this.errorMessage,
  });

  Freshness get freshness => metadata.freshness;
  ProcessingStatus get status => metadata.status;

  @override
  String toString() =>
      'ReconciliationResult(success: $isSuccess, obsolete: $wasObsolete, '
      'updated: ${updatedFiles.length}, deleted: ${deletedFiles.length}, '
      'freshness: ${freshness.name}, elapsed: ${elapsed.inMilliseconds}ms)';
}
