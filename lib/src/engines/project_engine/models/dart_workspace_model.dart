/// Represents a Dart workspace and its member packages.
///
/// A workspace is identified by a root pubspec.yaml that declares a
/// `workspace:` field listing member package paths.
final class DartWorkspace {
  /// The absolute path to the workspace root directory.
  final String rootPath;

  /// The member package entries as declared in the workspace root's pubspec.
  final List<WorkspaceMember> members;

  const DartWorkspace({required this.rootPath, required this.members});

  @override
  String toString() => 'DartWorkspace($rootPath, ${members.length} members)';
}

/// A package that is a member of a Dart workspace.
final class WorkspaceMember {
  /// The package name (from its pubspec.yaml).
  final String name;

  /// The path as declared in the workspace root's pubspec.
  final String declaredPath;

  /// The resolved absolute path on disk.
  final String resolvedPath;

  /// Whether this member's directory exists on disk.
  final bool exists;

  const WorkspaceMember({
    required this.name,
    required this.declaredPath,
    required this.resolvedPath,
    required this.exists,
  });

  @override
  String toString() => 'WorkspaceMember($name, $declaredPath)';
}
