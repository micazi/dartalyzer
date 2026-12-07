import 'dart:io';

import 'package:darted_cli/darted_cli.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

/// Utilities and helper methods for CLI argument/flag processing and runtime context.
abstract final class CliContext {
  static bool _loggingConfigured = false;

  /// Extracts and canonicalizes the project root directory from [arguments].
  static String parsePath(
    Map<String, dynamic>? arguments, {
    String defaultPath = '.',
  }) {
    final raw = arguments?['path'];
    final pathStr = (raw is String && raw.trim().isNotEmpty)
        ? raw.trim()
        : defaultPath;
    return p.normalize(p.absolute(pathStr));
  }

  /// Determines whether machine-readable JSON output was requested.
  static bool parseJson(Map<String, bool>? flags) {
    return flags?['json'] ?? false;
  }

  /// Determines whether verbose logging output was requested.
  static bool parseVerbose(Map<String, bool>? flags) {
    return flags?['verbose'] ?? false;
  }

  /// Configures package:logging handlers and root severity based on [verbose].
  static void setupLogging({required bool verbose}) {
    if (_loggingConfigured) {
      Logger.root.level = verbose ? Level.ALL : Level.WARNING;
      return;
    }

    _loggingConfigured = true;
    Logger.root.level = verbose ? Level.ALL : Level.WARNING;
    Logger.root.onRecord.listen((record) {
      if (record.level >= Level.WARNING || verbose) {
        stderr.writeln(
          '[${record.level.name.padRight(7)}] '
          '${record.loggerName}: ${record.message}',
        );
        if (record.error != null) {
          stderr.writeln('  Error: ${record.error}');
        }
      }
    });
  }

  /// Resets logging configuration state (primarily for test isolation).
  static void resetLogging() {
    _loggingConfigured = false;
    Logger.root.clearListeners();
  }

  /// Standard reusable `path` argument.
  static DartedArgument pathArgument({
    bool isMainReq = false,
    String defaultValue = '.',
  }) {
    return DartedArgument(
      name: 'path',
      abbreviation: 'p',
      defaultValue: defaultValue,
      isMainReq: isMainReq,
    );
  }

  /// Standard reusable `--json` flag.
  static DartedFlag jsonFlag() {
    return DartedFlag(
      name: 'json',
      abbreviation: 'j',
      description: 'Outputs strictly valid JSON',
      canBeNegated: false,
      appliedByDefault: false,
    );
  }

  /// Standard reusable `--verbose` flag.
  static DartedFlag verboseFlag() {
    return DartedFlag(
      name: 'verbose',
      abbreviation: 'ver',
      canBeNegated: false,
      appliedByDefault: false,
      description: 'Enables verbose logging',
    );
  }
}
