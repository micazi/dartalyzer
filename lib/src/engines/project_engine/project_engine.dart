import 'package:logging/logging.dart';

import '../shared/enums/dart_project_type_enum.dart';
import '../shared/helpers/file_policy_helper.dart';
import '../shared/helpers/generated_file_classifier_helper.dart';
import '../shared/models/dartalyzer_exception_model.dart';
import 'helpers/dependency_parser_helper.dart';
import 'helpers/lockfile_parser_helper.dart';
import 'helpers/manifest_parser_helper.dart';
import 'helpers/package_config_reader_helper.dart';
import 'helpers/project_root_resolver_helper.dart';
import 'helpers/project_structure_discovery_helper.dart';
import 'helpers/source_file_discovery_helper.dart';
import 'helpers/workspace_discovery_helper.dart';
import 'models/dart_dependency_model.dart';
import 'models/dart_package_manifest_model.dart';
import 'models/dart_project_snapshot_model.dart';
import 'models/dart_source_root_model.dart';
import 'models/dart_workspace_model.dart';
import 'models/project_source_file_model.dart';
import 'models/project_structure_model.dart';
import 'models/resolved_dependency_model.dart';

final _log = Logger('dartalyzer');

/// The primary entry point for Dartalyzer's Project Engine.
///
/// Given a filesystem path, discovers and models the Dart/Flutter project
/// found there. Produces a [DartalyzerProjectSnapshot] containing all project
/// metadata required for Engine 2 to begin analysis.
///
/// ```dart
/// final project = await DartalyzerProject.open('.');
///
/// print(project.name);          // 'capteo'
/// print(project.projectType);   // DartProjectType.flutter
/// print(project.rootPath);      // '/projects/capteo'
///
/// for (final dep in project.dependencies) {
///   print(dep);
/// }
/// ```
///
/// The API delegates to internal discovery/parsing modules but hides
/// those details from consumers.
final class DartalyzerProject {
  /// The assembled snapshot of the discovered project.
  final DartalyzerProjectSnapshot snapshot;

  DartalyzerProject._(this.snapshot);

  // ─── Convenience accessors ─────────────────────────────────────────

  /// The project name from pubspec.yaml.
  String get name => snapshot.name;

  /// Whether this is a Dart or Flutter project.
  DartProjectType get projectType => snapshot.projectType;

  /// The absolute path to the project root.
  String get rootPath => snapshot.rootPath;

  /// The parsed package manifest.
  DartPackageManifest get manifest => snapshot.manifest;

  /// All declared dependencies.
  List<DartDependency> get dependencies => snapshot.dependencies;

  /// Dependencies resolved from pubspec.lock (null if lockfile absent).
  List<ResolvedDependency>? get resolvedDependencies =>
      snapshot.resolvedDependencies;

  /// The discovered source roots.
  List<DartSourceRoot> get sourceRoots => snapshot.sourceRoots;

  /// All discovered source files.
  List<ProjectSourceFile> get sourceFiles => snapshot.sourceFiles;

  /// The discovered project structure tree.
  ProjectStructure get structure => snapshot.structure;

  /// The workspace, if this project is part of one.
  DartWorkspace? get workspace => snapshot.workspace;

  // ─── Factory ───────────────────────────────────────────────────────

  /// Opens a Dart/Flutter project by discovering and resolving it from
  /// [path].
  ///
  /// [path] can point to a project root, or anywhere inside a project —
  /// the root will be resolved by walking upward to find `pubspec.yaml`.
  ///
  /// [policy] controls which files/directories are included in discovery.
  /// Defaults to [DefaultFilePolicy].
  ///
  /// [classifier] determines which files are classified as generated.
  /// Defaults to [GeneratedFileClassifier.defaults].
  ///
  /// Throws [DartalyzerException] subtypes on failure — see the errors
  /// module for the complete failure taxonomy.
  static Future<DartalyzerProject> open(
    String path, {
    ProjectFilePolicy? policy,
    GeneratedFileClassifier? classifier,
  }) async {
    final effectivePolicy = policy ?? const DefaultFilePolicy();
    final effectiveClassifier =
        classifier ?? const GeneratedFileClassifier.defaults();

    _log.info('Opening project from: $path');

    // Step B: Resolve project root
    final rootPath = await resolveProjectRoot(path);
    _log.info('Resolved project root: $rootPath');

    // Step C: Parse manifest (pubspec.yaml)
    final manifest = await parseManifest(rootPath);
    _log.info('Parsed manifest: ${manifest.name} (${manifest.projectType})');

    // Step D: Parse dependencies + lockfile
    final dependencies = await parseDependencies(rootPath);
    _log.info('Parsed ${dependencies.length} dependencies');

    final resolvedDependencies = await parseLockfile(rootPath);
    if (resolvedDependencies != null) {
      _log.info('Parsed ${resolvedDependencies.length} resolved dependencies');
    } else {
      _log.info('No lockfile found');
    }

    // Step E: Package configuration
    final packageConfig = await readPackageConfig(rootPath);
    if (packageConfig != null) {
      _log.info('Read ${packageConfig.length} packages from package config');

      // Enrich path dependencies with resolved paths from package config
      for (var i = 0; i < dependencies.length; i++) {
        final dep = dependencies[i];
        if (dep.isPath) {
          final pkgInfo = packageConfig[dep.name];
          if (pkgInfo != null && dep.resolvedPath == null) {
            dependencies[i] = DartDependency(
              name: dep.name,
              scope: dep.scope,
              source: dep.source,
              versionConstraint: dep.versionConstraint,
              declaredPath: dep.declaredPath,
              resolvedPath: pkgInfo.rootPath,
              gitUrl: dep.gitUrl,
              gitRef: dep.gitRef,
              gitPath: dep.gitPath,
              sdkName: dep.sdkName,
            );
          }
        }
      }
    }

    // Step F: Discover source roots and files
    final sourceRoots = await discoverSourceRoots(rootPath);
    _log.info('Discovered ${sourceRoots.length} source roots');

    final sourceFiles = await discoverSourceFiles(
      projectRoot: rootPath,
      sourceRoots: sourceRoots,
      policy: effectivePolicy,
      classifier: effectiveClassifier,
    );
    _log.info('Discovered ${sourceFiles.length} source files');

    // Step G: Discover project structure
    final structure = await discoverProjectStructure(
      projectRoot: rootPath,
      policy: effectivePolicy,
      classifier: effectiveClassifier,
      sourceRoots: sourceRoots,
    );
    _log.info(
      'Discovered project structure with '
      '${structure.entries.length} top-level entries',
    );

    // Step H: Workspace discovery
    final workspace = await discoverWorkspace(rootPath);
    if (workspace != null) {
      _log.info(
        'Discovered workspace at ${workspace.rootPath} '
        'with ${workspace.members.length} members',
      );
    }

    // Step I: Assemble snapshot
    final snapshot = DartalyzerProjectSnapshot(
      rootPath: rootPath,
      manifest: manifest,
      dependencies: dependencies,
      resolvedDependencies: resolvedDependencies,
      sourceRoots: sourceRoots,
      sourceFiles: sourceFiles,
      structure: structure,
      workspace: workspace,
    );

    _log.info('Project snapshot assembled: $snapshot');
    return DartalyzerProject._(snapshot);
  }

  @override
  String toString() => 'DartalyzerProject($name, $projectType, $rootPath)';
}

/// Architectural alias for [DartalyzerProject] representing Engine 1.
typedef ProjectEngine = DartalyzerProject;
