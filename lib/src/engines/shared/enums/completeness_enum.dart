/// Represents the degree of coverage or completeness of an engine output.
enum Completeness {
  /// All declared targets within scope were successfully processed.
  complete,

  /// A usable output exists, but some targets, files, or references failed or were skipped.
  partial,

  /// No data was successfully processed.
  empty;

  @override
  String toString() => name;
}
