import 'dart:io';

import 'package:path/path.dart' as p;

import '../enums/processing_status_enum.dart';
import 'dartalyzer_config_model.dart';
import 'index_status_model.dart';

/// Comprehensive operational status of a Dartalyzer-coordinated project.
final class DartalyzerStatus {
  /// Absolute path to the project root.
  final String projectPath;

  /// Name of the project.
  final String projectName;

  /// Whether `.dartalyzer/config.json` is present.
  final bool isInitialized;

  /// Active project configuration.
  final DartalyzerConfig config;

  /// Health and statistics of the persistent SQLite index.
  final IndexStatus indexStatus;

  /// Whether generated documentation exists under `.dartalyzer/docs/`.
  final bool hasDocumentation;

  /// Whether the persistent index file currently exists on disk.
  bool get hasIndex => indexStatus.exists;

  /// Whether the index is in a ready, queryable state.
  bool get isReady =>
      indexStatus.exists && indexStatus.status == ProcessingStatus.ready;

  const DartalyzerStatus({
    required this.projectPath,
    required this.projectName,
    required this.isInitialized,
    required this.config,
    required this.indexStatus,
    required this.hasDocumentation,
  });

  /// Factory inspecting the disk state of [projectRoot] and [indexStatus].
  factory DartalyzerStatus.inspect({
    required String projectRoot,
    required String projectName,
    required DartalyzerConfig config,
    required IndexStatus indexStatus,
  }) {
    final configFile = File(DartalyzerConfig.resolveConfigPath(projectRoot));
    final docsDir = Directory(p.join(projectRoot, '.dartalyzer', 'docs'));

    return DartalyzerStatus(
      projectPath: projectRoot,
      projectName: projectName,
      isInitialized: configFile.existsSync(),
      config: config,
      indexStatus: indexStatus,
      hasDocumentation: docsDir.existsSync(),
    );
  }

  /// Converts this status model into a JSON-serializable map.
  Map<String, dynamic> toJson() => {
    'project_path': projectPath,
    'project_name': projectName,
    'is_initialized': isInitialized,
    'config': config.toJson(),
    'index_status': indexStatus.toJson(),
    'has_documentation': hasDocumentation,
  };

  @override
  String toString() {
    final init = isInitialized ? 'Initialized' : 'Uninitialized';
    final idx = hasIndex
        ? 'Index(Gen ${indexStatus.generationId}, ${indexStatus.freshness.name})'
        : 'No Index';
    return 'DartalyzerStatus($projectName, $init, $idx, Docs: $hasDocumentation)';
  }
}
