import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// Result of validating a compiled `dart build cli` bundle directory.
final class BundleValidationResult {
  final bool isValid;
  final String bundleDir;
  final String executablePath;
  final List<String> sqliteLibraries;
  final List<String> errors;

  const BundleValidationResult({
    required this.isValid,
    required this.bundleDir,
    required this.executablePath,
    required this.sqliteLibraries,
    required this.errors,
  });
}

/// Cross-platform native CLI builder, bundle validator, and release archiver.
abstract final class CliBuildTool {
  /// Returns the compiled CLI executable name for [os].
  static String executableNameForOs(String os) {
    return os.toLowerCase() == 'windows' ? 'dartalyzer.exe' : 'dartalyzer';
  }

  /// Returns the archive extension for [os].
  static String archiveExtensionForOs(String os) {
    return os.toLowerCase() == 'windows' ? '.zip' : '.tar.gz';
  }

  /// Builds the canonical release archive filename for [version], [os], and [arch].
  static String defaultArchiveName({
    required String version,
    required String os,
    required String arch,
  }) {
    final ext = archiveExtensionForOs(os);
    return 'dartalyzer-$version-$os-$arch$ext';
  }

  /// Returns `true` if [filename] matches a bundled SQLite3 dynamic library.
  static bool isSqliteLibraryFilename(String filename) {
    final lower = p.basename(filename).toLowerCase();
    if (lower == 'libsqlite3.dylib' ||
        lower == 'sqlite3.dylib' ||
        lower == 'sqlite3.dll' ||
        lower == 'libsqlite3.so' ||
        lower == 'sqlite3.so') {
      return true;
    }
    return lower.startsWith('libsqlite3.so.');
  }

  /// Validates that [bundleDir] contains `bin/<executable>` and `lib/<sqlite3>`.
  static BundleValidationResult validateBundle(
    String bundleDir, {
    required String os,
  }) {
    final errors = <String>[];
    final normalizedBundle = p.normalize(bundleDir);
    final exeName = executableNameForOs(os);
    final exePath = p.join(normalizedBundle, 'bin', exeName);

    if (!File(exePath).existsSync()) {
      errors.add('Missing compiled executable at $exePath');
    }

    final libDir = Directory(p.join(normalizedBundle, 'lib'));
    final sqliteLibs = <String>[];
    if (!libDir.existsSync()) {
      errors.add('Missing native library directory at ${libDir.path}');
    } else {
      for (final entity in libDir.listSync(followLinks: false)) {
        if (entity is File && isSqliteLibraryFilename(entity.path)) {
          sqliteLibs.add(p.basename(entity.path));
        }
      }
      if (sqliteLibs.isEmpty) {
        errors.add(
          'No bundled SQLite3 dynamic library found in ${libDir.path}',
        );
      }
    }

    sqliteLibs.sort();
    return BundleValidationResult(
      isValid: errors.isEmpty,
      bundleDir: normalizedBundle,
      executablePath: exePath,
      sqliteLibraries: sqliteLibs,
      errors: errors,
    );
  }

  /// Computes lowercase hex SHA-256 digest of [file].
  static String computeFileSha256(File file) {
    final digest = sha256.convert(file.readAsBytesSync());
    return digest.toString();
  }

  /// Formats a standard `<sha256>  <filename>\n` checksum line.
  static String formatSha256Line({
    required String sha256Hex,
    required String filename,
  }) {
    return '$sha256Hex  $filename\n';
  }

  /// Reads the `version:` field from [pubspecPath], defaulting to `'0.1.0'`.
  static String readPubspecVersion(String pubspecPath) {
    final file = File(pubspecPath);
    if (!file.existsSync()) return '0.1.0';
    for (final line in file.readAsLinesSync()) {
      final trimmed = line.trim();
      if (trimmed.startsWith('version:')) {
        final raw = trimmed.substring('version:'.length).trim();
        if (raw.isNotEmpty) return raw;
      }
    }
    return '0.1.0';
  }

  /// Infers host architecture string (`arm64` / `x64`).
  static String inferHostArch() {
    final version = Platform.version.toLowerCase();
    if (version.contains('arm64') || version.contains('aarch64')) {
      return 'arm64';
    }
    return 'x64';
  }
}

String? _argValue(List<String> args, String name) {
  for (var i = 0; i < args.length; i++) {
    if (args[i] == name && i + 1 < args.length) {
      return args[i + 1];
    }
    if (args[i].startsWith('$name=')) {
      return args[i].substring(name.length + 1);
    }
  }
  return null;
}

Future<void> _createArchive({
  required String outputDir,
  required String archivePath,
  required String os,
}) async {
  final absArchive = p.normalize(p.absolute(archivePath));
  final archiveFile = File(absArchive);
  if (!archiveFile.parent.existsSync()) {
    archiveFile.parent.createSync(recursive: true);
  }
  if (archiveFile.existsSync()) {
    archiveFile.deleteSync();
  }

  if (os.toLowerCase() == 'windows') {
    final tarResult = await Process.run('tar', [
      '-a',
      '-cf',
      absArchive,
      '-C',
      outputDir,
      'bundle',
    ]);
    if (tarResult.exitCode == 0 && archiveFile.existsSync()) {
      return;
    }

    final bundlePath = p.normalize(p.absolute(p.join(outputDir, 'bundle')));
    final psResult = await Process.run('powershell', [
      '-NoProfile',
      '-Command',
      "Compress-Archive -Path '$bundlePath' -DestinationPath '$absArchive' -Force",
    ]);
    if (psResult.exitCode != 0 || !archiveFile.existsSync()) {
      throw StateError(
        'Failed to create Windows zip archive: ${psResult.stderr}',
      );
    }
    return;
  }

  final tarResult = await Process.run('tar', [
    '-czf',
    absArchive,
    '-C',
    outputDir,
    'bundle',
  ]);
  if (tarResult.exitCode != 0 || !archiveFile.existsSync()) {
    throw StateError(
      'Failed to create tar.gz archive (${tarResult.exitCode}): ${tarResult.stderr}',
    );
  }
}

Future<void> main(List<String> args) async {
  final outputDir = _argValue(args, '--output') ?? 'build/cli';
  final targetOs = _argValue(args, '--target-os');
  final targetArch = _argValue(args, '--target-arch');
  final packageArchiveArg = _argValue(args, '--package-archive');
  final shouldPackage = args.contains('--package') || packageArchiveArg != null;

  final effectiveOs = (targetOs ?? Platform.operatingSystem).toLowerCase();
  final effectiveArch = (targetArch ?? CliBuildTool.inferHostArch())
      .toLowerCase();
  final version =
      _argValue(args, '--version') ??
      CliBuildTool.readPubspecVersion('pubspec.yaml');

  final buildArgs = <String>[
    'build',
    'cli',
    '-o',
    outputDir,
    if (targetOs != null) ...['--target-os', targetOs],
    if (targetArch != null) ...['--target-arch', targetArch],
  ];

  stdout.writeln(
    'Building Dartalyzer native CLI ($effectiveOs/$effectiveArch) -> $outputDir...',
  );
  final buildProc = await Process.start(
    Platform.resolvedExecutable,
    buildArgs,
    mode: ProcessStartMode.inheritStdio,
  );
  final buildExit = await buildProc.exitCode;
  if (buildExit != 0) {
    stderr.writeln('dart build cli failed with exit code $buildExit.');
    exitCode = buildExit;
    return;
  }

  final bundleDir = p.join(outputDir, 'bundle');
  final validation = CliBuildTool.validateBundle(bundleDir, os: effectiveOs);
  if (!validation.isValid) {
    for (final err in validation.errors) {
      stderr.writeln('ERROR: $err');
    }
    exitCode = 1;
    return;
  }

  final exeSizeMb =
      (File(validation.executablePath).lengthSync() / (1024 * 1024))
          .toStringAsFixed(2);
  stdout.writeln(
    'Bundle validated: ${validation.executablePath} ($exeSizeMb MB)',
  );
  stdout.writeln('Bundled SQLite3: ${validation.sqliteLibraries.join(', ')}');

  if (shouldPackage) {
    final archivePath =
        packageArchiveArg ??
        p.join(
          outputDir,
          CliBuildTool.defaultArchiveName(
            version: version,
            os: effectiveOs,
            arch: effectiveArch,
          ),
        );
    await _createArchive(
      outputDir: outputDir,
      archivePath: archivePath,
      os: effectiveOs,
    );
    final archiveFile = File(archivePath);
    final sha256Hex = CliBuildTool.computeFileSha256(archiveFile);
    final shaFile = File('$archivePath.sha256');
    shaFile.writeAsStringSync(
      CliBuildTool.formatSha256Line(
        sha256Hex: sha256Hex,
        filename: p.basename(archivePath),
      ),
    );
    stdout.writeln('Archive created: $archivePath');
    stdout.writeln('SHA-256 written: ${shaFile.path} ($sha256Hex)');
  }
}
