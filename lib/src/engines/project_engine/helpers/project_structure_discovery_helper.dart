import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../../shared/helpers/file_policy_helper.dart';
import '../../shared/helpers/generated_file_classifier_helper.dart';
import '../models/project_structure_model.dart';
import '../models/dart_source_root_model.dart';

final _log = Logger('dartalyzer.structure');

/// Conventional directories in Dart/Flutter projects that should be retained
/// in the structure tree even if empty.
const _conventionalDirectories = {
  'lib',
  'test',
  'bin',
  'example',
  'tool',
  'web',
  'integration_test',
  'benchmark',
  'doc',
  'packages',
};

/// Important project configuration file basenames that should always be
/// included in project structure discovery.
const _importantConfigFiles = {
  'pubspec.yaml',
  'pubspec.lock',
  'analysis_options.yaml',
  'build.yaml',
  'devtools_options.yaml',
};

/// Discovers the project filesystem structure adhering to [policy] and [classifier].
///
/// Returns a [ProjectStructure] with a deterministic tree hierarchy.
Future<ProjectStructure> discoverProjectStructure({
  required String projectRoot,
  required ProjectFilePolicy policy,
  required GeneratedFileClassifier classifier,
  List<DartSourceRoot>? sourceRoots,
}) async {
  final dir = Directory(projectRoot);
  if (!await dir.exists()) {
    _log.warning('Project root does not exist: $projectRoot');
    return ProjectStructure.empty(root: '.');
  }

  final entries = await _discoverEntries(
    directory: dir,
    projectRoot: projectRoot,
    isRoot: true,
    policy: policy,
    classifier: classifier,
  );

  _log.fine(
    'Discovered project structure with ${entries.length} top-level entries',
  );
  return ProjectStructure(root: '.', entries: entries);
}

Future<List<ProjectStructureNode>> _discoverEntries({
  required Directory directory,
  required String projectRoot,
  required bool isRoot,
  required ProjectFilePolicy policy,
  required GeneratedFileClassifier classifier,
}) async {
  final List<FileSystemEntity> rawEntities;
  try {
    rawEntities = await directory.list(followLinks: false).toList();
  } on FileSystemException catch (e) {
    _log.warning('Failed to list directory ${directory.path}: $e');
    return const [];
  }

  final nodes = <ProjectStructureNode>[];

  for (final entity in rawEntities) {
    final name = p.basename(entity.path);
    final relPath = p.relative(entity.path, from: projectRoot);

    if (entity is Directory) {
      // Check exclusion policy for directory traversal
      if (!policy.shouldTraverseDirectory(relPath)) continue;

      final children = await _discoverEntries(
        directory: entity,
        projectRoot: projectRoot,
        isRoot: false,
        policy: policy,
        classifier: classifier,
      );

      // Include directory if it has children or is a known conventional directory
      final isConventional = _conventionalDirectories.contains(name);
      if (children.isNotEmpty || isConventional) {
        nodes.add(
          ProjectStructureNode(
            name: name,
            path: relPath,
            isDirectory: true,
            children: children,
          ),
        );
      }
    } else if (entity is File) {
      // Ignore hidden files (e.g. .DS_Store, .gitkeep, etc.)
      if (name.startsWith('.')) continue;

      final isImportantConfig = _importantConfigFiles.contains(name);
      final isDartSource =
          name.endsWith('.dart') && policy.shouldInclude(relPath);

      if (isRoot) {
        // At project root, include non-hidden config/documentation/source files
        nodes.add(
          ProjectStructureNode(
            name: name,
            path: relPath,
            isDirectory: false,
            isGenerated: classifier.isGenerated(entity.path),
          ),
        );
      } else if (isDartSource || isImportantConfig) {
        // Inside subdirectories, include Dart sources and nested configs (e.g. workspace pubspecs)
        nodes.add(
          ProjectStructureNode(
            name: name,
            path: relPath,
            isDirectory: false,
            isGenerated: classifier.isGenerated(entity.path),
          ),
        );
      }
    }
  }

  // Sort deterministically: directories first (alphabetical), then files (alphabetical)
  nodes.sort((a, b) {
    if (a.isDirectory && !b.isDirectory) return -1;
    if (!a.isDirectory && b.isDirectory) return 1;
    return a.name.compareTo(b.name);
  });

  return nodes;
}
