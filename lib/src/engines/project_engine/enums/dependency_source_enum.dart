/// The source type of a dependency.
enum DependencySource {
  /// A package hosted on pub.dev or another server.
  hosted,

  /// A local path dependency.
  path,

  /// A git-referenced dependency.
  git,

  /// An SDK dependency (e.g. `flutter`, `flutter_test`).
  sdk;

  @override
  String toString() => name;
}
