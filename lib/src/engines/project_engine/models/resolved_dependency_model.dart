/// A dependency as resolved in pubspec.lock.
///
/// Represents the concrete version and source that was resolved by `pub get`,
/// as opposed to the declared constraint from pubspec.yaml.
final class ResolvedDependency {
  /// The package name.
  final String name;

  /// The concrete resolved version (e.g. `"11.2.0"`).
  final String version;

  /// The source type as recorded in the lockfile (e.g. `"hosted"`, `"path"`,
  /// `"git"`, `"sdk"`).
  final String source;

  /// Additional source-specific description from the lockfile.
  ///
  /// For hosted: contains `url` and `name`.
  /// For path: contains `path` and `relative`.
  /// For git: contains `url`, `ref`, `resolved-ref`, and optionally `path`.
  final Map<String, dynamic> description;

  /// Whether this is a direct dependency (as opposed to transitive).
  final bool isDirect;

  const ResolvedDependency({
    required this.name,
    required this.version,
    required this.source,
    required this.description,
    required this.isDirect,
  });

  @override
  String toString() => '$name $version ($source)';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ResolvedDependency &&
          name == other.name &&
          version == other.version;

  @override
  int get hashCode => Object.hash(name, version);
}
