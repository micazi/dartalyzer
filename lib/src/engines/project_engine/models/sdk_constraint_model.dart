import 'package:pub_semver/pub_semver.dart';

/// A structured representation of an SDK constraint from pubspec.yaml.
///
/// Wraps [pub_semver]'s [VersionConstraint] to provide Dartalyzer-owned typing
/// while reusing the Dart ecosystem's existing constraint parsing.
final class SdkConstraint {
  /// The raw constraint string as declared in pubspec.yaml (e.g. `"^3.13.4"`).
  final String raw;

  /// The parsed version constraint.
  final VersionConstraint constraint;

  const SdkConstraint({required this.raw, required this.constraint});

  /// Parses a constraint string into an [SdkConstraint].
  ///
  /// Returns `null` if [raw] is null (constraint was not declared).
  static SdkConstraint? tryParse(String? raw) {
    if (raw == null) return null;
    return SdkConstraint(raw: raw, constraint: VersionConstraint.parse(raw));
  }

  @override
  String toString() => raw;

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is SdkConstraint && raw == other.raw;

  @override
  int get hashCode => raw.hashCode;
}
