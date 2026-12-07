/// Canonical, deterministic identifier for any Dart declaration discovered by Dartalyzer.
///
/// Formatted as:
/// `package:<packageName>/<filePath>#<qualifiedName>`
///
/// Examples:
/// - `package:my_pkg/lib/auth.dart#AuthService`
/// - `package:my_pkg/lib/auth.dart#AuthService.login`
/// - `package:my_pkg/lib/utils.dart#calculateHash`
final class SymbolId implements Comparable<SymbolId> {
  /// The package name containing the declaration.
  final String packageName;

  /// The project-relative file path (e.g. `lib/auth/auth_service.dart`).
  final String filePath;

  /// The qualified name of the symbol (e.g. `AuthService.login`).
  final String qualifiedName;

  /// The pre-computed canonical string representation.
  final String canonicalValue;

  SymbolId({
    required this.packageName,
    required this.filePath,
    required this.qualifiedName,
  }) : canonicalValue = packageName == 'dart'
           ? 'dart:$filePath#$qualifiedName'
           : 'package:$packageName/$filePath#$qualifiedName';

  const SymbolId.raw(this.canonicalValue)
    : packageName = '',
      filePath = '',
      qualifiedName = '';

  /// Parses a canonical SymbolId string into a [SymbolId] instance.
  factory SymbolId.parse(String value) {
    if (value.startsWith('dart:')) {
      final withoutScheme = value.substring('dart:'.length);
      final hashIndex = withoutScheme.indexOf('#');
      if (hashIndex == -1) {
        throw FormatException('SymbolId must contain "#": $value');
      }
      final libraryName = withoutScheme.substring(0, hashIndex);
      final qualifiedName = withoutScheme.substring(hashIndex + 1);
      return SymbolId(
        packageName: 'dart',
        filePath: libraryName,
        qualifiedName: qualifiedName,
      );
    }

    if (!value.startsWith('package:')) {
      throw FormatException(
        'SymbolId must start with "package:" or "dart:": $value',
      );
    }

    final withoutScheme = value.substring('package:'.length);
    final hashIndex = withoutScheme.indexOf('#');
    if (hashIndex == -1) {
      throw FormatException('SymbolId must contain "#": $value');
    }

    final pathPart = withoutScheme.substring(0, hashIndex);
    final qualifiedName = withoutScheme.substring(hashIndex + 1);

    final slashIndex = pathPart.indexOf('/');
    if (slashIndex == -1) {
      throw FormatException(
        'SymbolId path part must contain package/file separator: $value',
      );
    }

    final packageName = pathPart.substring(0, slashIndex);
    final filePath = pathPart.substring(slashIndex + 1);

    return SymbolId(
      packageName: packageName,
      filePath: filePath,
      qualifiedName: qualifiedName,
    );
  }

  /// Creates a child [SymbolId] (e.g., a method under a class).
  SymbolId child(String childName) {
    return SymbolId(
      packageName: packageName,
      filePath: filePath,
      qualifiedName: '$qualifiedName.$childName',
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SymbolId && other.canonicalValue == canonicalValue);

  @override
  int get hashCode => canonicalValue.hashCode;

  @override
  int compareTo(SymbolId other) =>
      canonicalValue.compareTo(other.canonicalValue);

  @override
  String toString() => canonicalValue;

  String toJson() => canonicalValue;

  factory SymbolId.fromJson(String json) => SymbolId.parse(json);
}
