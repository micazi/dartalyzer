import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import '../enums/dependency_scope_enum.dart';
import '../enums/dependency_source_enum.dart';
import '../models/dart_dependency_model.dart';

final _log = Logger('dartalyzer.dependencies');

/// Parses dependencies from pubspec.yaml at [projectRoot].
///
/// Returns all declared dependencies across all three scopes:
/// `dependencies`, `dev_dependencies`, and `dependency_overrides`.
Future<List<DartDependency>> parseDependencies(String projectRoot) async {
  final pubspecPath = p.join(projectRoot, 'pubspec.yaml');
  final content = await File(pubspecPath).readAsString();
  final yaml = loadYaml(content) as YamlMap;

  final results = <DartDependency>[];

  _parseDependencySection(
    yaml['dependencies'],
    DependencyScope.dependency,
    projectRoot,
    results,
  );

  _parseDependencySection(
    yaml['dev_dependencies'],
    DependencyScope.devDependency,
    projectRoot,
    results,
  );

  _parseDependencySection(
    yaml['dependency_overrides'],
    DependencyScope.override,
    projectRoot,
    results,
  );

  _log.fine('Parsed ${results.length} dependencies from $pubspecPath');
  return results;
}

void _parseDependencySection(
  Object? section,
  DependencyScope scope,
  String projectRoot,
  List<DartDependency> results,
) {
  if (section is! YamlMap) return;

  for (final entry in section.entries) {
    final name = entry.key.toString();
    final value = entry.value;

    final dep = _parseSingleDependency(name, value, scope, projectRoot);
    if (dep != null) {
      results.add(dep);
    }
  }
}

DartDependency? _parseSingleDependency(
  String name,
  Object? value,
  DependencyScope scope,
  String projectRoot,
) {
  // Simple hosted dependency: `auto_route: ^11.2.0`
  if (value == null || value is String) {
    return DartDependency(
      name: name,
      scope: scope,
      source: DependencySource.hosted,
      versionConstraint: value?.toString(),
    );
  }

  if (value is! YamlMap) {
    _log.warning(
      'Unexpected dependency value type for "$name": '
      '${value.runtimeType}',
    );
    return null;
  }

  // SDK dependency: `flutter: { sdk: flutter }`
  if (value.containsKey('sdk')) {
    return DartDependency(
      name: name,
      scope: scope,
      source: DependencySource.sdk,
      sdkName: value['sdk']?.toString(),
    );
  }

  // Path dependency: `shared_package: { path: ../shared_package }`
  if (value.containsKey('path')) {
    final declaredPath = value['path'].toString();
    final resolvedPath = p.normalize(p.join(projectRoot, declaredPath));
    return DartDependency(
      name: name,
      scope: scope,
      source: DependencySource.path,
      declaredPath: declaredPath,
      resolvedPath: resolvedPath,
    );
  }

  // Git dependency
  if (value.containsKey('git')) {
    final gitValue = value['git'];
    String? gitUrl;
    String? gitRef;
    String? gitPath;

    if (gitValue is String) {
      gitUrl = gitValue;
    } else if (gitValue is YamlMap) {
      gitUrl = gitValue['url']?.toString();
      gitRef = gitValue['ref']?.toString();
      gitPath = gitValue['path']?.toString();
    }

    return DartDependency(
      name: name,
      scope: scope,
      source: DependencySource.git,
      gitUrl: gitUrl,
      gitRef: gitRef,
      gitPath: gitPath,
    );
  }

  // Hosted with explicit version: `auto_route: { version: ^11.2.0 }`
  // or hosted with hosted map: `foo: { hosted: ..., version: ... }`
  if (value.containsKey('version') || value.containsKey('hosted')) {
    return DartDependency(
      name: name,
      scope: scope,
      source: DependencySource.hosted,
      versionConstraint: value['version']?.toString(),
    );
  }

  // Fallback: treat as hosted with no constraint
  _log.warning(
    'Could not determine source type for dependency "$name", '
    'treating as hosted.',
  );
  return DartDependency(
    name: name,
    scope: scope,
    source: DependencySource.hosted,
  );
}
