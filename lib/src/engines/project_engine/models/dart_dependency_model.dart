import '../enums/dependency_scope_enum.dart';
import '../enums/dependency_source_enum.dart';

/// A normalized representation of a dependency declared in pubspec.yaml.
///
/// Carries source-specific information: for [DependencySource.path] the
/// declared and resolved paths; for [DependencySource.git] the repo URL,
/// ref, and path within the repo; for [DependencySource.sdk] the SDK name.
final class DartDependency {
  /// The package name.
  final String name;

  /// Whether this is a regular, dev, or override dependency.
  final DependencyScope scope;

  /// The source type.
  final DependencySource source;

  /// The version constraint string (e.g. `"^11.2.0"`), if any.
  final String? versionConstraint;

  // -- Path dependency fields --

  /// The path as declared in pubspec.yaml (for path dependencies).
  final String? declaredPath;

  /// The resolved absolute path on disk (for path dependencies).
  final String? resolvedPath;

  // -- Git dependency fields --

  /// The git repository URL (for git dependencies).
  final String? gitUrl;

  /// The git ref (branch, tag, or commit; for git dependencies).
  final String? gitRef;

  /// The path within the git repository (for git dependencies).
  final String? gitPath;

  // -- SDK dependency fields --

  /// The SDK name (for sdk dependencies, e.g. `"flutter"`).
  final String? sdkName;

  const DartDependency({
    required this.name,
    required this.scope,
    required this.source,
    this.versionConstraint,
    this.declaredPath,
    this.resolvedPath,
    this.gitUrl,
    this.gitRef,
    this.gitPath,
    this.sdkName,
  });

  /// Whether this is a local/path dependency.
  bool get isPath => source == DependencySource.path;

  /// Whether this is an SDK dependency (Flutter, flutter_test, etc.).
  bool get isSdk => source == DependencySource.sdk;

  @override
  String toString() {
    final buffer = StringBuffer('$name ($scope, $source');
    if (versionConstraint != null) buffer.write(', $versionConstraint');
    if (declaredPath != null) buffer.write(', path: $declaredPath');
    if (resolvedPath != null) buffer.write(', resolved: $resolvedPath');
    if (gitUrl != null) buffer.write(', git: $gitUrl');
    if (sdkName != null) buffer.write(', sdk: $sdkName');
    buffer.write(')');
    return buffer.toString();
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DartDependency && name == other.name && scope == other.scope;

  @override
  int get hashCode => Object.hash(name, scope);
}
