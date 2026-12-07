import '../engines/shared/enums/completeness_enum.dart';
import '../engines/shared/enums/freshness_enum.dart';

/// The typed result of an orchestration or reconciliation cycle.
final class OrchestrationResult {
  /// Whether the orchestration run succeeded without unrecoverable errors.
  final bool isSuccess;

  /// The resulting project freshness after this cycle.
  final Freshness freshness;

  /// The resulting project completeness after this cycle.
  final Completeness completeness;

  /// The stages that were recomputed during this cycle.
  final List<String> updatedStages;

  /// The stages that were skipped because their inputs were already current.
  final List<String> skippedStages;

  /// The stages that failed during execution.
  final List<String> failedStages;

  /// Time taken to complete the orchestration run.
  final Duration elapsed;

  const OrchestrationResult({
    required this.isSuccess,
    required this.freshness,
    required this.completeness,
    required this.updatedStages,
    required this.skippedStages,
    required this.failedStages,
    required this.elapsed,
  });

  @override
  String toString() =>
      'OrchestrationResult(success: $isSuccess, $freshness, $completeness, '
      'updated: $updatedStages, skipped: $skippedStages, failed: $failedStages, '
      '${elapsed.inMilliseconds}ms)';
}
