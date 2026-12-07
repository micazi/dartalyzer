import 'dart:async';

import '../../coordinator/dartalyzer_coordinator.dart';
import '../../coordinator/index_result.dart';
import '../../engines/index_engine/contracts/dartalyzer_index_contract.dart';
import '../../engines/project_engine/models/dart_project_snapshot_model.dart';
import '../../engines/shared/enums/processing_status_enum.dart';
import '../../engines/shared/models/coordinator_status_model.dart';
import '../../engines/shared/models/dartalyzer_exception_model.dart';
import '../../engines/shared/models/index_status_model.dart';
import 'mcp_freshness_metadata.dart';

/// Serialized, long-lived MCP session wrapper around [DartalyzerCoordinator].
///
/// Ensures all index status checks, read queries, reconciliations, and teardown
/// execute sequentially without racing on SQLite or analyzer handles.
final class McpProjectSession {
  final DartalyzerCoordinator _coordinator;

  Future<void> _operationChain = Future<void>.value();
  bool _isClosing = false;
  bool _isClosed = false;
  Future<void>? _closeFuture;

  McpProjectSession._(this._coordinator);

  /// Opens a [DartalyzerCoordinator] for [projectPath] and wraps it in a session.
  static Future<McpProjectSession> open(String projectPath) async {
    final coordinator = await DartalyzerCoordinator.open(projectPath);
    return McpProjectSession._(coordinator);
  }

  /// Wraps an existing [DartalyzerCoordinator] instance.
  factory McpProjectSession.forCoordinator(DartalyzerCoordinator coordinator) {
    return McpProjectSession._(coordinator);
  }

  /// Canonical root path of the coordinated project.
  String get projectPath => _coordinator.rootPath;

  /// Whether this session has been closed or is currently closing.
  bool get isClosed => _isClosed || _isClosing || _coordinator.isClosed;

  void _checkOpen() {
    if (_isClosing || _isClosed || _coordinator.isClosed) {
      throw CoordinatorException(
        path: _coordinator.rootPath,
        message: 'MCP project session is closed.',
      );
    }
  }

  Future<T> _enqueue<T>(Future<T> Function() action) {
    _checkOpen();
    final completer = Completer<T>();
    final next = _operationChain.then((_) async {
      try {
        _checkOpen();
        final result = await action();
        if (!completer.isCompleted) {
          completer.complete(result);
        }
      } catch (e, st) {
        if (!completer.isCompleted) {
          completer.completeError(e, st);
        }
      }
    });
    _operationChain = next.catchError((Object _, StackTrace _) {});
    return completer.future;
  }

  /// Inspects persistent index status, verifying live disk freshness by default.
  Future<IndexStatus> getIndexStatus({bool verifyFreshness = true}) {
    return _enqueue(
      () => _coordinator.getIndexStatus(verifyFreshness: verifyFreshness),
    );
  }

  /// Inspects unified coordinator and index status.
  Future<DartalyzerStatus> getStatus({bool verifyFreshness = true}) {
    return _enqueue(() async {
      final indexStatus = await _coordinator.getIndexStatus(
        verifyFreshness: verifyFreshness,
      );
      return DartalyzerStatus.inspect(
        projectRoot: _coordinator.rootPath,
        projectName: _coordinator.name,
        config: _coordinator.config,
        indexStatus: indexStatus,
      );
    });
  }

  /// Returns the current [DartalyzerProjectSnapshot].
  Future<DartalyzerProjectSnapshot> getProjectSnapshot() {
    return _enqueue(() async => _coordinator.projectSnapshot);
  }

  /// Opens the persistent [DartalyzerIndex] in read mode with live freshness
  /// metadata and executes [action], closing the index handle afterwards.
  ///
  /// Throws [IndexNotFoundException] when the index has not been built yet, or
  /// [IndexCorruptException] when the index is in a failed state. Never mutates
  /// SQLite during read operations.
  Future<T> withIndex<T>(
    Future<T> Function(DartalyzerIndex index, McpIndexFreshness freshness)
    action,
  ) {
    return _enqueue(() async {
      final status = await _coordinator.getIndexStatus(verifyFreshness: true);
      if (!status.exists || status.status == ProcessingStatus.missing) {
        throw IndexNotFoundException(path: _coordinator.rootPath);
      }
      if (status.status == ProcessingStatus.failed) {
        final detail = status.operationalErrors.isNotEmpty
            ? status.operationalErrors.join('; ')
            : 'Index is in a failed or corrupt state.';
        throw IndexCorruptException(
          path: _coordinator.rootPath,
          message: detail,
        );
      }

      final freshness = McpIndexFreshness.fromIndexStatus(status);
      final index = await _coordinator.openIndex();
      try {
        return await action(index, freshness);
      } finally {
        await index.close();
      }
    });
  }

  /// Builds a missing index or authoritatively reconciles an existing index
  /// via [DartalyzerCoordinator.index].
  Future<IndexResult> reconcile({
    List<String>? pathHints,
    bool force = false,
    bool? includeGenerated,
  }) {
    return _enqueue(() async {
      final result = await _coordinator.index(
        force: force,
        includeGenerated: includeGenerated,
        pathHints: pathHints,
      );
      if (!result.isSuccess && !result.wasObsolete) {
        throw CoordinatorException(
          path: _coordinator.rootPath,
          message: result.errorMessage ?? 'Index reconciliation failed.',
        );
      }
      return result;
    });
  }

  /// Idempotently drains in-flight session operations and closes the coordinator.
  Future<void> close() {
    return _closeFuture ??= _performClose();
  }

  Future<void> _performClose() async {
    if (_isClosed) return;
    _isClosing = true;
    await _operationChain;
    _isClosed = true;
    await _coordinator.close();
  }
}
