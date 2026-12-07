import '../enums/source_root_kind_enum.dart';

/// A discovered source root within a Dart project.
///
/// Represents a conventional directory (e.g. `lib/`, `test/`) along with its
/// existence status and filesystem paths. Only roots that exist on disk are
/// included in the project snapshot by default.
final class DartSourceRoot {
  /// The kind of source root.
  final SourceRootKind kind;

  /// The absolute path to this source root.
  final String absolutePath;

  /// The path relative to the project root.
  final String relativePath;

  /// Whether this directory actually exists on disk.
  final bool exists;

  const DartSourceRoot({
    required this.kind,
    required this.absolutePath,
    required this.relativePath,
    required this.exists,
  });

  @override
  String toString() => '$kind ($relativePath, exists: $exists)';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DartSourceRoot &&
          kind == other.kind &&
          absolutePath == other.absolutePath;

  @override
  int get hashCode => Object.hash(kind, absolutePath);
}
