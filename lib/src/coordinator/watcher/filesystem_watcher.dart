import 'dart:async';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:watcher/watcher.dart';

import '../events/reactive_events.dart';
import '../queue/debouncer.dart';
import '../reconciliation_result.dart';

final _log = Logger('dartalyzer.reactive.watcher');

/// An active continuous background watching session.
final class ReactiveSession {
  final Stream<ReactiveEvent> events;
  final Future<void> Function() onClose;
  bool _isClosed = false;

  ReactiveSession({required this.events, required this.onClose});

  bool get isClosed => _isClosed;

  /// Shuts down the filesystem watcher and event streams cleanly.
  Future<void> close() async {
    if (!_isClosed) {
      _isClosed = true;
      await onClose();
    }
  }
}

/// Lightweight filesystem watcher that acts as a wake-up trigger
/// for the authoritative reconciliation pipeline.
final class ProjectFilesystemWatcher {
  final String projectRoot;
  final Future<ReconciliationResult> Function(List<String> hints)
  reconcileAction;
  final Duration debounceDuration;

  final StreamController<ReactiveEvent> _eventController =
      StreamController<ReactiveEvent>.broadcast();
  late final Debouncer _debouncer;
  StreamSubscription<WatchEvent>? _subscription;
  DirectoryWatcher? _watcher;
  bool _isClosed = false;

  ProjectFilesystemWatcher({
    required this.projectRoot,
    required this.reconcileAction,
    this.debounceDuration = const Duration(milliseconds: 250),
  }) {
    _debouncer = Debouncer(
      duration: debounceDuration,
      onDebounce: _onDebouncedPaths,
    );
  }

  /// The broadcast stream of typed reactive events.
  Stream<ReactiveEvent> get events => _eventController.stream;

  /// Starts listening to disk events.
  Future<ReactiveSession> start() async {
    _log.info('Starting filesystem watcher for $projectRoot');

    _watcher = DirectoryWatcher(projectRoot);
    _subscription = _watcher!.events.listen(
      _handleRawWatchEvent,
      onError: (err, st) {
        _log.warning('Watcher error', err, st);
      },
    );

    try {
      await _watcher!.ready;
    } catch (e, st) {
      _log.warning('Watcher ready failed', e, st);
    }

    return ReactiveSession(events: events, onClose: close);
  }

  void _handleRawWatchEvent(WatchEvent event) {
    if (_isClosed) return;

    final relPath = p.relative(event.path, from: projectRoot);

    // Filter out internal and metadata directories to avoid feedback loops
    if (_shouldIgnore(relPath)) {
      return;
    }

    _log.finest('Watcher event (${event.type}): $relPath');
    _debouncer.add(relPath);
  }

  /// Determines if a path should be ignored by the watcher.
  static bool _shouldIgnore(String relPath) {
    final normalized = p.normalize(relPath);
    final segments = p.split(normalized);

    // Never watch dart tool, git, or dartalyzer context outputs
    for (final seg in segments) {
      if (seg == '.dart_tool' ||
          seg == '.git' ||
          seg == '.dartalyzer' ||
          seg.startsWith('.')) {
        return true;
      }
    }

    // Only watch Dart files and package configuration/manifests
    final basename = p.basename(normalized);
    if (basename == 'pubspec.yaml' ||
        basename == 'pubspec.lock' ||
        basename == 'analysis_options.yaml') {
      return false;
    }

    if (basename.endsWith('.dart')) {
      return false;
    }

    return true;
  }

  void _onDebouncedPaths(Set<String> dirtyPaths) async {
    if (_isClosed || dirtyPaths.isEmpty) return;

    final pathList = dirtyPaths.toList();
    _log.info('Debounced file changes triggered: ${pathList.length} files');

    _emitEvent(
      FileChangeDetectedEvent(paths: pathList, timestamp: DateTime.now()),
    );

    _emitEvent(
      ReconciliationStartedEvent(
        pathHints: pathList,
        timestamp: DateTime.now(),
      ),
    );

    try {
      final result = await reconcileAction(pathList);
      if (_isClosed) return;

      if (result.isSuccess) {
        _emitEvent(
          IndexCommittedEvent(
            generationId: result.metadata.generationId,
            updatedFiles: result.updatedFiles,
            deletedFiles: result.deletedFiles,
            elapsed: result.elapsed,
            timestamp: DateTime.now(),
          ),
        );
      } else {
        _emitEvent(
          ReconciliationFailedEvent(
            error: result.errorMessage ?? 'Reconciliation aborted',
            elapsed: result.elapsed,
            timestamp: DateTime.now(),
          ),
        );
      }
    } catch (e) {
      if (!_isClosed) {
        _emitEvent(
          ReconciliationFailedEvent(
            error: e.toString(),
            elapsed: Duration.zero,
            timestamp: DateTime.now(),
          ),
        );
      }
    }
  }

  void _emitEvent(ReactiveEvent event) {
    if (!_isClosed && !_eventController.isClosed) {
      _eventController.add(event);
    }
  }

  /// Stops the watcher and closes all streams.
  Future<void> close() async {
    if (_isClosed) return;
    _isClosed = true;

    _debouncer.cancel();
    await _subscription?.cancel();
    _subscription = null;
    if (!_eventController.isClosed) {
      await _eventController.close();
    }
    _log.info('Filesystem watcher closed for $projectRoot');
  }
}
