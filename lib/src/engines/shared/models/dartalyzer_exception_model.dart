/// Structured error/failure model for Engine 1.
///
/// All project discovery failures are represented as subtypes of
/// [DartalyzerException]. Each carries the path context and a human-readable
/// explanation. The underlying cause is preserved when available.
sealed class DartalyzerException implements Exception {
  /// The filesystem path that was being processed when the error occurred.
  String get path;

  /// A human-readable explanation of the failure.
  String get message;

  /// The underlying cause, if any.
  Object? get cause;

  @override
  String toString() {
    final buffer = StringBuffer('$runtimeType: $message\n  path: $path');
    if (cause != null) {
      buffer.write('\n  cause: $cause');
    }
    return buffer.toString();
  }
}

/// The given path does not exist or is not a directory.
final class ProjectNotFound extends DartalyzerException {
  @override
  final String path;

  @override
  final String message;

  @override
  final Object? cause;

  ProjectNotFound({
    required this.path,
    this.message = 'No Dart project found at the given path.',
    this.cause,
  });
}

/// The pubspec.yaml file is missing, malformed, or contains invalid data.
final class InvalidPubspec extends DartalyzerException {
  @override
  final String path;

  @override
  final String message;

  @override
  final Object? cause;

  InvalidPubspec({
    required this.path,
    this.message = 'The pubspec.yaml is invalid.',
    this.cause,
  });
}

/// The project type or structure is not supported by Dartalyzer.
final class UnsupportedProject extends DartalyzerException {
  @override
  final String path;

  @override
  final String message;

  @override
  final Object? cause;

  UnsupportedProject({
    required this.path,
    this.message = 'The project structure is not supported.',
    this.cause,
  });
}

/// The .dart_tool/package_config.json is missing or invalid.
final class PackageConfigurationInvalid extends DartalyzerException {
  @override
  final String path;

  @override
  final String message;

  @override
  final Object? cause;

  PackageConfigurationInvalid({
    required this.path,
    this.message = 'The package configuration is invalid.',
    this.cause,
  });
}

/// A filesystem operation failed (permissions, I/O, etc.).
final class FilesystemAccessFailure extends DartalyzerException {
  @override
  final String path;

  @override
  final String message;

  @override
  final Object? cause;

  FilesystemAccessFailure({
    required this.path,
    this.message = 'A filesystem operation failed.',
    this.cause,
  });
}

/// Workspace resolution failed — e.g. inconsistent workspace fields.
final class WorkspaceResolutionFailure extends DartalyzerException {
  @override
  final String path;

  @override
  final String message;

  @override
  final Object? cause;

  WorkspaceResolutionFailure({
    required this.path,
    this.message = 'Workspace resolution failed.',
    this.cause,
  });
}

/// The SQLite index database does not exist or has not been built yet.
final class IndexNotFoundException extends DartalyzerException {
  @override
  final String path;

  @override
  final String message;

  @override
  final Object? cause;

  IndexNotFoundException({
    required this.path,
    this.message =
        'No Dartalyzer index found. Build the index first with buildIndex().',
    this.cause,
  });
}

/// The index database is locked by another writer or active reconciliation pass.
final class IndexLockedException extends DartalyzerException {
  @override
  final String path;

  @override
  final String message;

  @override
  final Object? cause;

  IndexLockedException({
    required this.path,
    this.message = 'Index is currently locked by another writer.',
    this.cause,
  });
}

/// The index database file exists but is corrupted or schema version is invalid.
final class IndexCorruptException extends DartalyzerException {
  @override
  final String path;

  @override
  final String message;

  @override
  final Object? cause;

  IndexCorruptException({
    required this.path,
    this.message = 'Index database is corrupted or unreadable.',
    this.cause,
  });
}

/// An operation was attempted on a coordinator in an invalid state.
final class CoordinatorException extends DartalyzerException {
  @override
  final String path;

  @override
  final String message;

  @override
  final Object? cause;

  CoordinatorException({required this.path, required this.message, this.cause});
}

/// The Dartalyzer configuration is missing, malformed, or invalid.
final class InvalidConfigurationException extends DartalyzerException {
  @override
  final String path;

  @override
  final String message;

  @override
  final Object? cause;

  InvalidConfigurationException({
    required this.path,
    required this.message,
    this.cause,
  });
}

/// A query or lexical search on the SQLite index failed.
final class IndexQueryException extends DartalyzerException {
  @override
  final String path;

  @override
  final String message;

  @override
  final Object? cause;

  IndexQueryException({required this.path, required this.message, this.cause});
}
