/// Standard POSIX and BSD-style exit codes for Dartalyzer CLI.
abstract final class ExitCodes {
  /// Successful termination.
  static const int success = 0;

  /// General catch-all error.
  static const int error = 1;

  /// Command line usage error (e.g. invalid options, unknown commands).
  static const int usage = 64;

  /// Input data was incorrect or index corrupted.
  static const int dataError = 65;

  /// An input file or directory did not exist or could not be read.
  static const int noInput = 66;

  /// A service or resource was unavailable.
  static const int unavailable = 69;

  /// Internal software error or unexpected exception.
  static const int software = 70;

  /// An operating system or I/O error occurred.
  static const int ioError = 74;
}
