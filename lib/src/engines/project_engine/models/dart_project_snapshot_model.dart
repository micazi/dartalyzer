import '../../shared/enums/completeness_enum.dart';
import '../../shared/enums/dart_project_type_enum.dart';
import '../../shared/enums/freshness_enum.dart';
import '../../shared/helpers/file_fingerprint_helper.dart';
import '../../shared/models/snapshot_metadata_model.dart';
import 'project_structure_model.dart';
import '../enums/dependency_scope_enum.dart';
import 'dart_dependency_model.dart';
import 'dart_package_manifest_model.dart';
import 'dart_source_root_model.dart';
import 'dart_workspace_model.dart';
import 'project_source_file_model.dart';
import 'resolved_dependency_model.dart';

/// An immutable snapshot of a discovered Dart/Flutter project's state.
///
/// Represents what currently exists on disk at the time of discovery.
/// This distinction from stable project identity enables Engine 6 to later
/// diff snapshots for incremental/reactive behavior.
final class DartalyzerProjectSnapshot {
  /// The absolute path to the project root directory.
  final String rootPath;

  /// The parsed package manifest (pubspec.yaml).
  final DartPackageManifest manifest;

  /// The detected project type (Dart or Flutter).
  DartProjectType get projectType => manifest.projectType;

  /// All declared dependencies (regular, dev, and overrides).
  final List<DartDependency> dependencies;

  /// Dependencies resolved from pubspec.lock, if available.
  final List<ResolvedDependency>? resolvedDependencies;

  /// Discovered source roots (only those that exist on disk).
  final List<DartSourceRoot> sourceRoots;

  /// All discovered Dart source files.
  final List<ProjectSourceFile> sourceFiles;

  /// The discovered project structure tree.
  final ProjectStructure structure;

  /// The workspace this project belongs to, if any.
  final DartWorkspace? workspace;

  /// When this snapshot was created.
  final DateTime createdAt;

  /// Provenance, freshness, and completeness metadata.
  final SnapshotMetadata metadata;

  DartalyzerProjectSnapshot({
    required this.rootPath,
    required this.manifest,
    required this.dependencies,
    this.resolvedDependencies,
    required this.sourceRoots,
    required this.sourceFiles,
    ProjectStructure? structure,
    this.workspace,
    DateTime? createdAt,
    SnapshotMetadata? metadata,
    String? inputFingerprint,
  }) : structure = structure ?? ProjectStructure.empty(root: '.'),
       createdAt = createdAt ?? DateTime.now(),
       metadata =
           metadata ??
           SnapshotMetadata.ready(
             generationId:
                 'proj_${(createdAt ?? DateTime.now()).microsecondsSinceEpoch}',
             inputFingerprint:
                 inputFingerprint ??
                 FileFingerprintHelper.computeProjectFingerprint(
                   projectRoot: rootPath,
                   sourceFiles: sourceFiles,
                 ),
             freshness: Freshness.current,
             completeness: Completeness.complete,
             timestamp: createdAt ?? DateTime.now(),
           );

  /// Convenience accessor for snapshot freshness.
  Freshness get freshness => metadata.freshness;

  /// Convenience accessor for snapshot completeness.
  Completeness get completeness => metadata.completeness;

  /// Convenience accessor for snapshot generation ID.
  String get generationId => metadata.generationId;

  /// The project name from the manifest.
  String get name => manifest.name;

  /// Convenience: only regular (non-dev, non-override) dependencies.
  List<DartDependency> get mainDependencies => dependencies
      .where((d) => d.scope == DependencyScope.dependency)
      .toList(growable: false);

  /// Convenience: only dev dependencies.
  List<DartDependency> get devDependencies => dependencies
      .where((d) => d.scope == DependencyScope.devDependency)
      .toList(growable: false);

  /// Convenience: only dependency overrides.
  List<DartDependency> get dependencyOverrides => dependencies
      .where((d) => d.scope == DependencyScope.override)
      .toList(growable: false);

  /// Convenience: only path/local dependencies.
  List<DartDependency> get localDependencies =>
      dependencies.where((d) => d.isPath).toList(growable: false);

  /// The total number of discovered source files.
  int get sourceFileCount => sourceFiles.length;

  /// The number of generated files among the discovered sources.
  int get generatedFileCount => sourceFiles.where((f) => f.isGenerated).length;

  @override
  String toString() =>
      'DartProjectSnapshot($name, $projectType, '
      '$sourceFileCount files, ${dependencies.length} deps)';
}
