import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import '../models/resolved_dependency_model.dart';

final _log = Logger('dartalyzer.lockfile');

/// Parses pubspec.lock at [projectRoot] and returns a list of
/// [ResolvedDependency] entries.
///
/// Returns `null` if the lockfile does not exist (which is a legitimate state
/// for new projects before `pub get` has been run).
///
/// Returns an empty list if the lockfile exists but contains no packages.
Future<List<ResolvedDependency>?> parseLockfile(String projectRoot) async {
  final lockfilePath = p.join(projectRoot, 'pubspec.lock');
  final file = File(lockfilePath);

  if (!await file.exists()) {
    _log.fine('No pubspec.lock found at $lockfilePath');
    return null;
  }

  _log.fine('Parsing lockfile at: $lockfilePath');

  final content = await file.readAsString();
  final yaml = loadYaml(content);

  if (yaml is! YamlMap) {
    _log.warning('pubspec.lock does not contain a valid YAML map.');
    return null;
  }

  final packagesSection = yaml['packages'];
  if (packagesSection is! YamlMap) {
    _log.warning('pubspec.lock has no "packages" section.');
    return [];
  }

  final results = <ResolvedDependency>[];

  for (final entry in packagesSection.entries) {
    final name = entry.key.toString();
    final packageData = entry.value;

    if (packageData is! YamlMap) continue;

    final version = packageData['version']?.toString() ?? 'unknown';
    final source = packageData['source']?.toString() ?? 'unknown';
    final dependencyType = packageData['dependency']?.toString() ?? '';

    final isDirect =
        dependencyType == 'direct main' ||
        dependencyType == 'direct dev' ||
        dependencyType == 'direct overridden';

    final descriptionRaw = packageData['description'];
    final description = <String, dynamic>{};
    if (descriptionRaw is YamlMap) {
      for (final e in descriptionRaw.entries) {
        description[e.key.toString()] = e.value;
      }
    } else if (descriptionRaw != null) {
      description['value'] = descriptionRaw.toString();
    }

    results.add(
      ResolvedDependency(
        name: name,
        version: version,
        source: source,
        description: description,
        isDirect: isDirect,
      ),
    );
  }

  _log.fine('Parsed ${results.length} resolved dependencies from lockfile.');
  return results;
}
