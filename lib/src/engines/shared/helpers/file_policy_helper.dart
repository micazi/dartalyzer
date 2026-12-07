import 'package:path/path.dart' as p;

/// Centralized policy interface for determining whether a filesystem path
/// should be included in project processing.
///
/// Implementations must be testable and not scattered throughout the codebase.
abstract interface class ProjectFilePolicy {
  /// Returns `true` if the given [path] should be included for processing.
  ///
  /// [relativePath] is the path relative to the project root.
  bool shouldInclude(String relativePath);

  /// Returns `true` if the given directory [relativePath] should be traversed
  /// during recursive file discovery.
  bool shouldTraverseDirectory(String relativePath);
}

/// Default file inclusion policy for Dart/Flutter projects.
///
/// Excludes known generated/tooling directories and non-Dart files from
/// processing. This is the centralized replacement for scattered
/// `if (path.contains(...))` checks.
final class DefaultFilePolicy implements ProjectFilePolicy {
  /// Directory names that should never be traversed.
  static const _excludedDirectories = {
    '.dart_tool',
    'build',
    '.build',
    '.packages',
    '.pub',
    '.pub-cache',
    '.idea',
    '.vscode',
    '.git',
    '.svn',
    'node_modules',

    // Flutter-specific
    'android',
    'ios',
    'macos',
    'linux',
    'windows',
    'web',

    // Common generated output
    '.gradle',
    'Pods',
  };

  /// Additional directory patterns to exclude.
  final Set<String> additionalExclusions;

  /// Creates a default policy, optionally with additional directory names
  /// to exclude.
  const DefaultFilePolicy({this.additionalExclusions = const {}});

  @override
  bool shouldInclude(String relativePath) {
    // Only include Dart files
    if (!relativePath.endsWith('.dart')) return false;

    // Check that no path segment is an excluded directory
    final segments = p.split(relativePath);
    for (final segment in segments) {
      if (_excludedDirectories.contains(segment) ||
          additionalExclusions.contains(segment)) {
        return false;
      }
    }

    return true;
  }

  @override
  bool shouldTraverseDirectory(String relativePath) {
    final dirName = p.basename(relativePath);

    // Don't traverse hidden directories (starting with .)
    if (dirName.startsWith('.') && dirName != '.') return false;

    // Don't traverse excluded directories
    if (_excludedDirectories.contains(dirName) ||
        additionalExclusions.contains(dirName)) {
      return false;
    }

    return true;
  }
}
