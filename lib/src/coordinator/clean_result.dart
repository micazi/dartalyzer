/// Result of a [DartalyzerCoordinator.clean] operation.
final class CleanResult {
  /// Whether the persistent index directory (`.dart_tool/dartalyzer/`) was removed.
  final bool cleanedIndex;

  /// Whether the human-readable documentation directory (`.dartalyzer/docs/`) was removed.
  final bool cleanedDocs;

  /// Absolute paths of directories and files removed during cleanup.
  final List<String> removedPaths;

  const CleanResult({
    required this.cleanedIndex,
    required this.cleanedDocs,
    required this.removedPaths,
  });

  @override
  String toString() =>
      'CleanResult(index: $cleanedIndex, docs: $cleanedDocs, removed: ${removedPaths.length} paths)';
}
