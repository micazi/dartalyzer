/// Exception thrown when MCP request or tool parameters fail validation.
final class McpValidationException implements Exception {
  /// Human-readable validation failure description.
  final String message;

  /// Optional parameter/field name that failed validation.
  final String? field;

  const McpValidationException(this.message, {this.field});

  @override
  String toString() => field != null
      ? 'McpValidationException($field): $message'
      : 'McpValidationException: $message';
}

/// Typed parameter validation helpers for MCP requests and tool arguments.
abstract final class McpInputValidator {
  /// Validates that [value] is a JSON object (`Map<String, dynamic>`).
  static Map<String, dynamic> requireObject(Object? value, {String? field}) {
    if (value is Map<String, dynamic>) {
      return value;
    }
    throw McpValidationException(
      field != null
          ? 'Parameter "$field" must be a JSON object.'
          : 'Expected a JSON object.',
      field: field,
    );
  }

  /// Validates that [args]`[key]` is present and a `String`.
  static String requireString(
    Map<String, dynamic> args,
    String key, {
    bool allowEmpty = false,
    int? maxLength,
  }) {
    final value = args[key];
    if (value is! String) {
      throw McpValidationException(
        'Parameter "$key" is required and must be a string.',
        field: key,
      );
    }
    if (!allowEmpty && value.trim().isEmpty) {
      throw McpValidationException(
        'Parameter "$key" must not be empty.',
        field: key,
      );
    }
    if (maxLength != null && value.length > maxLength) {
      throw McpValidationException(
        'Parameter "$key" exceeds maximum length of $maxLength.',
        field: key,
      );
    }
    return value;
  }

  /// Validates an optional string parameter, treating missing or `null` as `null`.
  static String? optionalString(
    Map<String, dynamic> args,
    String key, {
    bool allowEmpty = false,
    int? maxLength,
  }) {
    final value = args[key];
    if (value == null) return null;
    if (value is! String) {
      throw McpValidationException(
        'Parameter "$key" must be a string.',
        field: key,
      );
    }
    if (!allowEmpty && value.trim().isEmpty) {
      throw McpValidationException(
        'Parameter "$key" must not be empty.',
        field: key,
      );
    }
    if (maxLength != null && value.length > maxLength) {
      throw McpValidationException(
        'Parameter "$key" exceeds maximum length of $maxLength.',
        field: key,
      );
    }
    return value;
  }

  /// Validates an optional strict integer parameter with optional [min]/[max] bounds.
  static int? optionalInt(
    Map<String, dynamic> args,
    String key, {
    int? min,
    int? max,
    int? defaultValue,
  }) {
    final value = args[key];
    if (value == null) return defaultValue;
    if (value is! int) {
      throw McpValidationException(
        'Parameter "$key" must be an integer.',
        field: key,
      );
    }
    if (min != null && value < min) {
      throw McpValidationException(
        'Parameter "$key" must be >= $min.',
        field: key,
      );
    }
    if (max != null && value > max) {
      throw McpValidationException(
        'Parameter "$key" must be <= $max.',
        field: key,
      );
    }
    return value;
  }

  /// Validates an optional strict boolean parameter.
  static bool? optionalBool(
    Map<String, dynamic> args,
    String key, {
    bool? defaultValue,
  }) {
    final value = args[key];
    if (value == null) return defaultValue;
    if (value is! bool) {
      throw McpValidationException(
        'Parameter "$key" must be a boolean.',
        field: key,
      );
    }
    return value;
  }

  /// Validates an optional list of strings.
  static List<String>? optionalStringList(
    Map<String, dynamic> args,
    String key, {
    bool allowEmptyItems = false,
    int? maxItems,
  }) {
    final value = args[key];
    if (value == null) return null;
    if (value is! List<dynamic>) {
      throw McpValidationException(
        'Parameter "$key" must be an array of strings.',
        field: key,
      );
    }
    if (maxItems != null && value.length > maxItems) {
      throw McpValidationException(
        'Parameter "$key" exceeds maximum item count of $maxItems.',
        field: key,
      );
    }
    final result = <String>[];
    for (var i = 0; i < value.length; i++) {
      final item = value[i];
      if (item is! String) {
        throw McpValidationException(
          'Parameter "$key[$i]" must be a string.',
          field: key,
        );
      }
      if (!allowEmptyItems && item.trim().isEmpty) {
        throw McpValidationException(
          'Parameter "$key[$i]" must not be empty.',
          field: key,
        );
      }
      result.add(item);
    }
    return result;
  }

  /// Validates an optional string enum value against [allowedValues].
  static T? optionalEnum<T>(
    Map<String, dynamic> args,
    String key,
    Map<String, T> allowedValues, {
    T? defaultValue,
  }) {
    final value = args[key];
    if (value == null) return defaultValue;
    if (value is! String || !allowedValues.containsKey(value)) {
      final expected = allowedValues.keys.join(', ');
      throw McpValidationException(
        'Parameter "$key" must be one of: $expected.',
        field: key,
      );
    }
    return allowedValues[value];
  }

  /// Rejects any keys in [args] not present in [allowedKeys].
  static void rejectUnknownKeys(
    Map<String, dynamic> args,
    Set<String> allowedKeys,
  ) {
    for (final key in args.keys) {
      if (!allowedKeys.contains(key)) {
        throw McpValidationException('Unknown parameter "$key".', field: key);
      }
    }
  }
}
