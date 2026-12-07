import 'dart:async';

/// Coalesces rapid burst events into debounced batches using a sliding window timer.
final class Debouncer {
  final Duration duration;
  final void Function(Set<String> paths) onDebounce;

  final Set<String> _pendingPaths = {};
  Timer? _timer;

  Debouncer({
    this.duration = const Duration(milliseconds: 250),
    required this.onDebounce,
  });

  /// Adds a single path to the debounced batch and resets the sliding window.
  void add(String path) {
    _pendingPaths.add(path);
    _resetTimer();
  }

  /// Adds multiple paths to the debounced batch and resets the sliding window.
  void addAll(Iterable<String> paths) {
    _pendingPaths.addAll(paths);
    _resetTimer();
  }

  void _resetTimer() {
    _timer?.cancel();
    _timer = Timer(duration, _fire);
  }

  void _fire() {
    if (_pendingPaths.isEmpty) return;
    final pathsToDispatch = Set<String>.from(_pendingPaths);
    _pendingPaths.clear();
    _timer = null;
    onDebounce(pathsToDispatch);
  }

  /// Immediately triggers the debounced action if any paths are pending.
  void flush() {
    if (_timer != null) {
      _timer?.cancel();
      _fire();
    }
  }

  /// Cancels any active timer and clears accumulated paths.
  void cancel() {
    _timer?.cancel();
    _timer = null;
    _pendingPaths.clear();
  }
}
