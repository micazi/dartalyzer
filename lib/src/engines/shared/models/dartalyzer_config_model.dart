import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../helpers/file_policy_helper.dart';
import '../helpers/generated_file_classifier_helper.dart';
import 'dartalyzer_exception_model.dart';

/// Dartalyzer project configuration model for `.dartalyzer/config.json`.
///
/// Encapsulates all configurable settings for indexing, filesystem watching,
/// file inclusion policies, and documentation generation.
final class DartalyzerConfig {
  /// Default configuration file path relative to project root.
  static const String relativeConfigPath = '.dartalyzer/config.json';

  /// Whether to include generated Dart files in semantic analysis and indexing.
  final bool includeGenerated;

  /// Additional directory names to exclude from traversal and indexing.
  final List<String> excludeDirectories;

  /// Additional filename suffixes to classify as generated Dart files.
  final List<String> generatedSuffixes;

  /// Filesystem watcher debounce duration in milliseconds.
  final int debounceMilliseconds;

  /// Whether to automatically generate human-readable documentation under `.dartalyzer/docs/`.
  final bool generateDocumentation;

  /// Creates a [DartalyzerConfig] with defaults.
  const DartalyzerConfig({
    this.includeGenerated = false,
    this.excludeDirectories = const [],
    this.generatedSuffixes = const [],
    this.debounceMilliseconds = 250,
    this.generateDocumentation = true,
  });

  /// Sensible defaults for any Dart or Flutter project.
  static const DartalyzerConfig defaults = DartalyzerConfig();

  /// Validates configuration values and throws [InvalidConfigurationException]
  /// if any parameters violate operational constraints.
  void validate({String configPath = relativeConfigPath}) {
    if (debounceMilliseconds <= 0) {
      throw InvalidConfigurationException(
        path: configPath,
        message:
            'Invalid debounceMilliseconds: $debounceMilliseconds. Must be positive (> 0).',
      );
    }
  }

  /// Converts this configuration to a JSON map.
  Map<String, dynamic> toJson() {
    return {
      'includeGenerated': includeGenerated,
      'excludeDirectories': excludeDirectories,
      'generatedSuffixes': generatedSuffixes,
      'debounceMilliseconds': debounceMilliseconds,
      'generateDocumentation': generateDocumentation,
    };
  }

  /// Deserializes a [DartalyzerConfig] from [json], applying sensible defaults
  /// for missing optional fields and validating values.
  factory DartalyzerConfig.fromJson(
    Map<String, dynamic> json, {
    String configPath = relativeConfigPath,
  }) {
    final rawInclude = json['includeGenerated'];
    final includeGenerated = rawInclude is bool ? rawInclude : false;

    final rawExcludes = json['excludeDirectories'];
    final excludeDirectories = rawExcludes is List
        ? rawExcludes
              .map((e) => e.toString().trim())
              .where((e) => e.isNotEmpty)
              .toList()
        : const <String>[];

    final rawSuffixes = json['generatedSuffixes'];
    final generatedSuffixes = rawSuffixes is List
        ? rawSuffixes
              .map((e) => e.toString().trim())
              .where((e) => e.isNotEmpty)
              .toList()
        : const <String>[];

    final rawDebounce = json['debounceMilliseconds'];
    final debounceMilliseconds = rawDebounce is int ? rawDebounce : 250;

    final rawDocs = json['generateDocumentation'];
    final generateDocumentation = rawDocs is bool ? rawDocs : true;

    final config = DartalyzerConfig(
      includeGenerated: includeGenerated,
      excludeDirectories: excludeDirectories,
      generatedSuffixes: generatedSuffixes,
      debounceMilliseconds: debounceMilliseconds,
      generateDocumentation: generateDocumentation,
    );

    config.validate(configPath: configPath);
    return config;
  }

  /// Creates a [ProjectFilePolicy] configured with exclusions from this config.
  ProjectFilePolicy toFilePolicy() {
    return DefaultFilePolicy(additionalExclusions: excludeDirectories.toSet());
  }

  /// Creates a [GeneratedFileClassifier] configured with extra suffixes from this config.
  GeneratedFileClassifier toGeneratedClassifier() {
    return GeneratedFileClassifier(additionalSuffixes: generatedSuffixes);
  }

  /// Resolves the absolute path to `.dartalyzer/config.json` for [projectRoot].
  static String resolveConfigPath(String projectRoot) {
    return p.normalize(p.join(projectRoot, relativeConfigPath));
  }

  /// Loads configuration from [projectRoot]/.dartalyzer/config.json if it exists,
  /// or returns [defaults] if the file does not exist.
  static DartalyzerConfig loadOrCreate(String projectRoot) {
    final configPath = resolveConfigPath(projectRoot);
    final file = File(configPath);
    if (!file.existsSync()) {
      return defaults;
    }

    try {
      final content = file.readAsStringSync();
      final dynamic decoded = jsonDecode(content);
      if (decoded is! Map<String, dynamic>) {
        throw InvalidConfigurationException(
          path: configPath,
          message: 'Malformed config.json: Root JSON value must be an object.',
        );
      }
      return DartalyzerConfig.fromJson(decoded, configPath: configPath);
    } on FormatException catch (e) {
      throw InvalidConfigurationException(
        path: configPath,
        message: 'Invalid JSON format in config.json: ${e.message}',
        cause: e,
      );
    }
  }

  /// Saves this configuration to [projectRoot]/.dartalyzer/config.json.
  File saveToDirectory(String projectRoot) {
    final configPath = resolveConfigPath(projectRoot);
    final file = File(configPath);
    if (!file.parent.existsSync()) {
      file.parent.createSync(recursive: true);
    }
    const encoder = JsonEncoder.withIndent('  ');
    file.writeAsStringSync('${encoder.convert(toJson())}\n');
    return file;
  }
}
