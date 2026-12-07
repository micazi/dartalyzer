import 'package:path/path.dart' as p;

/// Utility for normalizing, validating, and resolving paths within a project.
abstract final class PathHelper {
  /// Normalizes [path] into a project-relative path with forward slashes.
  ///
  /// If [path] is absolute, it must be contained within [projectRoot].
  /// If [path] is relative, it is resolved against [projectRoot] and checked
  /// to ensure it does not escape the project root (e.g. via `..`).
  ///
  /// Throws [ArgumentError] if the path lies outside [projectRoot].
  static String toProjectRelative(String path, {required String projectRoot}) {
    final rootNormalized = p.normalize(p.absolute(projectRoot));
    final absPath = p.isAbsolute(path)
        ? p.normalize(path)
        : p.normalize(p.join(rootNormalized, path));

    if (!p.isWithin(rootNormalized, absPath) && absPath != rootNormalized) {
      throw ArgumentError(
        'Path "$path" is outside project root "$projectRoot".',
      );
    }

    if (absPath == rootNormalized) {
      return '.';
    }

    final rel = p.relative(absPath, from: rootNormalized);
    return rel.replaceAll(r'\', '/');
  }

  /// Normalizes [path] to a platform-native absolute path inside [projectRoot].
  ///
  /// Throws [ArgumentError] if the path lies outside [projectRoot].
  static String toProjectAbsolute(String path, {required String projectRoot}) {
    final rel = toProjectRelative(path, projectRoot: projectRoot);
    if (rel == '.') {
      return p.normalize(p.absolute(projectRoot));
    }
    return p.normalize(p.join(p.absolute(projectRoot), rel));
  }
}
