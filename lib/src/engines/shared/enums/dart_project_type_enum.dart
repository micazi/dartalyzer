/// Whether the discovered project is a plain Dart package or a Flutter project.
enum DartProjectType {
  /// A plain Dart package (no Flutter SDK dependency).
  dart,

  /// A Flutter project (depends on the Flutter SDK).
  flutter;

  @override
  String toString() => switch (this) {
    DartProjectType.dart => 'Dart',
    DartProjectType.flutter => 'Flutter',
  };
}
