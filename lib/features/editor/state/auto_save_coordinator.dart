import 'dart:async';

import '../../../core/models/page_elements.dart';

/// Persists the latest [PageContent] snapshot for a page within a notebook.
typedef SavePageFn = Future<void> Function(
  String notebookId,
  String pageId,
  PageContent content,
);

typedef _PageKey = (String notebookId, String pageId);

class _PendingWrite {
  const _PendingWrite({
    required this.notebookId,
    required this.pageId,
    required this.content,
    required this.version,
  });

  final String notebookId;
  final String pageId;
  final PageContent content;
  final int version;
}

/// Debounces dirty page snapshots and serializes disk flushes safely.
class AutoSaveCoordinator {
  AutoSaveCoordinator({
    required this.onSave,
    this.debounceDuration = const Duration(milliseconds: 500),
    this.onError,
  });

  final SavePageFn onSave;
  final Duration debounceDuration;
  final void Function(Object error, StackTrace stackTrace)? onError;

  final Map<_PageKey, _PendingWrite> _pending = <_PageKey, _PendingWrite>{};
  final Map<_PageKey, int> _latestVersion = <_PageKey, int>{};

  Timer? _debounceTimer;
  Future<void>? _inFlight;
  int _nextVersion = 0;
  bool _disposed = false;

  /// Whether at least one dirty page snapshot is waiting to be persisted.
  bool get hasPendingWrites => _pending.isNotEmpty;

  /// Records the latest [content] for `(notebookId, pageId)` and restarts the debounce timer.
  void markDirty({
    required String notebookId,
    required String pageId,
    required PageContent content,
  }) {
    if (_disposed) {
      return;
    }

    final key = (notebookId, pageId);
    final version = ++_nextVersion;
    _latestVersion[key] = version;
    _pending[key] = _PendingWrite(
      notebookId: notebookId,
      pageId: pageId,
      content: content,
      version: version,
    );

    _debounceTimer?.cancel();
    _debounceTimer = Timer(debounceDuration, () {
      if (_disposed) {
        return;
      }
      unawaited(flushNow());
    });
  }

  /// Cancels any pending debounce timer and sequentially flushes queued writes.
  Future<void> flushNow() {
    _debounceTimer?.cancel();
    _debounceTimer = null;

    if (_pending.isEmpty) {
      return _inFlight ?? Future<void>.value();
    }

    final previous = _inFlight;
    final current = _runSerialized(previous);
    _inFlight = current;
    return current.whenComplete(() {
      if (identical(_inFlight, current)) {
        _inFlight = null;
      }
    });
  }

  Future<void> _runSerialized(Future<void>? previous) async {
    if (previous != null) {
      try {
        await previous;
      } catch (_) {
        // Keep the serialized flush chain healthy after any prior failure.
      }
    }
    await _drainPending();
  }

  Future<void> _drainPending() async {
    if (_pending.isEmpty) {
      return;
    }

    final batch = _pending.values.toList(growable: false);
    _pending.clear();

    for (final entry in batch) {
      final key = (entry.notebookId, entry.pageId);
      try {
        await onSave(entry.notebookId, entry.pageId, entry.content);
        if (!_pending.containsKey(key) &&
            _latestVersion[key] == entry.version) {
          _latestVersion.remove(key);
        }
      } catch (error, stackTrace) {
        // Restore failed snapshot only if no newer markDirty superseded this key.
        if (!_pending.containsKey(key) &&
            _latestVersion[key] == entry.version) {
          _pending[key] = entry;
        }
        onError?.call(error, stackTrace);
      }
    }
  }

  /// Discards any pending snapshot for `(notebookId, pageId)` without flushing.
  void discardPage({
    required String notebookId,
    required String pageId,
  }) {
    final key = (notebookId, pageId);
    _pending.remove(key);
    _latestVersion.remove(key);
    if (_pending.isEmpty) {
      _debounceTimer?.cancel();
      _debounceTimer = null;
    }
  }

  /// Marks this coordinator disposed, cancelling timers and ignoring future edits.
  void dispose() {
    _disposed = true;
    _debounceTimer?.cancel();
    _debounceTimer = null;
  }
}
