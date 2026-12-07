import '../enums/source_root_kind_enum.dart';

/// A discovered Dart source file within the project.
///
/// Engine 1 only records filesystem/project metadata for each file —
/// no Dart AST is parsed.
final class ProjectSourceFile {
  /// The absolute path to this source file.
  final String absolutePath;

  /// The path relative to the project root.
  final String relativePath;

  /// Which source root this file belongs to.
  final SourceRootKind rootKind;

  /// Whether this file appears to be generated code (e.g. `*.g.dart`).
  final bool isGenerated;

  const ProjectSourceFile({
    required this.absolutePath,
    required this.relativePath,
    required this.rootKind,
    required this.isGenerated,
  });

  @override
  String toString() =>
      'ProjectSourceFile($relativePath, root: $rootKind, generated: $isGenerated)';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ProjectSourceFile && absolutePath == other.absolutePath;

  @override
  int get hashCode => absolutePath.hashCode;
}
