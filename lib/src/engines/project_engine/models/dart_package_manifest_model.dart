import '../../shared/enums/dart_project_type_enum.dart';
import 'sdk_constraint_model.dart';

/// The parsed, normalized representation of a project's pubspec.yaml.
///
/// Translates raw YAML into Dartalyzer-owned types. Does not expose YAML nodes.
final class DartPackageManifest {
  /// The package name.
  final String name;

  /// The package description, if any.
  final String? description;

  /// The package version string, if any (e.g. `"0.0.1+1"`).
  final String? version;

  /// The `publish_to` field. A value of `"none"` indicates the package is not
  /// intended for publication.
  final String? publishTo;

  /// The Dart SDK constraint from the `environment` section.
  final SdkConstraint? dartSdkConstraint;

  /// The Flutter SDK constraint from the `environment` section, if any.
  final SdkConstraint? flutterSdkConstraint;

  /// Whether this pubspec declares `resolution: workspace`.
  final bool isWorkspaceMember;

  /// Workspace member paths declared under the `workspace:` key, if any.
  ///
  /// Non-null only when this pubspec is a workspace root.
  final List<String>? workspacePackages;

  const DartPackageManifest({
    required this.name,
    this.description,
    this.version,
    this.publishTo,
    this.dartSdkConstraint,
    this.flutterSdkConstraint,
    this.isWorkspaceMember = false,
    this.workspacePackages,
  });

  /// The detected project type based on SDK constraints and dependencies.
  ///
  /// A project is considered Flutter if it has a Flutter SDK constraint
  /// in its environment section.
  DartProjectType get projectType => flutterSdkConstraint != null
      ? DartProjectType.flutter
      : DartProjectType.dart;

  /// Whether this pubspec declares workspace member packages (i.e. it is a
  /// workspace root).
  bool get isWorkspaceRoot =>
      workspacePackages != null && workspacePackages!.isNotEmpty;

  /// Whether this package is not intended for publication.
  bool get isPrivate => publishTo == 'none';

  @override
  String toString() => 'DartPackageManifest($name, $projectType)';
}
