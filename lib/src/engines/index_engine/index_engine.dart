import 'dart:io';

import 'package:logging/logging.dart';
import 'package:sqlite3/sqlite3.dart';

import '../analysis_engine/models/dartalyzer_analysis_snapshot_model.dart';
import '../project_engine/models/dart_project_snapshot_model.dart';
import '../shared/models/dartalyzer_exception_model.dart';
import 'database/database_connection_manager.dart';
import 'database/database_migrator.dart';
import 'query/sqlite_index.dart';
import 'writer/index_writer.dart';

final _log = Logger('dartalyzer.index');

/// Primary entry point for Engine 3 (Index Engine).
///
/// Builds and manages persistent SQLite storage and structural query interfaces
/// over Dartalyzer project topology and AST analysis data.
final class DartalyzerIndexEngine {
  const DartalyzerIndexEngine();

  /// Compiles [project] and [analysis] snapshots into a persistent SQLite index.
  ///
  /// Runs inside an atomic transaction. If [customDb] is provided (e.g. in-memory
  /// database for testing), it is used instead of the filesystem database.
  static Future<SqliteIndex> build({
    required DartalyzerProjectSnapshot project,
    required DartalyzerAnalysisSnapshot analysis,
    Database? customDb,
  }) async {
    _log.info('Building index for project: ${project.name}');
    final dbPath = DatabaseConnectionManager.resolveDatabasePath(
      project.rootPath,
    );
    const connectionManager = DatabaseConnectionManager();
    final db = customDb ?? connectionManager.openDatabase(project.rootPath);

    try {
      const migrator = DatabaseMigrator();
      migrator.migrate(db);

      const writer = IndexWriter();
      writer.writeIndex(db: db, project: project, analysis: analysis);

      return SqliteIndex(db, projectRoot: project.rootPath);
    } on SqliteException catch (e) {
      if (customDb == null) {
        db.close();
      }
      throw DatabaseConnectionManager.mapSqliteException(e, dbPath: dbPath);
    } catch (_) {
      if (customDb == null) {
        db.close();
      }
      rethrow;
    }
  }

  /// Opens an existing SQLite index without rebuilding.
  ///
  /// Throws [IndexNotFoundException] if the index database file does not exist on disk.
  static Future<SqliteIndex> open(
    String projectRoot, {
    Database? customDb,
  }) async {
    _log.info('Opening index for project at: $projectRoot');
    final dbPath = DatabaseConnectionManager.resolveDatabasePath(projectRoot);

    if (customDb == null && !File(dbPath).existsSync()) {
      throw IndexNotFoundException(path: dbPath);
    }

    const connectionManager = DatabaseConnectionManager();
    final db = customDb ?? connectionManager.openDatabase(projectRoot);

    try {
      const migrator = DatabaseMigrator();
      migrator.migrate(db);

      return SqliteIndex(db, projectRoot: projectRoot);
    } on SqliteException catch (e) {
      if (customDb == null) {
        db.close();
      }
      throw DatabaseConnectionManager.mapSqliteException(e, dbPath: dbPath);
    } catch (_) {
      if (customDb == null) {
        db.close();
      }
      rethrow;
    }
  }
}

/// Architectural alias for [DartalyzerIndexEngine] representing Engine 3.
typedef IndexEngine = DartalyzerIndexEngine;
