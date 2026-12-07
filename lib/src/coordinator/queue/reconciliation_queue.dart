import 'dart:async';
import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../../engines/analysis_engine/analysis_engine.dart';
import '../../engines/analysis_engine/models/dartalyzer_analysis_snapshot_model.dart';
import '../../engines/index_engine/contracts/dartalyzer_index_contract.dart';
import '../../engines/index_engine/query/sqlite_index.dart';
import '../../engines/project_engine/models/project_source_file_model.dart';
import '../../engines/project_engine/project_engine.dart';
import '../../engines/shared/enums/completeness_enum.dart';
import '../../engines/shared/enums/freshness_enum.dart';
import '../../engines/shared/enums/processing_status_enum.dart';
import '../../engines/shared/helpers/file_fingerprint_helper.dart';
import '../../engines/shared/helpers/file_policy_helper.dart';
import '../../engines/shared/helpers/generated_file_classifier_helper.dart';
import '../../engines/shared/models/snapshot_metadata_model.dart';
import '../invalidator/affected_scope_resolver.dart';
import '../lock/writer_lock.dart';
import '../reconciliation_result.dart';

final _log = Logger('dartalyzer.reactive.queue');

/// Serialized single-writer queue managing authoritative reconciliation runs.
///
/// Guarantees that at most one reconciliation pipeline executes at any time.
/// Overlapping triggers and incoming file events coalesce into follow-up passes.
final class ReconciliationQueue {
  final String projectRoot;
  final DartalyzerIndex index;
  AnalysisContextCollection? analysisCollection;
  final AnalysisContextCollection Function()? onRecreateCollection;
  final ProjectFilePolicy Function()? policyProvider;
  final GeneratedFileClassifier Function()? classifierProvider;
  final bool Function()? includeGeneratedProvider;

  bool _isRunning = false;
  bool _hasPendingWork = false;
  bool _forcePending = false;
  final Set<String> _pendingDirtyPaths = {};
  Completer<ReconciliationResult>? _pendingCompleter;

  ReconciliationQueue({
    required this.projectRoot,
    required this.index,
    this.analysisCollection,
    this.onRecreateCollection,
    this.policyProvider,
    this.classifierProvider,
    this.includeGeneratedProvider,
  });

  /// Closes resources owned by this queue, including the database connection.
  Future<void> close() async {
    while (_isRunning) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    await index.close();
  }

  /// Schedules an authoritative reconciliation pass.
  ///
  /// If a job is already in progress, coalesces [pathHints] and [force] into a pending
  /// job and returns a future completing when the system stabilizes.
  Future<ReconciliationResult> schedule({
    List<String>? pathHints,
    bool force = false,
  }) async {
    if (pathHints != null) _pendingDirtyPaths.addAll(pathHints);
    if (force) _forcePending = true;

    if (_isRunning) {
      _log.fine('Reconciliation already running; coalescing request');
      _hasPendingWork = true;
      _pendingCompleter ??= Completer<ReconciliationResult>();
      return _pendingCompleter!.future;
    }

    _isRunning = true;
    try {
      final currentHints = _pendingDirtyPaths.toList();
      final currentForce = _forcePending;
      _pendingDirtyPaths.clear();
      _forcePending = false;

      final result = await _executeWithLock(
        pathHints: currentHints.isEmpty ? null : currentHints,
        force: currentForce,
      );

      // If run aborted due to obsolete inputs, automatically schedule follow-up
      if (result.wasObsolete) {
        _hasPendingWork = true;
      }

      return result;
    } finally {
      _isRunning = false;
      if (_hasPendingWork) {
        _hasPendingWork = false;
        final nextHints = _pendingDirtyPaths.toList();
        final nextForce = _forcePending;
        _pendingDirtyPaths.clear();
        _forcePending = false;

        final completer = _pendingCompleter;
        _pendingCompleter = null;

        schedule(pathHints: nextHints, force: nextForce).then(
          (res) => completer?.complete(res),
          onError: (err, st) => completer?.completeError(err, st),
        );
      }
    }
  }

  Future<ReconciliationResult> _executeWithLock({
    List<String>? pathHints,
    bool force = false,
  }) {
    return WriterLock.runExclusive(
      projectRoot,
      () => _executeReconciliation(pathHints: pathHints, force: force),
    );
  }

  /// Core authoritative reconciliation pipeline.
  Future<ReconciliationResult> _executeReconciliation({
    List<String>? pathHints,
    bool force = false,
  }) async {
    final stopwatch = Stopwatch()..start();
    final currentMeta = index.metadata;

    try {
      _log.info('Starting authoritative reconciliation pass (force: $force)');

      // 1. Authoritative Disk Delta
      final project = await DartalyzerProject.open(
        projectRoot,
        policy: policyProvider?.call(),
        classifier: classifierProvider?.call(),
      );
      final projectSnapshot = project.snapshot;
      final diskFiles = projectSnapshot.sourceFiles;
      final diskMap = {for (final f in diskFiles) f.relativePath: f};

      final sqliteIndex = index as SqliteIndex;
      final delta = force
          ? FileDelta(
              added: const [],
              modified: diskFiles.map((f) => f.relativePath).toList(),
              deleted: const [],
            )
          : FileFingerprintHelper.computeDelta(
              db: sqliteIndex.database,
              diskFiles: diskFiles,
              hintPaths: pathHints,
            );

      final currentManifestFingerprint =
          FileFingerprintHelper.computeManifestFingerprint(projectRoot);
      final manifestChanged =
          currentMeta.inputFingerprint.isNotEmpty &&
          currentMeta.inputFingerprint != currentManifestFingerprint;

      if (!delta.hasChanges && !manifestChanged && !force) {
        _log.fine('Disk state matches SQLite index; clean state');
        if (currentMeta.freshness != Freshness.current ||
            currentMeta.status != ProcessingStatus.ready) {
          final cleanMeta = currentMeta.copyWith(
            freshness: Freshness.current,
            status: ProcessingStatus.ready,
            operationalErrors: const [],
            timestamp: DateTime.now(),
          );
          await index.updateMetadata(cleanMeta);
          return ReconciliationResult(
            isSuccess: true,
            metadata: cleanMeta,
            elapsed: stopwatch.elapsed,
          );
        }
        return ReconciliationResult(
          isSuccess: true,
          metadata: currentMeta,
          elapsed: stopwatch.elapsed,
        );
      }

      // 2. Pre-apply delta file changes to persistent analysis context if active
      if (analysisCollection != null) {
        try {
          final context = analysisCollection!.contextFor(projectRoot);
          for (final relPath in [...delta.added, ...delta.modified]) {
            final file = diskMap[relPath];
            if (file != null) {
              context.changeFile(file.absolutePath);
            }
          }
          for (final delPath in delta.deleted) {
            final absPath = p.normalize(p.join(projectRoot, delPath));
            context.changeFile(absPath);
          }
          await context.applyPendingFileChanges();
        } catch (e, st) {
          _log.warning(
            'Failed to apply pending file changes in context; resetting collection',
            e,
            st,
          );
          if (onRecreateCollection != null) {
            analysisCollection = onRecreateCollection!();
          }
        }
      }

      // 3. Affected Scope Resolution
      final AffectedScope scope;
      if (manifestChanged || force) {
        _log.info(
          'Manifest changed or force requested; escalating to full project',
        );
        scope = AffectedScope(
          filesToAnalyze: diskFiles.map((f) => f.relativePath).toList(),
          filesToDelete: delta.deleted,
          isFullProjectEscalation: true,
        );
      } else {
        scope = await AffectedScopeResolver(
          projectSnapshot: projectSnapshot,
          index: index,
          collection: analysisCollection,
        ).resolve(delta);
      }

      if (scope.isEmpty) {
        return ReconciliationResult(
          isSuccess: true,
          metadata: currentMeta,
          elapsed: stopwatch.elapsed,
        );
      }

      // 4. Pre-Analysis Disk Hash Snapshot
      final inputHashesAtStart = <String, String>{};
      for (final relPath in scope.filesToAnalyze) {
        final file = diskMap[relPath];
        if (file != null) {
          inputHashesAtStart[file.absolutePath] =
              FileFingerprintHelper.computeHash(File(file.absolutePath));
        }
      }

      // 5. Execute Analysis for Target Scope with resilience retry
      final effectiveIncludeGenerated =
          includeGeneratedProvider?.call() ?? false;
      DartalyzerAnalysisSnapshot analysisSnapshot;
      try {
        analysisSnapshot = await DartalyzerAnalysisEngine.analyze(
          projectSnapshot,
          includeGenerated: effectiveIncludeGenerated,
          targetFiles: scope.filesToAnalyze,
          collection: analysisCollection,
        );
      } catch (e, st) {
        _log.warning(
          'Analysis failed with active collection; retrying with fresh collection',
          e,
          st,
        );
        if (onRecreateCollection != null) {
          analysisCollection = onRecreateCollection!();
          analysisSnapshot = await DartalyzerAnalysisEngine.analyze(
            projectSnapshot,
            includeGenerated: effectiveIncludeGenerated,
            targetFiles: scope.filesToAnalyze,
            collection: analysisCollection,
          );
        } else {
          rethrow;
        }
      }

      // 5. Directive 3: Pre-Commit Input Validation
      bool isObsolete = false;
      for (final entry in inputHashesAtStart.entries) {
        final file = File(entry.key);
        if (!file.existsSync() ||
            FileFingerprintHelper.computeHash(file) != entry.value) {
          isObsolete = true;
          break;
        }
      }

      if (isObsolete) {
        _log.warning(
          'Pre-commit validation failed: files on disk changed during analysis. Aborting commit.',
        );
        // Do not corrupt committed SQLite metadata; leave last valid generation intact
        return ReconciliationResult(
          isSuccess: false,
          wasObsolete: true,
          metadata: currentMeta,
          elapsed: stopwatch.elapsed,
          errorMessage:
              'Files on disk changed during analysis; update aborted.',
        );
      }

      // 6. Directive 4: Engine 3 Atomic Incremental Update
      final targetSourceFiles = scope.filesToAnalyze
          .map((p) => diskMap[p])
          .whereType<ProjectSourceFile>()
          .toList();

      final newGenerationId = 'gen_${DateTime.now().millisecondsSinceEpoch}';

      // Completeness preservation: If index was already complete and no unanalyzed files occurred,
      // the index remains complete.
      final wasAlreadyComplete =
          currentMeta.completeness == Completeness.complete;
      final isFullOrAll =
          scope.isFullProjectEscalation ||
          scope.filesToAnalyze.length == diskFiles.length;
      final isNowComplete =
          (wasAlreadyComplete || isFullOrAll) &&
          analysisSnapshot.unanalyzedFiles.isEmpty;

      final newMeta = SnapshotMetadata(
        generationId: newGenerationId,
        inputFingerprint: currentManifestFingerprint,
        engineVersion: currentMeta.engineVersion,
        status: ProcessingStatus.ready,
        freshness: Freshness.current,
        completeness: isNowComplete
            ? Completeness.complete
            : Completeness.partial,
        timestamp: DateTime.now(),
        unanalyzedFiles: const [],
      );

      await index.applyIncrementalUpdate(
        updatedSourceFiles: targetSourceFiles,
        updatedAnalysis: analysisSnapshot,
        newMetadata: newMeta,
        deletedFiles: scope.filesToDelete,
        updatedDependencies: manifestChanged
            ? projectSnapshot.dependencies
            : null,
      );

      _log.info(
        'Authoritative reconciliation completed successfully in '
        '${stopwatch.elapsed.inMilliseconds}ms. Updated: ${scope.filesToAnalyze.length}, '
        'Deleted: ${scope.filesToDelete.length}',
      );

      return ReconciliationResult(
        isSuccess: true,
        updatedFiles: scope.filesToAnalyze,
        deletedFiles: scope.filesToDelete,
        metadata: newMeta,
        elapsed: stopwatch.elapsed,
      );
    } catch (e, st) {
      _log.severe('Reconciliation failed with error', e, st);
      // Do not mutate SQLite committed metadata on failure; preserve last valid generation
      return ReconciliationResult(
        isSuccess: false,
        metadata: currentMeta,
        elapsed: stopwatch.elapsed,
        errorMessage: e.toString(),
      );
    }
  }
}
