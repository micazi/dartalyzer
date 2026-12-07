import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../../shared/models/dartalyzer_exception_model.dart';

final _log = Logger('dartalyzer.discovery');

/// Resolves a given filesystem path to a Dart project root.
///
/// Walks upward from [inputPath] looking for a `pubspec.yaml` file.
/// Supports both direct root paths and nested paths within a project.
///
/// Throws [ProjectNotFound] if no project root can be determined.
/// Throws [FilesystemAccessFailure] if the path doesn't exist or can't be
/// accessed.
Future<String> resolveProjectRoot(String inputPath) async {
  final resolved = p.normalize(p.absolute(inputPath));
  _log.fine('Resolving project root from: $resolved');

  final type = await FileSystemEntity.type(resolved);

  if (type == FileSystemEntityType.notFound) {
    throw ProjectNotFound(
      path: resolved,
      message: 'Path does not exist: $resolved',
    );
  }

  // If it's a file, start from its parent directory
  String searchDir;
  if (type == FileSystemEntityType.file) {
    searchDir = p.dirname(resolved);
  } else if (type == FileSystemEntityType.directory) {
    searchDir = resolved;
  } else {
    throw FilesystemAccessFailure(
      path: resolved,
      message: 'Path is not a file or directory: $resolved',
    );
  }

  // Walk upward looking for pubspec.yaml
  String current = searchDir;
  while (true) {
    final pubspecPath = p.join(current, 'pubspec.yaml');
    if (await File(pubspecPath).exists()) {
      _log.fine('Found project root: $current');
      return current;
    }

    final parent = p.dirname(current);
    if (parent == current) {
      // Reached filesystem root without finding pubspec.yaml
      throw ProjectNotFound(
        path: resolved,
        message:
            'No pubspec.yaml found in "$resolved" or any parent directory.',
      );
    }
    current = parent;
  }
}
