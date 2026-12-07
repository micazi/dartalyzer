import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import '../../shared/models/dartalyzer_exception_model.dart';
import '../models/dart_package_manifest_model.dart';
import '../models/sdk_constraint_model.dart';

final _log = Logger('dartalyzer.manifest');

/// Parses the pubspec.yaml at the given [projectRoot] and returns a
/// Dartalyzer-owned [DartPackageManifest].
///
/// Throws [InvalidPubspec] if the file is missing, malformed, or lacks
/// required fields.
Future<DartPackageManifest> parseManifest(String projectRoot) async {
  final pubspecPath = p.join(projectRoot, 'pubspec.yaml');
  final file = File(pubspecPath);

  if (!await file.exists()) {
    throw InvalidPubspec(
      path: pubspecPath,
      message: 'pubspec.yaml not found at: $pubspecPath',
    );
  }

  _log.fine('Parsing pubspec at: $pubspecPath');

  final String content;
  try {
    content = await file.readAsString();
  } on FileSystemException catch (e) {
    throw FilesystemAccessFailure(
      path: pubspecPath,
      message: 'Failed to read pubspec.yaml.',
      cause: e,
    );
  }

  final Object? yaml;
  try {
    yaml = loadYaml(content);
  } catch (e) {
    throw InvalidPubspec(
      path: pubspecPath,
      message: 'Failed to parse YAML in pubspec.yaml.',
      cause: e,
    );
  }

  if (yaml is! YamlMap) {
    throw InvalidPubspec(
      path: pubspecPath,
      message: 'pubspec.yaml does not contain a valid YAML map.',
    );
  }

  final name = yaml['name'];
  if (name is! String || name.isEmpty) {
    throw InvalidPubspec(
      path: pubspecPath,
      message: 'pubspec.yaml is missing a valid "name" field.',
    );
  }

  // Parse environment constraints
  final environment = yaml['environment'];
  SdkConstraint? dartSdk;
  SdkConstraint? flutterSdk;

  if (environment is YamlMap) {
    dartSdk = SdkConstraint.tryParse(environment['sdk']?.toString());
    flutterSdk = SdkConstraint.tryParse(environment['flutter']?.toString());
  }

  // Check if Flutter is referenced as a dependency (alternative Flutter
  // detection for projects that don't declare a flutter environment constraint
  // but depend on the flutter SDK).
  if (flutterSdk == null) {
    final deps = yaml['dependencies'];
    if (deps is YamlMap) {
      final flutterDep = deps['flutter'];
      if (flutterDep is YamlMap && flutterDep['sdk'] == 'flutter') {
        // Flutter project detected via SDK dependency.
        // We don't have a constraint string, but we know it's Flutter.
        flutterSdk = SdkConstraint.tryParse(
          environment is YamlMap ? environment['flutter']?.toString() : null,
        );
        // If still null, create a synthetic marker — we detected Flutter via
        // the `flutter: sdk: flutter` dependency.
        flutterSdk ??= SdkConstraint.tryParse('any');
      }
    }
  }

  // Workspace fields
  final resolution = yaml['resolution']?.toString();
  final isWorkspaceMember = resolution == 'workspace';

  final workspaceRaw = yaml['workspace'];
  List<String>? workspacePackages;
  if (workspaceRaw is YamlList) {
    workspacePackages = workspaceRaw
        .map((e) => e.toString())
        .toList(growable: false);
  }

  _log.fine('Parsed manifest: $name (dart: $dartSdk, flutter: $flutterSdk)');

  return DartPackageManifest(
    name: name,
    description: yaml['description']?.toString(),
    version: yaml['version']?.toString(),
    publishTo: yaml['publish_to']?.toString(),
    dartSdkConstraint: dartSdk,
    flutterSdkConstraint: flutterSdk,
    isWorkspaceMember: isWorkspaceMember,
    workspacePackages: workspacePackages,
  );
}
