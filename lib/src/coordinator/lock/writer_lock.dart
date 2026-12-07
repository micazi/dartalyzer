import 'dart:io';

import 'package:path/path.dart' as p;

import '../../engines/index_engine/database/database_connection_manager.dart';
import '../../engines/shared/models/dartalyzer_exception_model.dart';

/// Cross-process exclusive file lock guarding `.dart_tool/dartalyzer/` writes
/// and cleanup operations.
abstract final class WriterLock {
  /// Filename of the coordinator writer lock inside `.dart_tool/dartalyzer/`.
  static const String lockFileName = 'writer.lock';

  /// Resolves the canonical `writer.lock` path for [projectRoot].
  static String resolveLockPath(String projectRoot) {
    final indexDir = p.dirname(
      DatabaseConnectionManager.resolveDatabasePath(projectRoot),
    );
    return p.normalize(p.join(indexDir, lockFileName));
  }

  /// Acquires an exclusive cross-process lock on `writer.lock` for [projectRoot],
  /// executes [action], and releases the lock in `finally`.
  ///
  /// Throws [IndexLockedException] if another process currently holds the lock.
  static Future<T> runExclusive<T>(
    String projectRoot,
    Future<T> Function() action,
  ) async {
    final lockFile = File(resolveLockPath(projectRoot));
    if (!lockFile.parent.existsSync()) {
      lockFile.parent.createSync(recursive: true);
    }

    final raf = lockFile.openSync(mode: FileMode.append);
    try {
      try {
        raf.lockSync(FileLock.exclusive);
      } catch (e) {
        throw IndexLockedException(path: lockFile.path, cause: e);
      }

      return await action();
    } finally {
      try {
        raf.unlockSync();
      } catch (_) {}
      try {
        raf.closeSync();
      } catch (_) {}
    }
  }

  /// Safely removes generated artifacts inside `.dart_tool/dartalyzer/` for
  /// [projectRoot] while holding `writer.lock`.
  ///
  /// Returns `false` if the index directory does not exist, or `true` if
  /// cleanup ran. Throws [IndexLockedException] if another process holds the
  /// lock, leaving `.dart_tool/dartalyzer/` untouched.
  static Future<bool> cleanLockedDirectory(String projectRoot) async {
    final dbPath = DatabaseConnectionManager.resolveDatabasePath(projectRoot);
    final indexDir = Directory(p.dirname(dbPath));
    if (!indexDir.existsSync()) {
      return false;
    }

    final lockFile = File(resolveLockPath(projectRoot));
    final normalizedLockPath = p.normalize(lockFile.path);
    final raf = lockFile.openSync(mode: FileMode.append);

    try {
      try {
        raf.lockSync(FileLock.exclusive);
      } catch (e) {
        throw IndexLockedException(path: lockFile.path, cause: e);
      }

      for (final entity in indexDir.listSync(followLinks: false)) {
        if (p.normalize(entity.path) != normalizedLockPath) {
          entity.deleteSync(recursive: true);
        }
      }
    } finally {
      try {
        raf.unlockSync();
      } catch (_) {}
      try {
        raf.closeSync();
      } catch (_) {}
    }

    // Remove lockfile and empty directory only after releasing raf (Windows-safe).
    try {
      if (lockFile.existsSync()) {
        lockFile.deleteSync();
      }
      if (indexDir.existsSync() && indexDir.listSync().isEmpty) {
        indexDir.deleteSync();
      }
    } on FileSystemException {
      // Another writer may have raced in immediately after unlock.
    }

    return true;
  }
}
