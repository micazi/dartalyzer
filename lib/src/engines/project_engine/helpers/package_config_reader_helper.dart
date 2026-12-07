import 'dart:io';

import 'package:logging/logging.dart';
import 'package:package_config/package_config.dart' as pkg;
import 'package:path/path.dart' as p;

import '../../shared/models/dartalyzer_exception_model.dart';
import '../models/local_package_info_model.dart';

final _log = Logger('dartalyzer.package_config');

/// Reads the Dart package configuration for the project at [projectRoot].
///
/// Uses the official `package_config` package to read
/// `.dart_tool/package_config.json`.
///
/// Returns a map of package name → [LocalPackageInfo] for all packages
/// known to the resolver.
///
/// Returns `null` if the package config file doesn't exist (e.g. before
/// `pub get` has been run).
///
/// Throws [PackageConfigurationInvalid] if the file exists but cannot be
/// parsed.
Future<Map<String, LocalPackageInfo>?> readPackageConfig(
  String projectRoot,
) async {
  final configDir = Directory(p.join(projectRoot, '.dart_tool'));
  if (!await configDir.exists()) {
    _log.fine('No .dart_tool directory at $projectRoot');
    return null;
  }

  final configFile = File(
    p.join(projectRoot, '.dart_tool', 'package_config.json'),
  );
  if (!await configFile.exists()) {
    _log.fine('No package_config.json found at ${configFile.path}');
    return null;
  }

  _log.fine('Reading package config at: ${configFile.path}');

  final pkg.PackageConfig config;
  try {
    config = await pkg.loadPackageConfig(configFile);
  } catch (e) {
    throw PackageConfigurationInvalid(
      path: configFile.path,
      message: 'Failed to parse .dart_tool/package_config.json.',
      cause: e,
    );
  }

  final result = <String, LocalPackageInfo>{};

  for (final package in config.packages) {
    final rootUri = package.root;
    // package_config returns file:// URIs; convert to filesystem path
    final rootPath = rootUri.toFilePath();

    String? langVersion;
    final lv = package.languageVersion;
    if (lv != null) {
      langVersion = '${lv.major}.${lv.minor}';
    }

    result[package.name] = LocalPackageInfo(
      name: package.name,
      rootPath: p.normalize(rootPath),
      languageVersion: langVersion,
    );
  }

  _log.fine('Read ${result.length} packages from package config.');
  return result;
}
