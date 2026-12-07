/// A node in the project filesystem structure tree.
///
/// Represents either a directory or a file, with relative paths from the
/// project root and classification metadata (such as whether a file is generated).
final class ProjectStructureNode {
  /// The entry name (e.g. `"lib"` or `"main.dart"`).
  final String name;

  /// The path relative to the project root (e.g. `"lib/main.dart"`).
  final String path;

  /// Whether this node represents a directory.
  final bool isDirectory;

  /// Whether this file appears to be generated code (e.g. `*.g.dart`).
  final bool isGenerated;

  /// Children of this directory node (empty for files).
  final List<ProjectStructureNode> children;

  const ProjectStructureNode({
    required this.name,
    required this.path,
    required this.isDirectory,
    this.isGenerated = false,
    this.children = const [],
  });

  /// The total number of files in this node and its descendants.
  int get fileCount {
    if (!isDirectory) return 1;
    var count = 0;
    for (final child in children) {
      count += child.fileCount;
    }
    return count;
  }

  /// The total number of directories in this node and its descendants.
  int get directoryCount {
    if (!isDirectory) return 0;
    var count = 1;
    for (final child in children) {
      count += child.directoryCount;
    }
    return count;
  }

  /// The total number of generated files in this node and its descendants.
  int get generatedCount {
    if (!isDirectory) return isGenerated ? 1 : 0;
    var count = 0;
    for (final child in children) {
      count += child.generatedCount;
    }
    return count;
  }

  Map<String, dynamic> toJson() {
    final map = <String, dynamic>{
      'name': name,
      'path': path,
      'type': isDirectory ? 'directory' : 'file',
    };
    if (!isDirectory) {
      map['isGenerated'] = isGenerated;
    } else {
      map['children'] = children.map((c) => c.toJson()).toList(growable: false);
    }
    return map;
  }

  factory ProjectStructureNode.fromJson(Map<String, dynamic> json) {
    final isDir = json['type'] == 'directory';
    final rawChildren = json['children'] as List<dynamic>?;
    return ProjectStructureNode(
      name: json['name'] as String,
      path: json['path'] as String,
      isDirectory: isDir,
      isGenerated: json['isGenerated'] as bool? ?? false,
      children: isDir && rawChildren != null
          ? rawChildren
                .map(
                  (c) =>
                      ProjectStructureNode.fromJson(c as Map<String, dynamic>),
                )
                .toList(growable: false)
          : const [],
    );
  }

  @override
  String toString() => isDirectory
      ? 'DirectoryNode($name, ${children.length} children)'
      : 'FileNode($name${isGenerated ? ' [generated]' : ''})';
}

/// The structured filesystem representation of a project.
///
/// Contains the hierarchical tree of files and directories discovered
/// by the Project Engine.
final class ProjectStructure {
  /// The root path of the project (typically `"."` for portable representation).
  final String root;

  /// Top-level entries in the project structure.
  final List<ProjectStructureNode> entries;

  const ProjectStructure({this.root = '.', required this.entries});

  /// Creates an empty project structure.
  factory ProjectStructure.empty({String root = '.'}) =>
      ProjectStructure(root: root, entries: const []);

  /// The total number of files in the project structure.
  int get fileCount => entries.fold(0, (sum, e) => sum + e.fileCount);

  /// The total number of directories in the project structure.
  int get directoryCount => entries.fold(0, (sum, e) => sum + e.directoryCount);

  /// The total number of generated files in the project structure.
  int get generatedCount => entries.fold(0, (sum, e) => sum + e.generatedCount);

  Map<String, dynamic> toJson() => {
    'root': root,
    'entries': entries.map((e) => e.toJson()).toList(growable: false),
  };

  factory ProjectStructure.fromJson(Map<String, dynamic> json) {
    final rawEntries = json['entries'] as List<dynamic>? ?? const [];
    return ProjectStructure(
      root: json['root'] as String? ?? '.',
      entries: rawEntries
          .map((e) => ProjectStructureNode.fromJson(e as Map<String, dynamic>))
          .toList(growable: false),
    );
  }

  @override
  String toString() =>
      'ProjectStructure($root, ${entries.length} top-level entries)';
}
