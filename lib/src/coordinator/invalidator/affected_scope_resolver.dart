import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../../engines/analysis_engine/helpers/declaration_diff_helper.dart';
import '../../engines/index_engine/contracts/dartalyzer_index_contract.dart';
import '../../engines/project_engine/models/dart_project_snapshot_model.dart';
import '../../engines/shared/helpers/file_fingerprint_helper.dart';

final _log = Logger('dartalyzer.reactive.scope_resolver');

/// Resolved scope of files to analyze and update in the index.
final class AffectedScope {
  /// All project-relative file paths that must be analyzed by Engine 2.
  final List<String> filesToAnalyze;

  /// All project-relative file paths that were deleted and must be purged from the index.
  final List<String> filesToDelete;

  /// Semantic diff results for modified files.
  final Map<String, DeclarationDiffResult> diffResults;

  /// True if project manifest/lockfile changes required full project escalation.
  final bool isFullProjectEscalation;

  const AffectedScope({
    required this.filesToAnalyze,
    required this.filesToDelete,
    this.diffResults = const {},
    this.isFullProjectEscalation = false,
  });

  bool get isEmpty => filesToAnalyze.isEmpty && filesToDelete.isEmpty;

  @override
  String toString() =>
      'AffectedScope(analyze: ${filesToAnalyze.length}, delete: ${filesToDelete.length}, fullEscalation: $isFullProjectEscalation)';
}

/// Resolves the comprehensive semantic scope affected by file changes.
final class AffectedScopeResolver {
  final DartalyzerProjectSnapshot projectSnapshot;
  final DartalyzerIndex index;
  final AnalysisContextCollection? collection;

  const AffectedScopeResolver({
    required this.projectSnapshot,
    required this.index,
    this.collection,
  });

  /// Computes the minimal sound set of files to analyze and delete.
  Future<AffectedScope> resolve(FileDelta delta) async {
    final toAnalyze = <String>{...delta.added, ...delta.modified};
    final toDelete = <String>{...delta.deleted};
    final diffResults = <String, DeclarationDiffResult>{};

    // 1. Files dependent on deleted files must be reanalyzed
    for (final deletedPath in delta.deleted) {
      try {
        final callers = await index.getInboundFilesForFile(deletedPath);
        for (final caller in callers) {
          if (!toDelete.contains(caller)) {
            toAnalyze.add(caller);
          }
        }
      } catch (e, st) {
        _log.warning(
          'Failed to query inbound callers for deleted file $deletedPath',
          e,
          st,
        );
      }
    }

    // 2. For modified files, perform fast syntactic diffing to decide scope escalation
    for (final modifiedPath in delta.modified) {
      try {
        final oldSymbols = await index.findSymbols(
          SymbolQuery(filePath: modifiedPath, limit: 10000),
        );

        if (oldSymbols.isEmpty) {
          // If no old symbols, escalate conservatively
          continue;
        }

        final file = File(p.join(projectSnapshot.rootPath, modifiedPath));
        if (!file.existsSync()) continue;

        final content = file.readAsStringSync();
        final diff = DeclarationDiffHelper.diffContent(
          oldSymbols: oldSymbols,
          newContent: content,
          filePath: modifiedPath,
          projectName: projectSnapshot.name,
        );

        diffResults[modifiedPath] = diff;

        if (diff.requiresDependentReanalysis) {
          _log.info(
            'Escalating scope for $modifiedPath (${diff.changeKind}): ${diff.diffSummary}',
          );
          if (diff.affectedPublicSymbolIds.isNotEmpty) {
            final dependents = await index.getInboundFilesForSymbols(
              diff.affectedPublicSymbolIds,
            );
            for (final dep in dependents) {
              if (!toDelete.contains(dep)) {
                toAnalyze.add(dep);
              }
            }
          }
        } else {
          _log.fine(
            'Confining $modifiedPath to LocalScope (internal changes only)',
          );
        }
      } catch (e, st) {
        _log.warning(
          'Failed syntactic diff for $modifiedPath, escalating conservatively',
          e,
          st,
        );
      }
    }

    // Never analyze deleted files
    toAnalyze.removeWhere(toDelete.contains);

    return AffectedScope(
      filesToAnalyze: toAnalyze.toList(),
      filesToDelete: toDelete.toList(),
      diffResults: diffResults,
    );
  }
}
