/// SQLite schema definitions and constants for Engine 3 (Index Engine).
abstract final class IndexSchema {
  /// Current database schema version.
  static const int currentVersion = 2;

  /// Default database relative path under project root.
  static const String databasePath = '.dart_tool/dartalyzer/index.db';

  /// SQL table creation statements.
  static const String createTablesSql = '''
-- 1. Index metadata & status tracking
CREATE TABLE IF NOT EXISTS index_meta (
    key TEXT PRIMARY KEY,
    value TEXT NOT NULL
);

-- 2. Discovered project source files
CREATE TABLE IF NOT EXISTS files (
    path TEXT PRIMARY KEY,
    absolute_path TEXT NOT NULL,
    root_kind TEXT NOT NULL,
    is_generated INTEGER NOT NULL,
    content_hash TEXT,
    last_modified INTEGER NOT NULL,
    indexed_at INTEGER NOT NULL
);

-- 3. Declared dependencies (from pubspec.yaml)
CREATE TABLE IF NOT EXISTS declared_dependencies (
    name TEXT PRIMARY KEY,
    scope TEXT NOT NULL,
    source TEXT NOT NULL,
    version_constraint TEXT,
    declared_path TEXT
);

-- 4. Resolved packages (from pubspec.lock & package_config.json)
CREATE TABLE IF NOT EXISTS resolved_packages (
    name TEXT PRIMARY KEY,
    version TEXT NOT NULL,
    source TEXT NOT NULL,
    description TEXT NOT NULL,
    is_direct INTEGER NOT NULL
);

-- 5. Dart symbols
CREATE TABLE IF NOT EXISTS symbols (
    id TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    kind TEXT NOT NULL,
    file_path TEXT NOT NULL,
    parent_id TEXT,
    is_public INTEGER NOT NULL,
    is_static INTEGER NOT NULL,
    is_abstract INTEGER NOT NULL,
    is_const INTEGER NOT NULL,
    is_final INTEGER NOT NULL,
    return_type TEXT,
    type_signature TEXT,
    type_parameters TEXT,
    parameters TEXT,
    doc_comment TEXT,
    annotations TEXT,
    start_line INTEGER NOT NULL,
    start_column INTEGER NOT NULL,
    end_line INTEGER NOT NULL,
    end_column INTEGER NOT NULL,
    offset INTEGER NOT NULL,
    length INTEGER NOT NULL,
    FOREIGN KEY(file_path) REFERENCES files(path) ON DELETE CASCADE,
    FOREIGN KEY(parent_id) REFERENCES symbols(id) ON DELETE CASCADE
);

-- 6. Discrete relationship occurrences
CREATE TABLE IF NOT EXISTS relationships (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    from_id TEXT NOT NULL,
    to_id TEXT NOT NULL,
    kind TEXT NOT NULL,
    file_path TEXT NOT NULL,
    start_line INTEGER NOT NULL,
    start_column INTEGER NOT NULL,
    end_line INTEGER NOT NULL,
    end_column INTEGER NOT NULL,
    offset INTEGER NOT NULL,
    length INTEGER NOT NULL,
    description TEXT,
    FOREIGN KEY(file_path) REFERENCES files(path) ON DELETE CASCADE
);


-- 7. Compiler diagnostics
CREATE TABLE IF NOT EXISTS diagnostics (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    code TEXT NOT NULL,
    message TEXT NOT NULL,
    severity TEXT NOT NULL,
    file_path TEXT NOT NULL,
    start_line INTEGER NOT NULL,
    start_column INTEGER NOT NULL,
    end_line INTEGER NOT NULL,
    end_column INTEGER NOT NULL,
    correction TEXT,
    FOREIGN KEY(file_path) REFERENCES files(path) ON DELETE CASCADE
);

-- 8. Lexical Full-Text Search (FTS5)
CREATE VIRTUAL TABLE IF NOT EXISTS symbols_fts USING fts5(
    id UNINDEXED,
    name,
    type_signature,
    doc_comment,
    tokenize = 'porter unicode61'
);

-- Indexes for performance
CREATE INDEX IF NOT EXISTS idx_symbols_name ON symbols(name);
CREATE INDEX IF NOT EXISTS idx_symbols_file ON symbols(file_path);
CREATE INDEX IF NOT EXISTS idx_symbols_kind ON symbols(kind);
CREATE INDEX IF NOT EXISTS idx_symbols_parent ON symbols(parent_id);

CREATE INDEX IF NOT EXISTS idx_rel_from ON relationships(from_id, kind);
CREATE INDEX IF NOT EXISTS idx_rel_to ON relationships(to_id, kind);
CREATE INDEX IF NOT EXISTS idx_rel_kind ON relationships(kind);
CREATE INDEX IF NOT EXISTS idx_rel_file ON relationships(file_path);

CREATE INDEX IF NOT EXISTS idx_diag_file ON diagnostics(file_path);
CREATE INDEX IF NOT EXISTS idx_diag_severity ON diagnostics(severity);
''';
}
