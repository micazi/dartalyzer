import '../enums/completeness_enum.dart';
import '../enums/freshness_enum.dart';
import '../enums/processing_status_enum.dart';

/// Immutable provenance and lifecycle metadata attached to snapshots.
///
/// Records the engine generation, input fingerprint, freshness, completeness,
/// and any operational errors or unanalyzed files encountered during processing.
final class SnapshotMetadata {
  /// The generation identifier for this snapshot.
  final String generationId;

  /// Deterministic fingerprint of the inputs that produced this snapshot.
  final String inputFingerprint;

  /// The version of the producing engine.
  final String engineVersion;

  /// Operational state of the producing stage.
  final ProcessingStatus status;

  /// Temporal freshness relative to known disk inputs.
  final Freshness freshness;

  /// Completeness of the snapshot's declared scope.
  final Completeness completeness;

  /// Timestamp when this snapshot was created or committed.
  final DateTime timestamp;

  /// Source files that could not be analyzed or resolved.
  final List<String> unanalyzedFiles;

  /// Operational diagnostics or errors recorded during production.
  final List<String> operationalErrors;

  const SnapshotMetadata({
    required this.generationId,
    required this.inputFingerprint,
    required this.engineVersion,
    required this.status,
    required this.freshness,
    required this.completeness,
    required this.timestamp,
    this.unanalyzedFiles = const [],
    this.operationalErrors = const [],
  });

  /// Factory creating an initial/ready metadata envelope.
  factory SnapshotMetadata.ready({
    required String generationId,
    required String inputFingerprint,
    String engineVersion = '0.2.0',
    Freshness freshness = Freshness.current,
    Completeness completeness = Completeness.complete,
    DateTime? timestamp,
    List<String> unanalyzedFiles = const [],
    List<String> operationalErrors = const [],
  }) {
    return SnapshotMetadata(
      generationId: generationId,
      inputFingerprint: inputFingerprint,
      engineVersion: engineVersion,
      status: ProcessingStatus.ready,
      freshness: freshness,
      completeness: completeness,
      timestamp: timestamp ?? DateTime.now(),
      unanalyzedFiles: unanalyzedFiles,
      operationalErrors: operationalErrors,
    );
  }

  /// Whether this snapshot is both current and complete.
  bool get isCurrentAndComplete =>
      freshness == Freshness.current && completeness == Completeness.complete;

  /// Whether this snapshot contains partial results.
  bool get isPartial => completeness == Completeness.partial;

  /// Returns a copy of this metadata with the specified fields updated.
  SnapshotMetadata copyWith({
    String? generationId,
    String? inputFingerprint,
    String? engineVersion,
    ProcessingStatus? status,
    Freshness? freshness,
    Completeness? completeness,
    DateTime? timestamp,
    List<String>? unanalyzedFiles,
    List<String>? operationalErrors,
  }) {
    return SnapshotMetadata(
      generationId: generationId ?? this.generationId,
      inputFingerprint: inputFingerprint ?? this.inputFingerprint,
      engineVersion: engineVersion ?? this.engineVersion,
      status: status ?? this.status,
      freshness: freshness ?? this.freshness,
      completeness: completeness ?? this.completeness,
      timestamp: timestamp ?? this.timestamp,
      unanalyzedFiles: unanalyzedFiles ?? this.unanalyzedFiles,
      operationalErrors: operationalErrors ?? this.operationalErrors,
    );
  }

  Map<String, dynamic> toJson() => {
    'generation_id': generationId,
    'input_fingerprint': inputFingerprint,
    'engine_version': engineVersion,
    'status': status.name,
    'freshness': freshness.name,
    'completeness': completeness.name,
    'timestamp': timestamp.toIso8601String(),
    if (unanalyzedFiles.isNotEmpty) 'unanalyzed_files': unanalyzedFiles,
    if (operationalErrors.isNotEmpty) 'operational_errors': operationalErrors,
  };

  factory SnapshotMetadata.fromJson(Map<String, dynamic> json) =>
      SnapshotMetadata(
        generationId: json['generation_id'] as String,
        inputFingerprint: json['input_fingerprint'] as String? ?? '',
        engineVersion: json['engine_version'] as String? ?? '0.2.0',
        status: ProcessingStatus.values.firstWhere(
          (s) => s.name == json['status'],
          orElse: () => ProcessingStatus.ready,
        ),
        freshness: Freshness.values.firstWhere(
          (f) => f.name == json['freshness'],
          orElse: () => Freshness.current,
        ),
        completeness: Completeness.values.firstWhere(
          (c) => c.name == json['completeness'],
          orElse: () => Completeness.complete,
        ),
        timestamp: DateTime.parse(json['timestamp'] as String),
        unanalyzedFiles:
            (json['unanalyzed_files'] as List<dynamic>?)?.cast<String>() ??
            const [],
        operationalErrors:
            (json['operational_errors'] as List<dynamic>?)?.cast<String>() ??
            const [],
      );

  @override
  String toString() =>
      'SnapshotMetadata(gen: $generationId, $status, $freshness, $completeness)';
}
