import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../engines/project_engine/enums/source_root_kind_enum.dart';
import '../../../engines/project_engine/models/dart_dependency_model.dart';
import '../../../engines/project_engine/models/dart_project_snapshot_model.dart';
import '../../../engines/project_engine/models/project_structure_model.dart';
import '../../../engines/project_engine/models/resolved_dependency_model.dart';
import '../../../engines/shared/enums/dart_project_type_enum.dart';

/// The canonical structured representation of a project's context.
///
/// Serves as the single source of truth for both `manifest.json` and all
/// generated Engine 1 Markdown documents (`README.md`, `project.md`,
/// `structure.md`, `dependencies.md`).
final class ProjectContextManifest {
  /// The Dartalyzer context schema version.
  final int schemaVersion;

  /// Discovered project identity, environment, and tooling metadata.
  final ProjectMetadataContext project;

  /// The structured filesystem hierarchy.
  final ProjectStructure structure;

  /// Declared and resolved dependencies across all scopes.
  final ProjectDependenciesContext dependencies;

  /// Absolute project root path used internally for relative path calculations.
  /// Not serialized to manifest.json.
  final String projectRoot;

  const ProjectContextManifest({
    this.schemaVersion = 1,
    required this.project,
    required this.structure,
    required this.dependencies,
    this.projectRoot = '.',
  });

  /// Assembles a [ProjectContextManifest] from an existing [DartalyzerProjectSnapshot].
  factory ProjectContextManifest.fromSnapshot(
    DartalyzerProjectSnapshot snapshot,
  ) {
    final rootPath = snapshot.rootPath;

    // Check package_config.json availability
    final packageConfigFile = File(
      p.join(rootPath, '.dart_tool', 'package_config.json'),
    );
    final hasPackageConfig = packageConfigFile.existsSync();

    final hasLockfile = snapshot.resolvedDependencies != null;
    final isFlutter = snapshot.projectType == DartProjectType.flutter;

    // Package kind classification
    final String packageKind;
    if (isFlutter) {
      final hasMain = snapshot.sourceFiles.any(
        (f) => f.relativePath == p.join('lib', 'main.dart'),
      );
      packageKind = (snapshot.manifest.isPrivate || hasMain)
          ? 'Flutter application'
          : 'Flutter package';
    } else {
      final hasBin = snapshot.sourceRoots.any(
        (r) => r.kind == SourceRootKind.executable,
      );
      packageKind = (hasBin || snapshot.manifest.isPrivate)
          ? 'Dart application'
          : 'Dart package';
    }

    // Workspace role
    final String workspaceRole;
    if (snapshot.manifest.isWorkspaceRoot) {
      workspaceRole = 'root';
    } else if (snapshot.manifest.isWorkspaceMember) {
      workspaceRole = 'member';
    } else {
      workspaceRole = 'standalone';
    }

    String? workspaceRootPath;
    if (snapshot.workspace != null && snapshot.manifest.isWorkspaceMember) {
      workspaceRootPath = p.relative(
        snapshot.workspace!.rootPath,
        from: rootPath,
      );
    }

    // Environment constraints
    final environment = <String, String>{};
    if (snapshot.manifest.dartSdkConstraint != null) {
      environment['dart'] = snapshot.manifest.dartSdkConstraint!.raw;
    }
    if (snapshot.manifest.flutterSdkConstraint != null) {
      environment['flutter'] = snapshot.manifest.flutterSdkConstraint!.raw;
    }

    final metadata = ProjectMetadataContext(
      name: snapshot.name,
      description: snapshot.manifest.description,
      version: snapshot.manifest.version,
      type: snapshot.projectType.name,
      publishTo: snapshot.manifest.publishTo,
      root: '.',
      environment: environment,
      classification: ProjectClassificationContext(
        packageKind: packageKind,
        isFlutter: isFlutter,
        isWorkspaceRoot: snapshot.manifest.isWorkspaceRoot,
        isWorkspaceMember: snapshot.manifest.isWorkspaceMember,
        isPrivate: snapshot.manifest.isPrivate,
        hasLockfile: hasLockfile,
        hasPackageConfig: hasPackageConfig,
      ),
      tooling: ProjectToolingContext(
        hasPubspecYaml: true,
        hasPubspecLock: hasLockfile,
        hasPackageConfig: hasPackageConfig,
        resolutionStatus: hasLockfile ? 'resolved' : 'unresolved',
        workspaceRole: workspaceRole,
        workspaceMemberCount: snapshot.workspace?.members.length,
        workspaceRootPath: workspaceRootPath,
      ),
    );

    // Build resolved dependency lookup map
    final resolvedMap = <String, ResolvedDependency>{};
    if (snapshot.resolvedDependencies != null) {
      for (final res in snapshot.resolvedDependencies!) {
        resolvedMap[res.name] = res;
      }
    }

    DependencyContextEntry buildEntry(DartDependency dep) {
      final res = resolvedMap[dep.name];

      String? resolvedVersion;
      if (res != null && res.version != 'unknown') {
        resolvedVersion = res.version;
      } else if (dep.isSdk) {
        resolvedVersion = 'SDK';
      } else if (dep.isPath && dep.resolvedPath != null) {
        resolvedVersion = res?.version ?? 'local';
      }

      String? portableResolvedPath = dep.resolvedPath;
      if (portableResolvedPath != null && p.isAbsolute(portableResolvedPath)) {
        portableResolvedPath = p.relative(portableResolvedPath, from: rootPath);
      }

      return DependencyContextEntry(
        name: dep.name,
        constraint: dep.versionConstraint,
        resolvedVersion: resolvedVersion,
        source: dep.source.name,
        declaredPath: dep.declaredPath,
        resolvedPath: portableResolvedPath,
        gitUrl: dep.gitUrl,
        gitRef: dep.gitRef,
        gitPath: dep.gitPath,
        sdkName: dep.sdkName,
      );
    }

    final runtime = snapshot.mainDependencies.map(buildEntry).toList()
      ..sort((a, b) => a.name.compareTo(b.name));

    final development = snapshot.devDependencies.map(buildEntry).toList()
      ..sort((a, b) => a.name.compareTo(b.name));

    final overrides = snapshot.dependencyOverrides.map(buildEntry).toList()
      ..sort((a, b) => a.name.compareTo(b.name));

    final transitive = <TransitiveDependencyContextEntry>[];
    if (snapshot.resolvedDependencies != null) {
      for (final res in snapshot.resolvedDependencies!) {
        if (!res.isDirect) {
          transitive.add(
            TransitiveDependencyContextEntry(
              name: res.name,
              resolvedVersion: res.version,
              source: res.source,
            ),
          );
        }
      }
      transitive.sort((a, b) => a.name.compareTo(b.name));
    }

    final depsContext = ProjectDependenciesContext(
      runtime: runtime,
      development: development,
      overrides: overrides,
      transitive: transitive,
    );

    return ProjectContextManifest(
      schemaVersion: 1,
      project: metadata,
      structure: snapshot.structure,
      dependencies: depsContext,
      projectRoot: rootPath,
    );
  }

  Map<String, dynamic> toJson() => {
    'schemaVersion': schemaVersion,
    'project': project.toJson(),
    'structure': structure.toJson(),
    'dependencies': dependencies.toJson(),
  };

  factory ProjectContextManifest.fromJson(
    Map<String, dynamic> json, {
    String projectRoot = '.',
  }) {
    return ProjectContextManifest(
      schemaVersion: json['schemaVersion'] as int? ?? 1,
      project: ProjectMetadataContext.fromJson(
        json['project'] as Map<String, dynamic>,
      ),
      structure: ProjectStructure.fromJson(
        json['structure'] as Map<String, dynamic>,
      ),
      dependencies: ProjectDependenciesContext.fromJson(
        json['dependencies'] as Map<String, dynamic>,
      ),
      projectRoot: projectRoot,
    );
  }
}

/// Project-level metadata in the context manifest.
final class ProjectMetadataContext {
  final String name;
  final String? description;
  final String? version;
  final String type;
  final String? publishTo;
  final String root;
  final Map<String, String> environment;
  final ProjectClassificationContext classification;
  final ProjectToolingContext tooling;

  const ProjectMetadataContext({
    required this.name,
    this.description,
    this.version,
    required this.type,
    this.publishTo,
    this.root = '.',
    required this.environment,
    required this.classification,
    required this.tooling,
  });

  Map<String, dynamic> toJson() {
    final map = <String, dynamic>{'name': name};
    if (description != null) map['description'] = description;
    if (version != null) map['version'] = version;
    map['type'] = type;
    if (publishTo != null) map['publishTo'] = publishTo;
    map['root'] = root;
    map['environment'] = environment;
    map['classification'] = classification.toJson();
    map['tooling'] = tooling.toJson();
    return map;
  }

  factory ProjectMetadataContext.fromJson(Map<String, dynamic> json) {
    final envRaw = json['environment'] as Map<String, dynamic>? ?? {};
    final env = envRaw.map((k, v) => MapEntry(k, v.toString()));

    return ProjectMetadataContext(
      name: json['name'] as String,
      description: json['description'] as String?,
      version: json['version'] as String?,
      type: json['type'] as String,
      publishTo: json['publishTo'] as String?,
      root: json['root'] as String? ?? '.',
      environment: env,
      classification: ProjectClassificationContext.fromJson(
        json['classification'] as Map<String, dynamic>,
      ),
      tooling: ProjectToolingContext.fromJson(
        json['tooling'] as Map<String, dynamic>,
      ),
    );
  }
}

/// Deterministic project classification metadata.
final class ProjectClassificationContext {
  final String packageKind;
  final bool isFlutter;
  final bool isWorkspaceRoot;
  final bool isWorkspaceMember;
  final bool isPrivate;
  final bool hasLockfile;
  final bool hasPackageConfig;

  const ProjectClassificationContext({
    required this.packageKind,
    required this.isFlutter,
    required this.isWorkspaceRoot,
    required this.isWorkspaceMember,
    required this.isPrivate,
    required this.hasLockfile,
    required this.hasPackageConfig,
  });

  Map<String, dynamic> toJson() => {
    'packageKind': packageKind,
    'isFlutter': isFlutter,
    'isWorkspaceRoot': isWorkspaceRoot,
    'isWorkspaceMember': isWorkspaceMember,
    'isPrivate': isPrivate,
    'hasLockfile': hasLockfile,
    'hasPackageConfig': hasPackageConfig,
  };

  factory ProjectClassificationContext.fromJson(Map<String, dynamic> json) =>
      ProjectClassificationContext(
        packageKind: json['packageKind'] as String,
        isFlutter: json['isFlutter'] as bool,
        isWorkspaceRoot: json['isWorkspaceRoot'] as bool,
        isWorkspaceMember: json['isWorkspaceMember'] as bool,
        isPrivate: json['isPrivate'] as bool,
        hasLockfile: json['hasLockfile'] as bool,
        hasPackageConfig: json['hasPackageConfig'] as bool,
      );
}

/// Factual tooling and resolution metadata.
final class ProjectToolingContext {
  final bool hasPubspecYaml;
  final bool hasPubspecLock;
  final bool hasPackageConfig;
  final String resolutionStatus;
  final String workspaceRole;
  final int? workspaceMemberCount;
  final String? workspaceRootPath;

  const ProjectToolingContext({
    required this.hasPubspecYaml,
    required this.hasPubspecLock,
    required this.hasPackageConfig,
    required this.resolutionStatus,
    required this.workspaceRole,
    this.workspaceMemberCount,
    this.workspaceRootPath,
  });

  Map<String, dynamic> toJson() {
    final map = <String, dynamic>{
      'hasPubspecYaml': hasPubspecYaml,
      'hasPubspecLock': hasPubspecLock,
      'hasPackageConfig': hasPackageConfig,
      'resolutionStatus': resolutionStatus,
      'workspaceRole': workspaceRole,
    };
    if (workspaceMemberCount != null) {
      map['workspaceMemberCount'] = workspaceMemberCount;
    }
    if (workspaceRootPath != null) {
      map['workspaceRootPath'] = workspaceRootPath;
    }
    return map;
  }

  factory ProjectToolingContext.fromJson(Map<String, dynamic> json) =>
      ProjectToolingContext(
        hasPubspecYaml: json['hasPubspecYaml'] as bool,
        hasPubspecLock: json['hasPubspecLock'] as bool,
        hasPackageConfig: json['hasPackageConfig'] as bool,
        resolutionStatus: json['resolutionStatus'] as String,
        workspaceRole: json['workspaceRole'] as String,
        workspaceMemberCount: json['workspaceMemberCount'] as int?,
        workspaceRootPath: json['workspaceRootPath'] as String?,
      );
}

/// Project dependencies grouped by scope.
final class ProjectDependenciesContext {
  final List<DependencyContextEntry> runtime;
  final List<DependencyContextEntry> development;
  final List<DependencyContextEntry> overrides;
  final List<TransitiveDependencyContextEntry> transitive;

  const ProjectDependenciesContext({
    this.runtime = const [],
    this.development = const [],
    this.overrides = const [],
    this.transitive = const [],
  });

  Map<String, dynamic> toJson() => {
    'runtime': runtime.map((e) => e.toJson()).toList(growable: false),
    'development': development.map((e) => e.toJson()).toList(growable: false),
    'overrides': overrides.map((e) => e.toJson()).toList(growable: false),
    'transitive': transitive.map((e) => e.toJson()).toList(growable: false),
  };

  factory ProjectDependenciesContext.fromJson(Map<String, dynamic> json) {
    List<DependencyContextEntry> parseList(String key) {
      final list = json[key] as List<dynamic>? ?? const [];
      return list
          .map(
            (e) => DependencyContextEntry.fromJson(e as Map<String, dynamic>),
          )
          .toList(growable: false);
    }

    final transList = json['transitive'] as List<dynamic>? ?? const [];
    final transitive = transList
        .map(
          (e) => TransitiveDependencyContextEntry.fromJson(
            e as Map<String, dynamic>,
          ),
        )
        .toList(growable: false);

    return ProjectDependenciesContext(
      runtime: parseList('runtime'),
      development: parseList('development'),
      overrides: parseList('overrides'),
      transitive: transitive,
    );
  }
}

/// A single direct dependency entry in the context manifest.
final class DependencyContextEntry {
  final String name;
  final String? constraint;
  final String? resolvedVersion;
  final String source;
  final String? declaredPath;
  final String? resolvedPath;
  final String? gitUrl;
  final String? gitRef;
  final String? gitPath;
  final String? sdkName;

  const DependencyContextEntry({
    required this.name,
    this.constraint,
    this.resolvedVersion,
    required this.source,
    this.declaredPath,
    this.resolvedPath,
    this.gitUrl,
    this.gitRef,
    this.gitPath,
    this.sdkName,
  });

  Map<String, dynamic> toJson() {
    final map = <String, dynamic>{
      'name': name,
      if (constraint != null) 'constraint': constraint,
      if (resolvedVersion != null) 'resolvedVersion': resolvedVersion,
      'source': source,
    };
    if (declaredPath != null) map['declaredPath'] = declaredPath;
    if (resolvedPath != null) map['resolvedPath'] = resolvedPath;
    if (gitUrl != null) map['gitUrl'] = gitUrl;
    if (gitRef != null) map['gitRef'] = gitRef;
    if (gitPath != null) map['gitPath'] = gitPath;
    if (sdkName != null) map['sdkName'] = sdkName;
    return map;
  }

  factory DependencyContextEntry.fromJson(Map<String, dynamic> json) =>
      DependencyContextEntry(
        name: json['name'] as String,
        constraint: json['constraint'] as String?,
        resolvedVersion: json['resolvedVersion'] as String?,
        source: json['source'] as String,
        declaredPath: json['declaredPath'] as String?,
        resolvedPath: json['resolvedPath'] as String?,
        gitUrl: json['gitUrl'] as String?,
        gitRef: json['gitRef'] as String?,
        gitPath: json['gitPath'] as String?,
        sdkName: json['sdkName'] as String?,
      );

  @override
  String toString() =>
      '$name (constraint: $constraint, resolved: $resolvedVersion, source: $source)';
}

/// A resolved transitive dependency entry.
final class TransitiveDependencyContextEntry {
  final String name;
  final String resolvedVersion;
  final String source;

  const TransitiveDependencyContextEntry({
    required this.name,
    required this.resolvedVersion,
    required this.source,
  });

  Map<String, dynamic> toJson() => {
    'name': name,
    'resolvedVersion': resolvedVersion,
    'source': source,
  };

  factory TransitiveDependencyContextEntry.fromJson(
    Map<String, dynamic> json,
  ) => TransitiveDependencyContextEntry(
    name: json['name'] as String,
    resolvedVersion: json['resolvedVersion'] as String,
    source: json['source'] as String,
  );

  @override
  String toString() => '$name $resolvedVersion ($source)';
}
