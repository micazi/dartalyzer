import 'dart:io';

import 'package:dartalyzer/src/engines/index_engine/database/database_connection_manager.dart';
import 'package:dartalyzer/src/engines/index_engine/database/database_migrator.dart';
import 'package:dartalyzer/src/engines/index_engine/database/schema.dart';
import 'package:dartalyzer/src/engines/index_engine/index_engine.dart';
import 'package:dartalyzer/src/engines/shared/models/dartalyzer_exception_model.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('dartalyzer_db_unit_');
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('DatabaseConnectionManager & IndexSchema', () {
    test(
      'resolveDatabasePath and openDatabase configure WAL and foreign keys',
      () {
        const manager = DatabaseConnectionManager();
        final expectedPath = p.normalize(
          p.join(tempDir.path, IndexSchema.databasePath),
        );
        expect(
          DatabaseConnectionManager.resolveDatabasePath(tempDir.path),
          equals(expectedPath),
        );

        final db = manager.openDatabase(tempDir.path);
        addTearDown(db.close);

        expect(File(expectedPath).existsSync(), isTrue);
        final journalMode = db
            .select('PRAGMA journal_mode;')
            .first
            .values
            .first;
        final foreignKeys = db
            .select('PRAGMA foreign_keys;')
            .first
            .values
            .first;
        final busyTimeout = db
            .select('PRAGMA busy_timeout;')
            .first
            .values
            .first;
        expect(journalMode.toString().toLowerCase(), equals('wal'));
        expect(foreignKeys, equals(1));
        expect(busyTimeout, equals(5000));
      },
    );

    test('openInMemory configures foreign keys and busy timeout', () {
      const manager = DatabaseConnectionManager();
      final db = manager.openInMemory();
      addTearDown(db.close);

      final foreignKeys = db.select('PRAGMA foreign_keys;').first.values.first;
      final busyTimeout = db.select('PRAGMA busy_timeout;').first.values.first;
      expect(foreignKeys, equals(1));
      expect(busyTimeout, equals(5000));
    });

    test(
      'corrupt index.db throws IndexCorruptException and closes handle cleanly',
      () async {
        final dbPath = DatabaseConnectionManager.resolveDatabasePath(
          tempDir.path,
        );
        final dbFile = File(dbPath)
          ..parent.createSync(recursive: true)
          ..writeAsBytesSync(List<int>.generate(64, (i) => i ^ 0x5a));

        const manager = DatabaseConnectionManager();
        expect(
          () => manager.openDatabase(tempDir.path),
          throwsA(isA<IndexCorruptException>()),
        );
        await expectLater(
          () => DartalyzerIndexEngine.open(tempDir.path),
          throwsA(isA<IndexCorruptException>()),
        );

        // Verify handle was closed so the corrupt DB file can be deleted immediately.
        dbFile.deleteSync();
        expect(dbFile.existsSync(), isFalse);
      },
    );
  });

  group('DatabaseMigrator', () {
    test('initializes fresh v2 schema and is idempotent', () {
      final db = sqlite3.openInMemory();
      addTearDown(db.close);

      const migrator = DatabaseMigrator();
      migrator.migrate(db);
      migrator.migrate(db); // idempotent re-run

      final tables = db
          .select(
            "SELECT name FROM sqlite_master WHERE type IN ('table', 'view');",
          )
          .map((r) => r['name'] as String)
          .toSet();
      expect(
        tables,
        containsAll([
          'index_meta',
          'files',
          'declared_dependencies',
          'resolved_packages',
          'symbols',
          'relationships',
          'diagnostics',
          'symbols_fts',
        ]),
      );

      final versionRow = db.select(
        "SELECT value FROM index_meta WHERE key = 'schema_version';",
      );
      expect(
        versionRow.first['value'],
        equals(IndexSchema.currentVersion.toString()),
      );
    });

    test(
      'migrates v1 tables (missing end_line/end_column/is_direct) to v2',
      () {
        final db = sqlite3.openInMemory();
        addTearDown(db.close);

        db.execute('''
        CREATE TABLE index_meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
        INSERT INTO index_meta VALUES ('schema_version', '1');
        CREATE TABLE files (
          path TEXT PRIMARY KEY,
          absolute_path TEXT NOT NULL,
          root_kind TEXT NOT NULL,
          is_generated INTEGER NOT NULL,
          content_hash TEXT,
          last_modified INTEGER NOT NULL,
          indexed_at INTEGER NOT NULL
        );
        CREATE TABLE resolved_packages (
          name TEXT PRIMARY KEY,
          version TEXT NOT NULL,
          package_uri TEXT NOT NULL,
          root_path TEXT NOT NULL
        );
        CREATE TABLE relationships (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          from_id TEXT NOT NULL,
          to_id TEXT NOT NULL,
          kind TEXT NOT NULL,
          file_path TEXT NOT NULL,
          start_line INTEGER NOT NULL,
          start_column INTEGER NOT NULL,
          offset INTEGER NOT NULL,
          length INTEGER NOT NULL,
          description TEXT
        );
      ''');

        const migrator = DatabaseMigrator();
        migrator.migrate(db);

        final relCols = db
            .select("PRAGMA table_info('relationships');")
            .map((r) => r['name'] as String)
            .toSet();
        expect(relCols, containsAll(['end_line', 'end_column']));

        final resCols = db
            .select("PRAGMA table_info('resolved_packages');")
            .map((r) => r['name'] as String)
            .toSet();
        expect(resCols, containsAll(['source', 'description', 'is_direct']));
      },
    );
  });
}
