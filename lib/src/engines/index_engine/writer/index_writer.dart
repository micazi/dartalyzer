import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../analysis_engine/models/dartalyzer_analysis_snapshot_model.dart';
import '../../project_engine/models/dart_project_snapshot_model.dart';
import '../../shared/enums/processing_status_enum.dart';
import '../../shared/helpers/file_fingerprint_helper.dart';
import '../database/schema.dart';

final _log = Logger('dartalyzer.index.writer');

/// Compiles project and analysis snapshots into SQLite inside an atomic transaction.
final class IndexWriter {
  const IndexWriter();

  /// Atomically populates all tables in [db] with data from [project] and [analysis].
  void writeIndex({
    required Database db,
    required DartalyzerProjectSnapshot project,
    required DartalyzerAnalysisSnapshot analysis,
  }) {
    _log.info('Beginning atomic index compilation for: ${project.name}');
    final now = DateTime.now();

    db.execute('BEGIN IMMEDIATE TRANSACTION;');

    try {
      // 1. Set status to building
      db.execute(
        'INSERT OR REPLACE INTO index_meta (key, value) VALUES (?, ?)',
        ['status', ProcessingStatus.building.name],
      );

      // 2. Clear previous records
      db.execute('DELETE FROM files;');
      db.execute('DELETE FROM declared_dependencies;');
      db.execute('DELETE FROM resolved_packages;');
      db.execute('DELETE FROM symbols;');
      db.execute('DELETE FROM relationships;');
      db.execute('DELETE FROM diagnostics;');
      db.execute('DELETE FROM symbols_fts;');

      // 3. Insert files
      final fileStmt = db.prepare('''
        INSERT INTO files (
          path, absolute_path, root_kind, is_generated,
          content_hash, last_modified, indexed_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?)
      ''');

      for (final file in project.sourceFiles) {
        int mtime = 0;
        String? hash;
        try {
          final f = File(file.absolutePath);
          if (f.existsSync()) {
            mtime = f.lastModifiedSync().millisecondsSinceEpoch;
            hash = FileFingerprintHelper.computeHash(f);
          }
        } catch (_) {}

        fileStmt.execute([
          file.relativePath,
          file.absolutePath,
          file.rootKind.name,
          file.isGenerated ? 1 : 0,
          hash,
          mtime,
          now.millisecondsSinceEpoch,
        ]);
      }
      fileStmt.close();

      // 4. Insert declared dependencies
      final depStmt = db.prepare('''
        INSERT OR REPLACE INTO declared_dependencies (
          name, scope, source, version_constraint, declared_path
        ) VALUES (?, ?, ?, ?, ?)
      ''');

      for (final dep in project.dependencies) {
        depStmt.execute([
          dep.name,
          dep.scope.name,
          dep.source.name,
          dep.versionConstraint?.toString(),
          dep.declaredPath,
        ]);
      }
      depStmt.close();

      // 5. Insert resolved packages
      if (project.resolvedDependencies != null) {
        final resStmt = db.prepare('''
          INSERT OR REPLACE INTO resolved_packages (
            name, version, source, description, is_direct
          ) VALUES (?, ?, ?, ?, ?)
        ''');

        for (final res in project.resolvedDependencies!) {
          resStmt.execute([
            res.name,
            res.version,
            res.source,
            jsonEncode(res.description),
            res.isDirect ? 1 : 0,
          ]);
        }
        resStmt.close();
      }

      // 6. Insert symbols and index in FTS5
      final symStmt = db.prepare('''
        INSERT OR REPLACE INTO symbols (
          id, name, kind, file_path, parent_id, is_public,
          is_static, is_abstract, is_const, is_final, return_type,
          type_signature, type_parameters, parameters, doc_comment,
          annotations, start_line, start_column, end_line,
          end_column, offset, length
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ''');

      final ftsStmt = db.prepare('''
        INSERT INTO symbols_fts (id, name, type_signature, doc_comment)
        VALUES (?, ?, ?, ?)
      ''');

      for (final sym in analysis.symbols) {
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

        ftsStmt.execute([
          sym.id.canonicalValue,
          indexedName,
          sym.typeSignature ?? '',
          sym.docComment ?? '',
        ]);
      }
      symStmt.close();
      ftsStmt.close();

      // 7. Insert relationships
      final relStmt = db.prepare('''
        INSERT INTO relationships (
          from_id, to_id, kind, file_path, start_line,
          start_column, end_line, end_column, offset, length, description
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ''');

      for (final rel in analysis.relationships) {
        final relFilePath =
            (rel.location?.filePath != null &&
                rel.location!.filePath.isNotEmpty)
            ? rel.location!.filePath
            : (rel.fromId.filePath.isNotEmpty ? rel.fromId.filePath : null);
        if (relFilePath == null) continue;

        relStmt.execute([
          rel.fromId.canonicalValue,
          rel.toId.canonicalValue,
          rel.kind.label,
          relFilePath,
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

      // 8. Insert compiler diagnostics
      final diagStmt = db.prepare('''
        INSERT INTO diagnostics (
          code, message, severity, file_path, start_line,
          start_column, end_line, end_column, correction
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
      ''');

      for (final diag in analysis.diagnostics) {
        diagStmt.execute([
          diag.code,
          diag.message,
          diag.severity.name,
          diag.location.filePath,
          diag.location.startLine,
          diag.location.startColumn,
          diag.location.endLine,
          diag.location.endColumn,
          diag.correction,
        ]);
      }
      diagStmt.close();

      // 9. Update metadata
      final metaStmt = db.prepare('''
        INSERT OR REPLACE INTO index_meta (key, value) VALUES (?, ?)
      ''');

      metaStmt.execute([
        'schema_version',
        IndexSchema.currentVersion.toString(),
      ]);
      metaStmt.execute(['project_name', project.name]);
      metaStmt.execute(['generation_id', analysis.metadata.generationId]);
      metaStmt.execute([
        'input_fingerprint',
        FileFingerprintHelper.computeManifestFingerprint(project.rootPath),
      ]);
      metaStmt.execute(['engine_version', analysis.metadata.engineVersion]);
      metaStmt.execute(['freshness', analysis.metadata.freshness.name]);
      metaStmt.execute(['completeness', analysis.metadata.completeness.name]);
      metaStmt.execute(['indexed_at', now.toIso8601String()]);
      metaStmt.execute(['file_count', project.sourceFiles.length.toString()]);
      metaStmt.execute(['symbol_count', analysis.symbols.length.toString()]);
      metaStmt.execute([
        'relationship_count',
        analysis.relationships.length.toString(),
      ]);
      metaStmt.execute([
        'diagnostic_count',
        analysis.diagnostics.length.toString(),
      ]);
      if (analysis.unanalyzedFiles.isNotEmpty) {
        metaStmt.execute([
          'unanalyzed_files',
          jsonEncode(analysis.unanalyzedFiles),
        ]);
      }

      // Finally, set status to ready
      metaStmt.execute(['status', ProcessingStatus.ready.name]);
      metaStmt.close();

      db.execute('COMMIT;');
      _log.info(
        'Index transaction committed successfully: '
        '${analysis.symbols.length} symbols, '
        '${analysis.relationships.length} relationships, '
        '${analysis.diagnostics.length} diagnostics',
      );
    } catch (e) {
      _log.severe('Index transaction failed: $e, rolling back');
      db.execute('ROLLBACK;');
      rethrow;
    }
  }

  static String _splitCamelCase(String text) {
    return text.replaceAllMapped(
      RegExp(r'(?<=[a-z0-9])(?=[A-Z])|(?<=[A-Z])(?=[A-Z][a-z])'),
      (m) => ' ',
    );
  }
}
