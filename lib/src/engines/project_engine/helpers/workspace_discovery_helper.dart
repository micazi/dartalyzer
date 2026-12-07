import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import '../models/dart_workspace_model.dart';

final _log = Logger('dartalyzer.workspace');

/// Attempts to discover a Dart workspace for the given [projectRoot].
///
/// Walks upward from [projectRoot] looking for a pubspec.yaml that declares
/// a `workspace:` field. If [projectRoot]'s own pubspec is a workspace root,
/// uses it directly.
///
/// Returns `null` if the project is not part of any workspace.
Future<DartWorkspace?> discoverWorkspace(String projectRoot) async {
  // First check if this project itself is a workspace root
  final ownPubspec = p.join(projectRoot, 'pubspec.yaml');
  final ownWorkspace = await _tryParseWorkspaceRoot(ownPubspec, projectRoot);
  if (ownWorkspace != null) return ownWorkspace;

  // Walk upward looking for a workspace root
  String current = p.dirname(projectRoot);
  String previous = projectRoot;

  while (current != previous) {
    final pubspecPath = p.join(current, 'pubspec.yaml');
    if (await File(pubspecPath).exists()) {
      final workspace = await _tryParseWorkspaceRoot(pubspecPath, current);
      if (workspace != null) {
        _log.fine('Found workspace root at: $current');
        return workspace;
      }
    }

    previous = current;
    current = p.dirname(current);
  }

  _log.fine('No workspace found for: $projectRoot');
  return null;
}

Future<DartWorkspace?> _tryParseWorkspaceRoot(
  String pubspecPath,
  String rootDir,
) async {
  final file = File(pubspecPath);
  if (!await file.exists()) return null;

  try {
    final content = await file.readAsString();
    final yaml = loadYaml(content);
    if (yaml is! YamlMap) return null;

    final workspaceRaw = yaml['workspace'];
    if (workspaceRaw is! YamlList || workspaceRaw.isEmpty) return null;

    final members = <WorkspaceMember>[];

    for (final memberPath in workspaceRaw) {
      final declared = memberPath.toString();
      final resolved = p.normalize(p.join(rootDir, declared));
      final memberPubspec = p.join(resolved, 'pubspec.yaml');

      String memberName = p.basename(resolved);
      final memberPubspecFile = File(memberPubspec);
      if (await memberPubspecFile.exists()) {
        try {
          final memberYaml = loadYaml(await memberPubspecFile.readAsString());
          if (memberYaml is YamlMap && memberYaml['name'] is String) {
            memberName = memberYaml['name'] as String;
          }
        } catch (_) {
          // Fall back to directory name
        }
      }

      members.add(
        WorkspaceMember(
          name: memberName,
          declaredPath: declared,
          resolvedPath: resolved,
          exists: await Directory(resolved).exists(),
        ),
      );
    }

    return DartWorkspace(rootPath: rootDir, members: members);
  } catch (e) {
    _log.warning('Failed to parse workspace from $pubspecPath: $e');
    return null;
  }
}
