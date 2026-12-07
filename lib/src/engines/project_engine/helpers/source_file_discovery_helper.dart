import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../../shared/helpers/file_policy_helper.dart';
import '../../shared/helpers/generated_file_classifier_helper.dart';
import '../enums/source_root_kind_enum.dart';
import '../models/dart_source_root_model.dart';
import '../models/project_source_file_model.dart';

final _log = Logger('dartalyzer.files');

/// Discovers source roots for a Dart project.
///
/// Checks for the existence of each conventional directory and returns
/// only those that exist, unless [includeAbsent] is true.
Future<List<DartSourceRoot>> discoverSourceRoots(
  String projectRoot, {
  bool includeAbsent = false,
}) async {
  final roots = <DartSourceRoot>[];

  for (final kind in SourceRootKind.values) {
    final absolutePath = p.join(projectRoot, kind.directoryName);
    final exists = await Directory(absolutePath).exists();

    if (exists || includeAbsent) {
      roots.add(
        DartSourceRoot(
          kind: kind,
          absolutePath: absolutePath,
          relativePath: kind.directoryName,
          exists: exists,
        ),
      );
    }
  }

  _log.fine(
    'Discovered ${roots.length} source roots '
    '(${roots.where((r) => r.exists).length} existing)',
  );
  return roots;
}

/// Discovers all Dart source files under the given [sourceRoots].
///
/// Applies the [policy] to determine which files/directories to include
/// and uses the [classifier] to flag generated files.
Future<List<ProjectSourceFile>> discoverSourceFiles({
  required String projectRoot,
  required List<DartSourceRoot> sourceRoots,
  required ProjectFilePolicy policy,
  required GeneratedFileClassifier classifier,
}) async {
  final files = <ProjectSourceFile>[];

  for (final root in sourceRoots) {
    if (!root.exists) continue;

    await _walkDirectory(
      directory: Directory(root.absolutePath),
      projectRoot: projectRoot,
      rootKind: root.kind,
      policy: policy,
      classifier: classifier,
      results: files,
    );
  }

  _log.fine(
    'Discovered ${files.length} source files '
    '(${files.where((f) => f.isGenerated).length} generated)',
  );
  return files;
}

Future<void> _walkDirectory({
  required Directory directory,
  required String projectRoot,
  required SourceRootKind rootKind,
  required ProjectFilePolicy policy,
  required GeneratedFileClassifier classifier,
  required List<ProjectSourceFile> results,
}) async {
  final List<FileSystemEntity> entities;
  try {
    entities = await directory.list(followLinks: false).toList();
  } on FileSystemException catch (e) {
    _log.warning('Failed to list directory ${directory.path}: $e');
    return;
  }

  for (final entity in entities) {
    final relativePath = p.relative(entity.path, from: projectRoot);

    if (entity is Directory) {
      if (policy.shouldTraverseDirectory(relativePath)) {
        await _walkDirectory(
          directory: entity,
          projectRoot: projectRoot,
          rootKind: rootKind,
          policy: policy,
          classifier: classifier,
          results: results,
        );
      }
    } else if (entity is File) {
      if (policy.shouldInclude(relativePath)) {
        results.add(
          ProjectSourceFile(
            absolutePath: entity.path,
            relativePath: relativePath,
            rootKind: rootKind,
            isGenerated: classifier.isGenerated(entity.path),
          ),
        );
      }
    }
  }
}
