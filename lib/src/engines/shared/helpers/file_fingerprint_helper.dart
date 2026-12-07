import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../../project_engine/models/project_source_file_model.dart';

/// Represents differences between live disk files and the SQLite index records.
final class FileDelta {
  /// Files present on disk but absent from the index.
  final List<String> added;

  /// Files present in both disk and index, but content hash differs.
  final List<String> modified;

  /// Files present in the index but deleted from disk.
  final List<String> deleted;

  const FileDelta({
    this.added = const [],
    this.modified = const [],
    this.deleted = const [],
  });

  /// True if there are any differences between disk and index.
  bool get hasChanges =>
      added.isNotEmpty || modified.isNotEmpty || deleted.isNotEmpty;

  /// All files that require analysis or database updates.
  List<String> get affectedFiles => [...added, ...modified, ...deleted];

  @override
  String toString() =>
      'FileDelta(added: ${added.length}, modified: ${modified.length}, deleted: ${deleted.length})';
}

/// Information cached in SQLite for a source file.
final class IndexedFileInfo {
  final String path;
  final String absolutePath;
  final String? contentHash;
  final int lastModified;

  const IndexedFileInfo({
    required this.path,
    required this.absolutePath,
    this.contentHash,
    required this.lastModified,
  });
}

/// High-performance file fingerprinting and disk-to-database delta detector.
abstract final class FileFingerprintHelper {
  /// Computes a SHA-256 digest of [file] contents as a lowercase hex string.
  /// Returns empty string if the file cannot be read.
  static String computeHash(File file) {
    try {
      if (!file.existsSync()) return '';
      final bytes = file.readAsBytesSync();
      return sha256.convert(bytes).toString();
    } catch (_) {
      return '';
    }
  }

  /// Computes a SHA-256 digest of arbitrary [content] string.
  static String computeStringHash(String content) {
    return sha256.convert(utf8.encode(content)).toString();
  }

  /// Computes a combined fingerprint for a set of project manifest files.
  ///
  /// Hashes `pubspec.yaml`, `pubspec.lock`, and `analysis_options.yaml` if they exist.
  static String computeManifestFingerprint(String projectRoot) {
    final buffer = StringBuffer();
    final candidateFiles = [
      'pubspec.yaml',
      'pubspec.lock',
      'analysis_options.yaml',
    ];

    for (final relPath in candidateFiles) {
      final file = File(p.join(projectRoot, relPath));
      if (file.existsSync()) {
        buffer.write(
          '$relPath:${file.lastModifiedSync().millisecondsSinceEpoch}:',
        );
        buffer.write('${computeHash(file)};');
      }
    }

    return computeStringHash(buffer.toString());
  }

  /// Computes an aggregated deterministic fingerprint of all project inputs.
  /// Includes manifest files and all source files with their mtime and length.
  static String computeProjectFingerprint({
    required String projectRoot,
    required List<ProjectSourceFile> sourceFiles,
  }) {
    final buffer = StringBuffer();
    buffer.write(computeManifestFingerprint(projectRoot));
    buffer.write(';');

    final sorted = [...sourceFiles]
      ..sort((a, b) => a.relativePath.compareTo(b.relativePath));

    for (final sf in sorted) {
      final f = File(sf.absolutePath);
      if (f.existsSync()) {
        final stat = f.statSync();
        buffer.write(
          '${sf.relativePath}:${stat.modified.millisecondsSinceEpoch}:${stat.size};',
        );
      } else {
        buffer.write('${sf.relativePath}:missing;');
      }
    }

    return computeStringHash(buffer.toString());
  }

  /// Reads all indexed file records currently stored in SQLite.
  static Map<String, IndexedFileInfo> readIndexedFiles(Database db) {
    final rows = db.select(
      'SELECT path, absolute_path, content_hash, last_modified FROM files;',
    );

    final result = <String, IndexedFileInfo>{};
    for (final row in rows) {
      final path = row['path'] as String;
      result[path] = IndexedFileInfo(
        path: path,
        absolutePath: row['absolute_path'] as String,
        contentHash: row['content_hash'] as String?,
        lastModified: row['last_modified'] as int,
      );
    }
    return result;
  }

  /// Compares live project [diskFiles] against indexed records in [db] to identify
  /// added, modified, and deleted files.
  static FileDelta computeDelta({
    required Database db,
    required List<ProjectSourceFile> diskFiles,
    List<String>? hintPaths,
  }) {
    final indexedFiles = readIndexedFiles(db);
    final diskPaths = <String>{};

    final added = <String>[];
    final modified = <String>[];
    final deleted = <String>[];

    // Filter to hintPaths if provided and non-empty, otherwise check all disk files
    final hintSet = hintPaths != null && hintPaths.isNotEmpty
        ? hintPaths.toSet()
        : null;

    for (final diskFile in diskFiles) {
      final relPath = diskFile.relativePath;
      diskPaths.add(relPath);

      if (hintSet != null &&
          !hintSet.contains(relPath) &&
          !hintSet.contains(diskFile.absolutePath)) {
        continue;
      }

      final indexed = indexedFiles[relPath];
      if (indexed == null) {
        added.add(relPath);
      } else {
        final f = File(diskFile.absolutePath);
        if (!f.existsSync()) {
          deleted.add(relPath);
          continue;
        }

        final mtime = f.lastModifiedSync().millisecondsSinceEpoch;
        // Fast path: if lastModified matches and contentHash is present, consider unchanged
        if (mtime == indexed.lastModified && indexed.contentHash != null) {
          continue;
        }

        // Compute content hash to verify if file truly changed
        final currentHash = computeHash(f);
        if (indexed.contentHash == null || currentHash != indexed.contentHash) {
          modified.add(relPath);
        }
      }
    }

    // Check for deleted files (in DB but not on disk)
    for (final indexedPath in indexedFiles.keys) {
      if (hintSet != null && !hintSet.contains(indexedPath)) {
        continue;
      }
      if (!diskPaths.contains(indexedPath)) {
        deleted.add(indexedPath);
      }
    }

    return FileDelta(added: added, modified: modified, deleted: deleted);
  }
}
