/// Information about a locally resolved package from package_config.json.
final class LocalPackageInfo {
  /// The package name.
  final String name;

  /// The absolute path to the package root on disk.
  final String rootPath;

  /// The Dart language version of this package, if known.
  final String? languageVersion;

  const LocalPackageInfo({
    required this.name,
    required this.rootPath,
    this.languageVersion,
  });

  @override
  String toString() => 'LocalPackageInfo($name, $rootPath)';
}
