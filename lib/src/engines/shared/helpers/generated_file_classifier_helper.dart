import 'package:path/path.dart' as p;

/// Centralized classifier for determining whether a Dart file is generated.
///
/// Uses filename suffix patterns common in the Dart/Flutter ecosystem.
/// Designed to be extensible: callers can register additional patterns.
final class GeneratedFileClassifier {
  /// Default generated-file suffixes in the Dart/Flutter ecosystem.
  static const _defaultSuffixes = [
    '.g.dart',
    '.freezed.dart',
    '.gr.dart', // auto_route
    '.gm.dart', // generic generated
    '.gen.dart',
    '.config.dart', // injectable
    '.chopper.dart', // chopper HTTP client
    '.mapper.dart', // dart_mappable
    '.mocks.dart', // mockito
    '.pb.dart', // protobuf
    '.pbjson.dart',
    '.pbserver.dart',
    '.pbenum.dart',
  ];

  /// The complete set of suffixes to check against (defaults + additional).
  final List<String> _suffixes;

  /// Creates a classifier, optionally with additional suffix patterns.
  GeneratedFileClassifier({List<String> additionalSuffixes = const []})
    : _suffixes = [..._defaultSuffixes, ...additionalSuffixes];

  /// Creates a classifier with only the default suffixes.
  const GeneratedFileClassifier.defaults() : _suffixes = _defaultSuffixes;

  /// Returns `true` if [filePath] appears to be a generated Dart file based
  /// on its filename suffix.
  bool isGenerated(String filePath) {
    final basename = p.basename(filePath);
    for (final suffix in _suffixes) {
      if (basename.endsWith(suffix)) return true;
    }
    return false;
  }
}
