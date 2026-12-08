import 'dart:io';

import 'package:path/path.dart' as p;

import '../../shared/models/dartalyzer_exception_model.dart';

/// Resolves the Dart SDK root directory for `AnalysisContextCollection`.
///
/// When running from an AOT-compiled binary (`dart build cli`), `package:analyzer`'s
/// default `getSdkPath()` falls back to `Platform.resolvedExecutable` ancestors,
/// which do not contain `lib/libraries.json`. [DartSdkLocator] resolves a valid
/// Dart SDK across environment variables, project-local FVM links, executable
/// ancestors, `PATH`, and standard OS/Homebrew locations.
abstract final class DartSdkLocator {
  /// Returns `true` if [dirPath] is a valid Dart SDK root directory.
  static bool isValidSdkDirectory(String dirPath) {
    if (dirPath.trim().isEmpty) return false;
    final dir = Directory(dirPath);
    if (!dir.existsSync()) return false;
    return File(p.join(dirPath, 'lib', 'libraries.json')).existsSync() ||
        File(
          p.join(dirPath, 'lib', '_internal', 'allowed_experiments.json'),
        ).existsSync();
  }

  /// Attempts to locate a valid Dart SDK directory, or returns `null` if none
  /// is found.
  static String? locate({
    String? projectRoot,
    Map<String, String>? environment,
    String? resolvedExecutable,
    bool? isWindows,
    bool includeSystemFallbacks = true,
  }) {
    final env = environment ?? Platform.environment;
    final windows = isWindows ?? Platform.isWindows;
    final exe = resolvedExecutable ?? Platform.resolvedExecutable;

    String? tryCandidate(String? candidate) {
      if (candidate == null || candidate.trim().isEmpty) return null;
      final normalized = p.normalize(candidate.trim());
      if (isValidSdkDirectory(normalized)) {
        try {
          return Directory(normalized).resolveSymbolicLinksSync();
        } catch (_) {
          return normalized;
        }
      }
      return null;
    }

    // 1. Explicit DART_SDK environment variable
    final fromDartSdkEnv = tryCandidate(env['DART_SDK']);
    if (fromDartSdkEnv != null) return fromDartSdkEnv;

    // 2. FLUTTER_ROOT environment variable
    final flutterRoot = env['FLUTTER_ROOT']?.trim();
    if (flutterRoot != null && flutterRoot.isNotEmpty) {
      final fromFlutterRoot = tryCandidate(
        p.join(flutterRoot, 'bin', 'cache', 'dart-sdk'),
      );
      if (fromFlutterRoot != null) return fromFlutterRoot;
    }

    // 3. Project-local FVM symlinks
    if (projectRoot != null && projectRoot.trim().isNotEmpty) {
      final fvmFlutterSdk = tryCandidate(
        p.join(projectRoot, '.fvm', 'flutter_sdk', 'bin', 'cache', 'dart-sdk'),
      );
      if (fvmFlutterSdk != null) return fvmFlutterSdk;

      final fvmDartSdk = tryCandidate(p.join(projectRoot, '.fvm', 'dart_sdk'));
      if (fvmDartSdk != null) return fvmDartSdk;
    }

    // 4. Current executable ancestors/siblings (covers `dart test` / `dart run`)
    if (exe.trim().isNotEmpty) {
      final exeDir = p.dirname(exe);
      final exeCandidates = [
        p.join(exeDir, 'dart-sdk'),
        p.dirname(exeDir),
        exeDir,
        p.join(p.dirname(exeDir), 'cache', 'dart-sdk'),
      ];
      for (final candidate in exeCandidates) {
        final found = tryCandidate(candidate);
        if (found != null) return found;
      }
    }

    // 5. PATH lookup for `dart` / `flutter`
    final rawPath = env['PATH'] ?? env['Path'] ?? '';
    if (rawPath.isNotEmpty) {
      final separator = windows ? ';' : ':';
      final dartNames = windows
          ? const ['dart.exe', 'dart.bat']
          : const ['dart'];
      final flutterNames = windows
          ? const ['flutter.bat', 'flutter.exe']
          : const ['flutter'];

      for (final dirEntry in rawPath.split(separator)) {
        final dir = dirEntry.trim();
        if (dir.isEmpty) continue;

        for (final dartName in dartNames) {
          final binFile = File(p.join(dir, dartName));
          if (binFile.existsSync()) {
            final resolvedBin = _resolveSymlinkSafe(binFile.path);
            final binDir = p.dirname(resolvedBin);
            final fromDart =
                tryCandidate(p.dirname(binDir)) ??
                tryCandidate(p.join(binDir, 'cache', 'dart-sdk'));
            if (fromDart != null) return fromDart;
          }
        }

        for (final flutterName in flutterNames) {
          final binFile = File(p.join(dir, flutterName));
          if (binFile.existsSync()) {
            final resolvedBin = _resolveSymlinkSafe(binFile.path);
            final binDir = p.dirname(resolvedBin);
            final fromFlutter = tryCandidate(
              p.join(binDir, 'cache', 'dart-sdk'),
            );
            if (fromFlutter != null) return fromFlutter;
          }
        }
      }
    }

    // 6. Standard OS / Homebrew / global FVM fallbacks
    if (includeSystemFallbacks) {
      final home = env['HOME'] ?? env['USERPROFILE'] ?? '';
      final systemCandidates = <String>[
        if (home.isNotEmpty)
          p.join(home, 'fvm', 'default', 'bin', 'cache', 'dart-sdk'),
        if (!windows) ...const [
          '/opt/homebrew/opt/dart/libexec',
          '/usr/local/opt/dart/libexec',
          '/usr/lib/dart',
        ],
        if (windows) r'C:\tools\dart-sdk',
      ];
      for (final candidate in systemCandidates) {
        final found = tryCandidate(candidate);
        if (found != null) return found;
      }
    }

    return null;
  }

  /// Resolves a valid Dart SDK path or throws an actionable [CoordinatorException].
  static String requireSdkPath({
    String? projectRoot,
    Map<String, String>? environment,
    String? resolvedExecutable,
    bool? isWindows,
    bool includeSystemFallbacks = true,
  }) {
    final sdkPath = locate(
      projectRoot: projectRoot,
      environment: environment,
      resolvedExecutable: resolvedExecutable,
      isWindows: isWindows,
      includeSystemFallbacks: includeSystemFallbacks,
    );
    if (sdkPath != null) {
      return sdkPath;
    }
    throw CoordinatorException(
      path: projectRoot ?? '',
      message:
          'Unable to locate a Dart SDK (missing lib/libraries.json). '
          'Install Dart or Flutter, or set the DART_SDK environment variable.',
    );
  }

  static String _resolveSymlinkSafe(String path) {
    try {
      return File(path).resolveSymbolicLinksSync();
    } catch (_) {
      return p.normalize(path);
    }
  }
}
