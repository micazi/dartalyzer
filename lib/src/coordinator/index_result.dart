import '../engines/shared/enums/freshness_enum.dart';
import '../engines/shared/enums/processing_status_enum.dart';
import '../engines/shared/models/snapshot_metadata_model.dart';
import 'reconciliation_result.dart';

/// The operation category performed during an [index()] call.
enum IndexOperationKind {
  /// The index did not exist and was built from scratch.
  initialBuild,

  /// An existing index was authoritatively updated with incremental file changes.
  incrementalReconcile,

  /// A full rebuild was explicitly requested and performed.
  fullRebuild,
}

/// The result of a high-level index operation via [DartalyzerCoordinator.index].
final class IndexResult {
  /// Whether the indexing operation succeeded.
  final bool isSuccess;

  /// Whether this was an initial build, an incremental reconciliation, or a full rebuild.
  final IndexOperationKind operationKind;

  /// Project-relative paths of files that were reanalyzed and updated in the index.
  final List<String> updatedFiles;

  /// Project-relative paths of files that were removed from the index.
  final List<String> deletedFiles;

  /// Active snapshot metadata in SQLite after this indexing operation.
  final SnapshotMetadata metadata;

  /// Total time taken for the operation.
  final Duration elapsed;

  /// Error message if the operation failed.
  final String? errorMessage;

  /// Whether the operation was aborted because disk files changed during processing.
  final bool wasObsolete;

  const IndexResult({
    required this.isSuccess,
    required this.operationKind,
    this.updatedFiles = const [],
    this.deletedFiles = const [],
    required this.metadata,
    required this.elapsed,
    this.errorMessage,
    this.wasObsolete = false,
  });

  /// Factory creating an [IndexResult] from an incremental [ReconciliationResult].
  factory IndexResult.fromReconciliation(ReconciliationResult result) {
    return IndexResult(
      isSuccess: result.isSuccess,
      operationKind: IndexOperationKind.incrementalReconcile,
      updatedFiles: result.updatedFiles,
      deletedFiles: result.deletedFiles,
      metadata: result.metadata,
      elapsed: result.elapsed,
      errorMessage: result.errorMessage,
      wasObsolete: result.wasObsolete,
    );
  }

  /// Freshness of the index.
  Freshness get freshness => metadata.freshness;

  /// Processing status of the index.
  ProcessingStatus get status => metadata.status;

  /// Serializes the index operation result to a JSON-compatible map.
  Map<String, dynamic> toJson() => {
    'is_success': isSuccess,
    'operation_kind': operationKind.name,
    'updated_files': updatedFiles,
    'deleted_files': deletedFiles,
    'elapsed_ms': elapsed.inMilliseconds,
    'freshness': freshness.name,
    'status': status.name,
    'was_obsolete': wasObsolete,
    if (errorMessage != null) 'error_message': errorMessage,
    'metadata': metadata.toJson(),
  };

  @override
  String toString() =>
      'IndexResult(kind: ${operationKind.name}, success: $isSuccess, '
      'updated: ${updatedFiles.length}, deleted: ${deletedFiles.length}, '
      'freshness: ${freshness.name}, elapsed: ${elapsed.inMilliseconds}ms)';
}
