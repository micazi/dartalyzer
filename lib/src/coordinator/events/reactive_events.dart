/// Base class for all reactive engine notification events.
sealed class ReactiveEvent {
  final DateTime timestamp;
  const ReactiveEvent({required this.timestamp});

  /// Serializes the event to a JSON-compatible map.
  Map<String, dynamic> toJson();
}

/// Emitted when file modifications are detected on disk and debounced.
final class FileChangeDetectedEvent extends ReactiveEvent {
  /// The paths that triggered the event.
  final List<String> paths;

  const FileChangeDetectedEvent({
    required this.paths,
    required super.timestamp,
  });

  @override
  Map<String, dynamic> toJson() => {
    'event': 'file_change_detected',
    'timestamp': timestamp.toIso8601String(),
    'paths': paths,
  };

  @override
  String toString() => 'FileChangeDetectedEvent(paths: ${paths.length})';
}

/// Emitted when an authoritative reconciliation pass commences.
final class ReconciliationStartedEvent extends ReactiveEvent {
  /// Optional dirty path hints passed into the reconciliation run.
  final List<String>? pathHints;

  const ReconciliationStartedEvent({this.pathHints, required super.timestamp});

  @override
  Map<String, dynamic> toJson() => {
    'event': 'reconciliation_started',
    'timestamp': timestamp.toIso8601String(),
    'path_hints': pathHints,
  };

  @override
  String toString() =>
      'ReconciliationStartedEvent(hints: ${pathHints?.length ?? "none"})';
}

/// Emitted when SQLite index is successfully updated and committed.
final class IndexCommittedEvent extends ReactiveEvent {
  /// The newly committed generation ID.
  final String generationId;

  /// Files that were analyzed and replaced in SQLite.
  final List<String> updatedFiles;

  /// Files that were deleted and purged from SQLite.
  final List<String> deletedFiles;

  /// Elapsed time taken by the reconciliation pipeline.
  final Duration elapsed;

  const IndexCommittedEvent({
    required this.generationId,
    required this.updatedFiles,
    required this.deletedFiles,
    required this.elapsed,
    required super.timestamp,
  });

  @override
  Map<String, dynamic> toJson() => {
    'event': 'index_committed',
    'timestamp': timestamp.toIso8601String(),
    'generation_id': generationId,
    'updated_files': updatedFiles,
    'deleted_files': deletedFiles,
    'elapsed_ms': elapsed.inMilliseconds,
  };

  @override
  String toString() =>
      'IndexCommittedEvent($generationId, updated: ${updatedFiles.length}, deleted: ${deletedFiles.length}, in ${elapsed.inMilliseconds}ms)';
}

/// Emitted when a reconciliation attempt fails or aborts.
final class ReconciliationFailedEvent extends ReactiveEvent {
  final String error;
  final Duration elapsed;

  const ReconciliationFailedEvent({
    required this.error,
    required this.elapsed,
    required super.timestamp,
  });

  @override
  Map<String, dynamic> toJson() => {
    'event': 'reconciliation_failed',
    'timestamp': timestamp.toIso8601String(),
    'error': error,
    'elapsed_ms': elapsed.inMilliseconds,
  };

  @override
  String toString() => 'ReconciliationFailedEvent(error: "$error")';
}
