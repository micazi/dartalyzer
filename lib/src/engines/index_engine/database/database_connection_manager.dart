import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../../shared/models/dartalyzer_exception_model.dart';
import 'schema.dart';

final _log = Logger('dartalyzer.index.db');

/// Manages database connection lifecycle and WAL configuration for Engine 3.
final class DatabaseConnectionManager {
  const DatabaseConnectionManager();

  /// Resolves the absolute database file path for [projectRoot].
  static String resolveDatabasePath(String projectRoot) {
    return p.normalize(p.join(projectRoot, IndexSchema.databasePath));
  }

  /// Maps a [SqliteException] to a typed [DartalyzerException].
  static DartalyzerException mapSqliteException(
    SqliteException e, {
    required String dbPath,
  }) {
    final baseCode = e.extendedResultCode & 0xff;
    if (e.resultCode == SqlError.SQLITE_BUSY ||
        e.resultCode == SqlError.SQLITE_LOCKED ||
        baseCode == SqlError.SQLITE_BUSY ||
        baseCode == SqlError.SQLITE_LOCKED) {
      return IndexLockedException(path: dbPath, cause: e);
    }
    return IndexCorruptException(path: dbPath, message: e.message, cause: e);
  }

  /// Opens or creates the SQLite index database for [projectRoot].
  ///
  /// Automatically enables busy timeout, WAL mode, and foreign keys.
  Database openDatabase(String projectRoot) {
    final dbPath = resolveDatabasePath(projectRoot);
    final dbFile = File(dbPath);

    // Ensure parent directory exists (.dart_tool/dartalyzer)
    if (!dbFile.parent.existsSync()) {
      dbFile.parent.createSync(recursive: true);
    }

    _log.info('Opening SQLite database at: $dbPath');
    final db = sqlite3.open(dbPath);
    try {
      _configurePragmas(db);
      return db;
    } on SqliteException catch (e) {
      db.close();
      throw mapSqliteException(e, dbPath: dbPath);
    } catch (_) {
      db.close();
      rethrow;
    }
  }

  /// Opens an in-memory database (useful for isolated fast testing).
  Database openInMemory() {
    _log.info('Opening in-memory SQLite database');
    final db = sqlite3.openInMemory();
    _configurePragmas(db, isInMemory: true);
    return db;
  }

  void _configurePragmas(Database db, {bool isInMemory = false}) {
    db.execute('PRAGMA busy_timeout = 5000;');
    if (!isInMemory) {
      db.execute('PRAGMA journal_mode = WAL;');
      db.execute('PRAGMA synchronous = NORMAL;');
    }
    db.execute('PRAGMA foreign_keys = ON;');
  }
}
