import 'package:logging/logging.dart';
import 'package:sqlite3/sqlite3.dart';

import 'schema.dart';

final _log = Logger('dartalyzer.index.migrator');

/// Initializes and migrates the SQLite schema for Engine 3.
final class DatabaseMigrator {
  const DatabaseMigrator();

  /// Ensures all tables, virtual tables, and indexes exist.
  void migrate(Database db) {
    _log.info(
      'Ensuring SQLite schema is up to date (version: ${IndexSchema.currentVersion})',
    );
    db.execute(IndexSchema.createTablesSql);

    // Apply incremental table alterations if upgrading from previous versions
    _applyTableMigrations(db);

    // Check existing schema version
    final rows = db.select('SELECT value FROM index_meta WHERE key = ?', [
      'schema_version',
    ]);

    if (rows.isEmpty) {
      db.execute(
        'INSERT OR REPLACE INTO index_meta (key, value) VALUES (?, ?)',
        ['schema_version', IndexSchema.currentVersion.toString()],
      );
    } else {
      final current = int.tryParse(rows.first['value'] as String) ?? 0;
      if (current < IndexSchema.currentVersion) {
        db.execute(
          'INSERT OR REPLACE INTO index_meta (key, value) VALUES (?, ?)',
          ['schema_version', IndexSchema.currentVersion.toString()],
        );
      }
    }
  }

  void _applyTableMigrations(Database db) {
    try {
      // 1. Migrate relationships table for end_line and end_column
      final relCols = db
          .select("PRAGMA table_info('relationships');")
          .map((r) => r['name'] as String)
          .toSet();
      if (!relCols.contains('end_line')) {
        db.execute(
          'ALTER TABLE relationships ADD COLUMN end_line INTEGER NOT NULL DEFAULT 0;',
        );
      }
      if (!relCols.contains('end_column')) {
        db.execute(
          'ALTER TABLE relationships ADD COLUMN end_column INTEGER NOT NULL DEFAULT 0;',
        );
      }

      // 2. Migrate resolved_packages table for source, description, is_direct
      final resCols = db
          .select("PRAGMA table_info('resolved_packages');")
          .map((r) => r['name'] as String)
          .toSet();
      if (resCols.contains('package_uri') && !resCols.contains('source')) {
        db.execute(
          'ALTER TABLE resolved_packages RENAME COLUMN package_uri TO source;',
        );
      }
      if (resCols.contains('root_path') && !resCols.contains('description')) {
        db.execute(
          'ALTER TABLE resolved_packages RENAME COLUMN root_path TO description;',
        );
      }
      if (!resCols.contains('is_direct')) {
        db.execute(
          'ALTER TABLE resolved_packages ADD COLUMN is_direct INTEGER NOT NULL DEFAULT 1;',
        );
      }
    } catch (e) {
      _log.warning('Schema alteration failed during migration: $e');
    }
  }

  /// Returns the schema version stored in [db], or 0 if uninitialized.
  int getSchemaVersion(Database db) {
    try {
      final rows = db.select('SELECT value FROM index_meta WHERE key = ?', [
        'schema_version',
      ]);
      if (rows.isEmpty) return 0;
      return int.tryParse(rows.first['value'] as String) ?? 0;
    } catch (_) {
      return 0;
    }
  }
}
