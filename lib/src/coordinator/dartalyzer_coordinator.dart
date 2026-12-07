import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../engines/analysis_engine/analysis_engine.dart';
import '../engines/analysis_engine/helpers/dart_sdk_locator_helper.dart';
import '../engines/analysis_engine/models/dartalyzer_analysis_snapshot_model.dart';
import '../engines/index_engine/contracts/dartalyzer_index_contract.dart';
import '../engines/index_engine/database/database_connection_manager.dart';
import '../engines/index_engine/index_engine.dart';
import '../engines/index_engine/query/sqlite_index.dart';
import '../engines/project_engine/models/dart_project_snapshot_model.dart';
import '../engines/project_engine/project_engine.dart';
import '../engines/shared/enums/completeness_enum.dart';
import '../engines/shared/enums/freshness_enum.dart';
import '../engines/shared/enums/processing_status_enum.dart';
import '../engines/shared/helpers/file_fingerprint_helper.dart';
import '../engines/shared/helpers/file_policy_helper.dart';
import '../engines/shared/helpers/generated_file_classifier_helper.dart';
import '../engines/shared/helpers/path_helper.dart';
import '../engines/shared/models/coordinator_status_model.dart';
import '../engines/shared/models/dartalyzer_config_model.dart';
import '../engines/shared/models/dartalyzer_exception_model.dart';
import '../engines/shared/models/index_status_model.dart';
import '../engines/shared/models/snapshot_metadata_model.dart';
import 'clean_result.dart';
import 'documentation/documentation_service.dart';
import 'index_result.dart';
import 'lock/writer_lock.dart';
import 'orchestration_result.dart';
import 'queue/reconciliation_queue.dart';
import 'reconciliation_result.dart';
import 'watcher/filesystem_watcher.dart';

final _log = Logger('dartalyzer.coordinator');

/// Primary public coordinator for Dartalyzer.
///
/// Encapsulates Engine 1 (Project Engine), Engine 2 (Analysis Engine),
/// and Engine 3 (Index Engine), providing unified in-memory, persistent,
/// and reactive workflows for developer tooling, CLI, and MCP servers.
final class DartalyzerCoordinator {
  DartalyzerProjectSnapshot _projectSnapshot;
  DartalyzerAnalysisSnapshot? _analysisSnapshot;

  DartalyzerConfig _config;
  ProjectFilePolicy _policy;
  GeneratedFileClassifier _classifier;
  bool? _analysisIncludeGenerated;
  bool _analysisIsPartial = false;
  bool _isCleaning = false;

  ReconciliationQueue? _reconciliationQueue;
  ReactiveSession? _activeSession;
  AnalysisContextCollection? _analysisCollection;
  bool _isClosed = false;

  AnalysisContextCollection _getOrCreateAnalysisCollection() {
    return _analysisCollection ??= AnalysisContextCollection(
      includedPaths: [_projectSnapshot.rootPath],
      sdkPath: DartSdkLocator.requireSdkPath(
        projectRoot: _projectSnapshot.rootPath,
      ),
    );
  }

  DartalyzerCoordinator._({
    required this._projectSnapshot,
    DartalyzerConfig? config,
    ProjectFilePolicy? policy,
    GeneratedFileClassifier? classifier,
  }) : _config = config ?? const DartalyzerConfig(),
       _policy = policy ?? const DefaultFilePolicy(),
       _classifier = classifier ?? const GeneratedFileClassifier.defaults();

  /// Project configuration options.
  DartalyzerConfig get config => _config;

  /// Current project structure and dependency topology snapshot (Engine 1).
  DartalyzerProjectSnapshot get projectSnapshot => _projectSnapshot;

  /// Current semantic code intelligence snapshot (Engine 2), if analyzed.
  DartalyzerAnalysisSnapshot? get analysisSnapshot => _analysisSnapshot;

  /// The active freshness and completeness metadata.
  SnapshotMetadata get metadata {
    if (_analysisSnapshot != null) {
      if (_analysisSnapshot!.metadata.inputFingerprint ==
          _projectSnapshot.metadata.inputFingerprint) {
        return _analysisSnapshot!.metadata;
      }
      return _analysisSnapshot!.metadata.copyWith(freshness: Freshness.stale);
    }
    return _projectSnapshot.metadata;
  }

  /// Absolute path to the project root directory.
  String get rootPath => _projectSnapshot.rootPath;

  /// Name of the project.
  String get name => _projectSnapshot.name;

  /// Whether this coordinator has been closed.
  bool get isClosed => _isClosed;

  void _checkOpen() {
    if (_isClosed) {
      throw CoordinatorException(
        path: rootPath,
        message: 'Cannot perform operations on a closed DartalyzerCoordinator.',
      );
    }
    if (_isCleaning) {
      throw CoordinatorException(
        path: rootPath,
        message: 'Cannot perform operations while cleanup is in progress.',
      );
    }
  }

  bool _isAnalysisSnapshotCompatible({required bool includeGenerated}) {
    if (_analysisSnapshot == null) return false;
    if (_analysisSnapshot!.metadata.inputFingerprint !=
        _projectSnapshot.metadata.inputFingerprint) {
      return false;
    }
    if (_analysisIsPartial) return false;
    if (_analysisIncludeGenerated != includeGenerated) return false;
    return true;
  }

  /// Opens and initializes project coordination for the given directory [path].
  ///
  /// Loads `.dartalyzer/config.json` if available, or falls back to sensible defaults.
  static Future<DartalyzerCoordinator> open(
    String path, {
    ProjectFilePolicy? policy,
    GeneratedFileClassifier? classifier,
    DartalyzerConfig? config,
  }) async {
    _log.info('Opening coordinator for: $path');
    final effectiveConfig = config ?? DartalyzerConfig.loadOrCreate(path);
    final effectivePolicy = policy ?? effectiveConfig.toFilePolicy();
    final effectiveClassifier =
        classifier ?? effectiveConfig.toGeneratedClassifier();

    final project = await DartalyzerProject.open(
      path,
      policy: effectivePolicy,
      classifier: effectiveClassifier,
    );

    return DartalyzerCoordinator._(
      projectSnapshot: project.snapshot,
      config: effectiveConfig,
      policy: effectivePolicy,
      classifier: effectiveClassifier,
    );
  }

  /// Initializes the Dartalyzer directory structure and starter configuration
  /// for [path] without performing expensive analysis or indexing.
  ///
  /// Validates existing or specified configuration.
  static Future<DartalyzerCoordinator> initialize(
    String path, {
    DartalyzerConfig? config,
    bool overwriteConfig = false,
  }) async {
    _log.info('Initializing Dartalyzer for: $path');
    final configPath = DartalyzerConfig.resolveConfigPath(path);
    final configFile = File(configPath);

    DartalyzerConfig effectiveConfig;
    if (!configFile.existsSync() || overwriteConfig) {
      effectiveConfig = config ?? DartalyzerConfig.defaults;
      effectiveConfig.saveToDirectory(path);
    } else {
      effectiveConfig = DartalyzerConfig.loadOrCreate(path);
    }

    return open(path, config: effectiveConfig);
  }

  /// Initializes or updates the project configuration file `.dartalyzer/config.json`.
  Future<void> initConfig({
    DartalyzerConfig? config,
    bool overwrite = false,
  }) async {
    _checkOpen();
    final configFile = File(DartalyzerConfig.resolveConfigPath(rootPath));
    if (!configFile.existsSync() || overwrite) {
      final toSave = config ?? _config;
      toSave.saveToDirectory(rootPath);
      _config = toSave;
      _policy = toSave.toFilePolicy();
      _classifier = toSave.toGeneratedClassifier();
    }
  }

  // ─── 1. In-Memory Operations ──────────────────────────────────────────

  /// Analyzes the project's Dart source code using Engine 2.
  ///
  /// Can be restricted to specific [targetFiles] (accepts relative or absolute paths).
  Future<DartalyzerAnalysisSnapshot> analyze({
    bool includeGenerated = false,
    List<String>? targetFiles,
  }) async {
    _checkOpen();

    List<String>? normalizedTargets;
    if (targetFiles != null && targetFiles.isNotEmpty) {
      normalizedTargets = targetFiles
          .map((t) => PathHelper.toProjectRelative(t, projectRoot: rootPath))
          .toList();
    }

    final hadCollection = _analysisCollection != null;
    final collection = _getOrCreateAnalysisCollection();
    if (hadCollection) {
      try {
        final context = collection.contextFor(_projectSnapshot.rootPath);
        final targets =
            normalizedTargets ??
            _projectSnapshot.sourceFiles.map((f) => f.relativePath).toList();
        for (final rel in targets) {
          final absPath = p.isAbsolute(rel) ? rel : p.join(rootPath, rel);
          context.changeFile(absPath);
        }
        await context.applyPendingFileChanges();
      } catch (e, st) {
        _log.warning(
          'Failed to apply pending file changes before analysis',
          e,
          st,
        );
      }
    }

    final snapshot = await DartalyzerAnalysisEngine.analyze(
      _projectSnapshot,
      includeGenerated: includeGenerated,
      targetFiles: normalizedTargets,
      collection: collection,
    );
    _analysisSnapshot = snapshot;
    _analysisIncludeGenerated = includeGenerated;
    _analysisIsPartial =
        normalizedTargets != null && normalizedTargets.isNotEmpty;
    return snapshot;
  }

  /// Reconciles in-memory state with current disk inputs, running only stale stages.
  ///
  /// Does NOT write to or mutate the persistent SQLite index.
  Future<OrchestrationResult> refresh({bool force = false}) async {
    _checkOpen();
    final stopwatch = Stopwatch()..start();
    final updated = <String>[];
    final skipped = <String>[];
    final failed = <String>[];

    try {
      // 1. Project discovery stage
      final reproject = await DartalyzerProject.open(
        _projectSnapshot.rootPath,
        policy: _policy,
        classifier: _classifier,
      );

      final projectChanged =
          force ||
          reproject.snapshot.metadata.inputFingerprint !=
              _projectSnapshot.metadata.inputFingerprint;

      if (projectChanged) {
        _projectSnapshot = reproject.snapshot;
        updated.add('project_engine');
      } else {
        skipped.add('project_engine');
      }

      // 2. Analysis stage
      if (projectChanged || _analysisSnapshot == null || force) {
        try {
          final effectiveGen =
              _analysisIncludeGenerated ?? _config.includeGenerated;
          _analysisSnapshot = await DartalyzerAnalysisEngine.analyze(
            _projectSnapshot,
            includeGenerated: effectiveGen,
            collection: _getOrCreateAnalysisCollection(),
          );
          _analysisIncludeGenerated = effectiveGen;
          _analysisIsPartial = false;
          updated.add('analysis_engine');
        } catch (e) {
          failed.add('analysis_engine: $e');
          if (_analysisSnapshot != null) {
            _analysisSnapshot = DartalyzerAnalysisSnapshot(
              projectSnapshot: _projectSnapshot,
              symbols: _analysisSnapshot!.symbols,
              relationships: _analysisSnapshot!.relationships,
              diagnostics: _analysisSnapshot!.diagnostics,
              createdAt: _analysisSnapshot!.createdAt,
              unanalyzedFiles: _analysisSnapshot!.unanalyzedFiles,
              metadata: _analysisSnapshot!.metadata.copyWith(
                freshness: Freshness.stale,
                operationalErrors: [
                  ..._analysisSnapshot!.metadata.operationalErrors,
                  e.toString(),
                ],
              ),
            );
          }
        }
      } else {
        skipped.add('analysis_engine');
      }

      stopwatch.stop();

      final completeness =
          _analysisSnapshot?.completeness ?? _projectSnapshot.completeness;
      final freshness = (failed.isEmpty && _analysisSnapshot != null)
          ? Freshness.current
          : Freshness.stale;

      return OrchestrationResult(
        isSuccess: failed.isEmpty,
        freshness: freshness,
        completeness: completeness,
        updatedStages: updated,
        skippedStages: skipped,
        failedStages: failed,
        elapsed: stopwatch.elapsed,
      );
    } catch (e) {
      stopwatch.stop();
      failed.add('coordinator: $e');

      return OrchestrationResult(
        isSuccess: false,
        freshness: Freshness.stale,
        completeness: Completeness.empty,
        updatedStages: updated,
        skippedStages: skipped,
        failedStages: failed,
        elapsed: stopwatch.elapsed,
      );
    }
  }

  // ─── 2. Persistent Index Operations ───────────────────────────────────

  /// Inspects the current status and health of the persistent index
  /// without triggering rebuilds or creating missing database files.
  ///
  /// When [verifyFreshness] is `true`, compares live disk manifest and source
  /// file fingerprints against the committed SQLite index without mutating it.
  Future<IndexStatus> getIndexStatus({bool verifyFreshness = false}) async {
    _checkOpen();
    final dbPath = DatabaseConnectionManager.resolveDatabasePath(rootPath);
    if (!File(dbPath).existsSync()) {
      return IndexStatus.missing();
    }

    try {
      final index = await DartalyzerIndexEngine.open(rootPath);
      try {
        final meta = index.metadata;
        if (meta.status == ProcessingStatus.missing) {
          return IndexStatus.missing();
        }

        final effectiveFreshness =
            verifyFreshness && meta.status == ProcessingStatus.ready
            ? await _computeLiveFreshness(index, meta)
            : meta.freshness;

        // Count records using typed index statistics API
        final stats = await index.getStatistics();

        return IndexStatus(
          exists: true,
          status: meta.status,
          freshness: effectiveFreshness,
          completeness: meta.completeness,
          generationId: meta.generationId,
          lastCommittedAt: meta.timestamp,
          fileCount: stats.fileCount,
          symbolCount: stats.symbolCount,
          relationshipCount: stats.relationshipCount,
          diagnosticCount: stats.diagnosticCount,
          operationalErrors: meta.operationalErrors,
        );
      } finally {
        await index.close();
      }
    } catch (e) {
      return IndexStatus(
        exists: true,
        status: ProcessingStatus.failed,
        freshness: Freshness.stale,
        completeness: Completeness.empty,
        operationalErrors: [e.toString()],
      );
    }
  }

  Future<Freshness> _computeLiveFreshness(
    SqliteIndex index,
    SnapshotMetadata meta,
  ) async {
    if (meta.freshness == Freshness.stale) {
      return Freshness.stale;
    }

    final currentManifestFingerprint =
        FileFingerprintHelper.computeManifestFingerprint(rootPath);
    if (meta.inputFingerprint.isNotEmpty &&
        meta.inputFingerprint != currentManifestFingerprint) {
      return Freshness.stale;
    }

    final project = await DartalyzerProject.open(
      _projectSnapshot.rootPath,
      policy: _policy,
      classifier: _classifier,
    );
    final delta = FileFingerprintHelper.computeDelta(
      db: index.database,
      diskFiles: project.snapshot.sourceFiles,
    );
    return delta.hasChanges ? Freshness.stale : Freshness.current;
  }

  /// Explicitly creates or rebuilds the persistent SQLite index (Engine 3).
  Future<DartalyzerIndex> buildIndex({bool includeGenerated = false}) async {
    _checkOpen();

    // 1. Reset any active reconciliation queue before acquiring WriterLock
    if (_reconciliationQueue != null) {
      await _reconciliationQueue!.close();
      _reconciliationQueue = null;
    }

    return WriterLock.runExclusive(rootPath, () async {
      // 2. Refresh project snapshot to ensure it is current against disk
      final reproject = await DartalyzerProject.open(
        _projectSnapshot.rootPath,
        policy: _policy,
        classifier: _classifier,
      );
      _projectSnapshot = reproject.snapshot;

      // 3. Validate analysis snapshot compatibility
      final DartalyzerAnalysisSnapshot analysis;
      if (_isAnalysisSnapshotCompatible(includeGenerated: includeGenerated)) {
        analysis = _analysisSnapshot!;
      } else {
        analysis = await analyze(includeGenerated: includeGenerated);
      }

      return DartalyzerIndexEngine.build(
        project: _projectSnapshot,
        analysis: analysis,
      );
    });
  }

  /// Opens an existing persistent SQLite index (Engine 3).
  ///
  /// Throws [IndexNotFoundException] if the index has not been built yet.
  Future<DartalyzerIndex> openIndex() async {
    _checkOpen();
    return DartalyzerIndexEngine.open(_projectSnapshot.rootPath);
  }

  /// Authoritatively reconciles on-disk files against the persistent SQLite index.
  ///
  /// Compares live disk SHA-256 hashes against SQLite records, evaluates semantic
  /// declaration diffs in Engine 2 to expand or confine affected scopes, validates
  /// inputs prior to commit, and atomically updates SQLite.
  ///
  /// Accepts [pathHints] as project-relative or absolute paths.
  Future<ReconciliationResult> reconcile({
    List<String>? pathHints,
    bool force = false,
  }) async {
    _checkOpen();

    List<String>? normalizedHints;
    if (pathHints != null && pathHints.isNotEmpty) {
      normalizedHints = pathHints
          .map((p) => PathHelper.toProjectRelative(p, projectRoot: rootPath))
          .toList();
    }

    if (_reconciliationQueue == null) {
      final index = await openIndex();
      _reconciliationQueue = ReconciliationQueue(
        projectRoot: _projectSnapshot.rootPath,
        index: index,
        analysisCollection: _getOrCreateAnalysisCollection(),
        onRecreateCollection: () {
          _analysisCollection = AnalysisContextCollection(
            includedPaths: [_projectSnapshot.rootPath],
            sdkPath: DartSdkLocator.requireSdkPath(
              projectRoot: _projectSnapshot.rootPath,
            ),
          );
          return _analysisCollection!;
        },
        policyProvider: () => _policy,
        classifierProvider: () => _classifier,
        includeGeneratedProvider: () =>
            _analysisIncludeGenerated ?? _config.includeGenerated,
      );
    }

    return _reconciliationQueue!.schedule(
      pathHints: normalizedHints,
      force: force,
    );
  }

  /// Starts a continuous background watching session.
  ///
  /// Listens to filesystem events in the project, debounces rapid bursts,
  /// and automatically triggers authoritative reconciliation.
  Future<ReactiveSession> watch({
    Duration debounceDuration = const Duration(milliseconds: 250),
  }) async {
    _checkOpen();

    // Close any previous active session if running
    if (_activeSession != null && !_activeSession!.isClosed) {
      await _activeSession!.close();
    }

    final watcher = ProjectFilesystemWatcher(
      projectRoot: _projectSnapshot.rootPath,
      debounceDuration: debounceDuration,
      reconcileAction: (hints) => reconcile(pathHints: hints),
    );

    final session = await watcher.start();
    _activeSession = session;
    return session;
  }

  // ─── 3. Unified High-Level Operations ─────────────────────────────────

  /// Primary user-facing indexing operation.
  ///
  /// Automatically determines the appropriate action:
  /// - If the persistent index does not exist or [force] is true, executes a full build.
  /// - If an index already exists, authoritatively reconciles on-disk changes.
  ///
  /// Never discards a valid index before a replacement is safely committed.
  Future<IndexResult> index({
    bool force = false,
    bool? includeGenerated,
    List<String>? pathHints,
  }) async {
    _checkOpen();
    final effectiveIncludeGen = includeGenerated ?? _config.includeGenerated;
    final dbPath = DatabaseConnectionManager.resolveDatabasePath(rootPath);
    final dbExists = File(dbPath).existsSync();

    if (!dbExists || force) {
      final stopwatch = Stopwatch()..start();
      final kind = !dbExists
          ? IndexOperationKind.initialBuild
          : IndexOperationKind.fullRebuild;
      _log.info('Executing index (${kind.name}) for: $rootPath');

      // 1. Reset any active reconciliation queue before acquiring WriterLock
      if (_reconciliationQueue != null) {
        await _reconciliationQueue!.close();
        _reconciliationQueue = null;
      }

      late final DartalyzerAnalysisSnapshot analysis;
      late final SnapshotMetadata meta;

      await WriterLock.runExclusive(rootPath, () async {
        // 2. Refresh project snapshot to ensure it is current against disk
        final reproject = await DartalyzerProject.open(
          _projectSnapshot.rootPath,
          policy: _policy,
          classifier: _classifier,
        );
        _projectSnapshot = reproject.snapshot;

        // 3. Validate analysis snapshot compatibility
        if (_isAnalysisSnapshotCompatible(
          includeGenerated: effectiveIncludeGen,
        )) {
          analysis = _analysisSnapshot!;
        } else {
          analysis = await analyze(includeGenerated: effectiveIncludeGen);
        }

        final indexInstance = await DartalyzerIndexEngine.build(
          project: _projectSnapshot,
          analysis: analysis,
        );
        try {
          meta = indexInstance.metadata;
        } finally {
          await indexInstance.close();
        }
      });
      stopwatch.stop();

      // Automatically generate documentation if configured
      if (_config.generateDocumentation) {
        try {
          await const DocumentationService().generateDocs(
            project: _projectSnapshot,
            analysis: analysis,
          );
        } catch (e) {
          _log.warning('Documentation generation failed after index build: $e');
        }
      }

      return IndexResult(
        isSuccess: meta.status == ProcessingStatus.ready,
        operationKind: kind,
        updatedFiles: _projectSnapshot.sourceFiles
            .map((f) => f.relativePath)
            .toList(),
        deletedFiles: const [],
        metadata: meta,
        elapsed: stopwatch.elapsed,
      );
    }

    if (includeGenerated != null) {
      _analysisIncludeGenerated = includeGenerated;
    }

    // Incremental reconciliation on existing index
    final reconResult = await reconcile(pathHints: pathHints, force: false);

    // Update documentation if configured and files were updated/deleted
    if (_config.generateDocumentation &&
        (reconResult.updatedFiles.isNotEmpty ||
            reconResult.deletedFiles.isNotEmpty)) {
      try {
        final reproject = await DartalyzerProject.open(
          _projectSnapshot.rootPath,
          policy: _policy,
          classifier: _classifier,
        );
        _projectSnapshot = reproject.snapshot;
        await writeDocumentation(includeGenerated: effectiveIncludeGen);
      } catch (e) {
        _log.warning('Documentation generation failed after reconcile: $e');
      }
    }

    return IndexResult.fromReconciliation(reconResult);
  }

  /// Generates human-readable documentation under `.dartalyzer/docs/`.
  ///
  /// Generated documents:
  /// - `README.md`: Index of documentation and summary.
  /// - `project.md`: Project summary, manifest details, SDK constraints.
  /// - `structure.md`: Source root hierarchy and discovered Dart files.
  /// - `dependencies.md`: Declared dependencies and resolved packages.
  /// - `analysis.md`: Symbol metrics, call graphs, type hierarchies, and diagnostics.
  Future<DocumentationResult> writeDocumentation({
    String? outputDirectory,
    bool? includeGenerated,
  }) async {
    _checkOpen();
    final effectiveIncludeGen =
        includeGenerated ??
        _analysisIncludeGenerated ??
        _config.includeGenerated;

    // Ensure we have a compatible, current analysis snapshot
    DartalyzerAnalysisSnapshot analysis;
    if (_isAnalysisSnapshotCompatible(includeGenerated: effectiveIncludeGen)) {
      analysis = _analysisSnapshot!;
    } else {
      try {
        analysis = await analyze(includeGenerated: effectiveIncludeGen);
      } catch (e) {
        throw CoordinatorException(
          path: rootPath,
          message:
              'Cannot generate documentation: project analysis failed ($e).',
          cause: e,
        );
      }
    }

    final resolvedOutDir = outputDirectory != null
        ? (p.isAbsolute(outputDirectory)
              ? outputDirectory
              : p.normalize(p.join(rootPath, outputDirectory)))
        : null;

    const docService = DocumentationService();
    return docService.generateDocs(
      project: _projectSnapshot,
      analysis: analysis,
      outputDirectory: resolvedOutDir,
    );
  }

  /// Reports unified operational status across configuration, project discovery,
  /// and the persistent SQLite index.
  Future<DartalyzerStatus> status() async {
    _checkOpen();
    final indexStatus = await getIndexStatus();
    return DartalyzerStatus.inspect(
      projectRoot: rootPath,
      projectName: name,
      config: _config,
      indexStatus: indexStatus,
    );
  }

  /// Safely terminates active resources and removes generated index/cache data
  /// under `.dart_tool/dartalyzer/`.
  ///
  /// If [includeDocs] is true, also removes `.dartalyzer/docs/`.
  /// Preserves `.dartalyzer/config.json` and all project source files.
  Future<CleanResult> clean({bool includeDocs = false}) async {
    _checkOpen();
    if (_isCleaning) {
      throw CoordinatorException(
        path: rootPath,
        message: 'Cleanup is already in progress.',
      );
    }
    _isCleaning = true;
    _log.info('Cleaning generated Dartalyzer artifacts for: $rootPath');

    try {
      // 1. Safely stop active watcher session if running
      if (_activeSession != null && !_activeSession!.isClosed) {
        await _activeSession!.close();
        _activeSession = null;
      }

      // 2. Safely close active reconciliation queue and connection
      if (_reconciliationQueue != null) {
        await _reconciliationQueue!.close();
        _reconciliationQueue = null;
      }
      _analysisCollection = null;
      _analysisSnapshot = null;

      // 3. Safely remove .dart_tool/dartalyzer directory under writer.lock
      final removedPaths = <String>[];
      final dbPath = DatabaseConnectionManager.resolveDatabasePath(rootPath);
      final indexDir = Directory(p.dirname(dbPath));
      final cleanedIndex = await WriterLock.cleanLockedDirectory(rootPath);
      if (cleanedIndex) {
        removedPaths.add(indexDir.path);
      }

      // 4. Optionally remove .dartalyzer/docs directory
      var cleanedDocs = false;
      if (includeDocs) {
        final docsDir = Directory(p.join(rootPath, '.dartalyzer', 'docs'));
        if (docsDir.existsSync()) {
          docsDir.deleteSync(recursive: true);
          cleanedDocs = true;
          removedPaths.add(docsDir.path);
        }
      }

      return CleanResult(
        cleanedIndex: cleanedIndex,
        cleanedDocs: cleanedDocs,
        removedPaths: removedPaths,
      );
    } finally {
      _isCleaning = false;
    }
  }

  /// Closes the coordinator and all coordinator-managed resources.
  Future<void> close() async {
    if (_isClosed) return;
    _isClosed = true;

    _log.info('Closing coordinator for: $rootPath');
    if (_activeSession != null && !_activeSession!.isClosed) {
      await _activeSession!.close();
      _activeSession = null;
    }

    if (_reconciliationQueue != null) {
      await _reconciliationQueue!.close();
      _reconciliationQueue = null;
    }

    _analysisCollection = null;
  }
}
