import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../analysis_engine/models/dartalyzer_analysis_snapshot_model.dart';
import '../../project_engine/models/dart_dependency_model.dart';
import '../../project_engine/models/project_source_file_model.dart';
import '../../shared/helpers/file_fingerprint_helper.dart';
import '../../shared/models/snapshot_metadata_model.dart';

final _log = Logger('dartalyzer.index.incremental_updater');

/// Performs atomic, incremental replacement of indexed files, symbols, relationships,
/// diagnostics, and FTS5 entries in SQLite.
final class IncrementalIndexUpdater {
  const IncrementalIndexUpdater();

  /// Atomically updates indexed records for [updatedSourceFiles] and removes [deletedFiles].
  void update({
    required Database db,
    required List<ProjectSourceFile> updatedSourceFiles,
    required DartalyzerAnalysisSnapshot updatedAnalysis,
    required SnapshotMetadata newMetadata,
    List<String> deletedFiles = const [],
    List<DartDependency>? updatedDependencies,
  }) {
    final allAffectedPaths = {
      ...updatedSourceFiles.map((f) => f.relativePath),
      ...deletedFiles,
    };

    if (allAffectedPaths.isEmpty && updatedDependencies == null) {
      _log.fine('No affected paths or dependencies for incremental update');
      return;
    }

    _log.info(
      'Beginning atomic incremental update: ${updatedSourceFiles.length} updated, '
      '${deletedFiles.length} deleted',
    );

    db.execute('PRAGMA foreign_keys = ON;');
    db.execute('BEGIN IMMEDIATE TRANSACTION;');

    try {
      // 1. Explicitly clean up FTS5 rows (virtual tables don't support foreign key cascades)
      final ftsDeleteStmt = db.prepare('''
        DELETE FROM symbols_fts WHERE id IN (
          SELECT id FROM symbols WHERE file_path = ?
        )
      ''');
      for (final path in allAffectedPaths) {
        ftsDeleteStmt.execute([path]);
      }
      ftsDeleteStmt.close();

      // 2. Cascade delete from files table
      final fileDeleteStmt = db.prepare('DELETE FROM files WHERE path = ?;');
      for (final path in allAffectedPaths) {
        fileDeleteStmt.execute([path]);
      }
      fileDeleteStmt.close();

      // 4. Insert fresh file records
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final fileInsertStmt = db.prepare('''
        INSERT OR REPLACE INTO files (
          path, absolute_path, root_kind, is_generated,
          content_hash, last_modified, indexed_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?)
      ''');

      for (final file in updatedSourceFiles) {
        int mtime = 0;
        String? hash;
        try {
          final f = File(file.absolutePath);
          if (f.existsSync()) {
            mtime = f.lastModifiedSync().millisecondsSinceEpoch;
            hash = FileFingerprintHelper.computeHash(f);
          }
        } catch (_) {}

        fileInsertStmt.execute([
          file.relativePath,
          file.absolutePath,
          file.rootKind.name,
          file.isGenerated ? 1 : 0,
          hash,
          mtime,
          nowMs,
        ]);
      }
      fileInsertStmt.close();

      // Filter symbols/relationships/diagnostics strictly to updated files
      final updatedPathsSet = updatedSourceFiles
          .map((f) => f.relativePath)
          .toSet();

      // 5. Insert updated symbols and FTS5 entries
      final symStmt = db.prepare('''
        INSERT OR REPLACE INTO symbols (
          id, name, kind, file_path, parent_id, is_public,
          is_static, is_abstract, is_const, is_final, return_type,
          type_signature, type_parameters, parameters, doc_comment,
          annotations, start_line, start_column, end_line, end_column,
          offset, length
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ''');

      final ftsInsertStmt = db.prepare('''
        INSERT INTO symbols_fts (id, name, type_signature, doc_comment)
        VALUES (?, ?, ?, ?)
      ''');

      for (final sym in updatedAnalysis.symbols) {
        if (!updatedPathsSet.contains(sym.relativePath)) continue;

        symStmt.execute([
          sym.id.canonicalValue,
          sym.name,
          sym.kind.label,
          sym.relativePath,
          sym.parentId?.canonicalValue,
          sym.isPublic ? 1 : 0,
          sym.isStatic ? 1 : 0,
          sym.isAbstract ? 1 : 0,
          sym.isConst ? 1 : 0,
          sym.isFinal ? 1 : 0,
          sym.returnType,
          sym.typeSignature,
          sym.typeParameters.isEmpty ? null : jsonEncode(sym.typeParameters),
          sym.parameters.isEmpty ? null : jsonEncode(sym.parameters),
          sym.docComment,
          sym.annotations.isEmpty ? null : jsonEncode(sym.annotations),
          sym.location.startLine,
          sym.location.startColumn,
          sym.location.endLine,
          sym.location.endColumn,
          sym.location.offset,
          sym.location.length,
        ]);

        final splitName = _splitCamelCase(sym.name);
        final indexedName = splitName != sym.name
            ? '${sym.name} $splitName'
            : sym.name;

        ftsInsertStmt.execute([
          sym.id.canonicalValue,
          indexedName,
          sym.typeSignature,
          sym.docComment,
        ]);
      }
      symStmt.close();
      ftsInsertStmt.close();

      // 6. Insert updated relationships
      final relStmt = db.prepare('''
        INSERT INTO relationships (
          from_id, to_id, kind, file_path, start_line,
          start_column, end_line, end_column, offset, length, description
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ''');

      for (final rel in updatedAnalysis.relationships) {
        final filePath =
            (rel.location?.filePath != null &&
                rel.location!.filePath.isNotEmpty)
            ? rel.location!.filePath
            : (rel.fromId.filePath.isNotEmpty ? rel.fromId.filePath : null);
        if (filePath == null || !updatedPathsSet.contains(filePath)) continue;

        relStmt.execute([
          rel.fromId.canonicalValue,
          rel.toId.canonicalValue,
          rel.kind.label,
          filePath,
          rel.location?.startLine ?? 0,
          rel.location?.startColumn ?? 0,
          rel.location?.endLine ?? (rel.location?.startLine ?? 0),
          rel.location?.endColumn ?? (rel.location?.startColumn ?? 0),
          rel.location?.offset ?? 0,
          rel.location?.length ?? 0,
          rel.description,
        ]);
      }
      relStmt.close();

      // Clean up dangling relationships pointing from deleted symbols or targeting
      // genuinely deleted project-local symbols while preserving relationships
      // targeting dart:* SDK and external package symbols.
      final localPkgPrefix = 'package:${updatedAnalysis.projectSnapshot.name}/';
      db.execute(
        '''
        DELETE FROM relationships 
        WHERE from_id NOT IN (SELECT id FROM symbols)
           OR (
             substr(to_id, 1, ?) = ?
             AND to_id NOT IN (SELECT id FROM symbols)
           );
        ''',
        [localPkgPrefix.length, localPkgPrefix],
      );

      // 7. Insert updated diagnostics
      final diagStmt = db.prepare('''
        INSERT INTO diagnostics (
          code, message, severity, file_path, start_line,
          start_column, end_line, end_column, correction
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
      ''');

      for (final diag in updatedAnalysis.diagnostics) {
        final filePath = diag.location.filePath;
        if (!updatedPathsSet.contains(filePath)) continue;

        diagStmt.execute([
          diag.code,
          diag.message,
          diag.severity.name,
          filePath,
          diag.location.startLine,
          diag.location.startColumn,
          diag.location.endLine,
          diag.location.endColumn,
          diag.correction,
        ]);
      }
      diagStmt.close();

      // 8. Update declared dependencies if provided
      if (updatedDependencies != null) {
        db.execute('DELETE FROM declared_dependencies;');
        final depStmt = db.prepare('''
          INSERT OR REPLACE INTO declared_dependencies (
            name, scope, source, version_constraint, declared_path
          ) VALUES (?, ?, ?, ?, ?)
        ''');
        for (final dep in updatedDependencies) {
          depStmt.execute([
            dep.name,
            dep.scope.name,
            dep.source.name,
            dep.versionConstraint?.toString(),
            dep.declaredPath,
          ]);
        }
        depStmt.close();
      }

      // 9. Atomically update metadata
      _writeMetadata(db, newMetadata);

      db.execute('COMMIT;');
      _log.info('Atomic incremental update committed successfully.');
    } catch (e, st) {
      db.execute('ROLLBACK;');
      _log.severe('Incremental update failed; rolled back transaction', e, st);
      rethrow;
    }
  }

  /// Writes snapshot metadata records to the `index_meta` table.
  static void writeMetadata(Database db, SnapshotMetadata metadata) {
    db.execute('BEGIN IMMEDIATE TRANSACTION;');
    try {
      _writeMetadata(db, metadata);
      db.execute('COMMIT;');
    } catch (e) {
      db.execute('ROLLBACK;');
      rethrow;
    }
  }

  static void _writeMetadata(Database db, SnapshotMetadata metadata) {
    final metaStmt = db.prepare('''
      INSERT OR REPLACE INTO index_meta (key, value) VALUES (?, ?)
    ''');

    metaStmt.execute(['generation_id', metadata.generationId]);
    metaStmt.execute(['input_fingerprint', metadata.inputFingerprint]);
    metaStmt.execute(['engine_version', metadata.engineVersion]);
    metaStmt.execute(['freshness', metadata.freshness.name]);
    metaStmt.execute(['completeness', metadata.completeness.name]);
    metaStmt.execute(['status', metadata.status.name]);
    metaStmt.execute(['indexed_at', metadata.timestamp.toIso8601String()]);
    if (metadata.unanalyzedFiles.isNotEmpty) {
      metaStmt.execute([
        'unanalyzed_files',
        jsonEncode(metadata.unanalyzedFiles),
      ]);
    } else {
      metaStmt.execute(['unanalyzed_files', '[]']);
    }
    if (metadata.operationalErrors.isNotEmpty) {
      metaStmt.execute([
        'operational_errors',
        jsonEncode(metadata.operationalErrors),
      ]);
    }

    metaStmt.close();
  }

  static String _splitCamelCase(String text) {
    return text.replaceAllMapped(
      RegExp(r'(?<=[a-z0-9])(?=[A-Z])|(?<=[A-Z])(?=[A-Z][a-z])'),
      (m) => ' ',
    );
  }
}
