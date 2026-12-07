/// Represents the operational processing state of an engine output.
enum ProcessingStatus {
  /// Output was produced and is ready for consumption.
  ready,

  /// A processing operation is actively running to build or update this output.
  building,

  /// The most recent processing attempt failed with an unrecoverable error.
  failed,

  /// No output has ever been built or committed.
  missing;

  @override
  String toString() => name;
}
