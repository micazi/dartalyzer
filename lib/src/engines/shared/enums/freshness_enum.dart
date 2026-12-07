/// Represents the temporal validity of an engine output relative to current inputs.
enum Freshness {
  /// The output corresponds to the current project inputs and engine configuration.
  current,

  /// One or more relevant inputs (files, dependencies, configuration) have changed,
  /// so the output must not be treated as fully current.
  stale;

  @override
  String toString() => name;
}
