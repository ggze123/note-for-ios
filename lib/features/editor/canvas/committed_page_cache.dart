import 'dart:ui' as ui;

/// A cached rasterized page image paired with its revision and density metadata.
class CachedPageEntry {
  CachedPageEntry({
    required this.image,
    required this.contentRevision,
    required this.pixelRatio,
    this.onDispose,
  });

  final ui.Image image;
  final int contentRevision;
  final double pixelRatio;
  final ui.VoidCallback? onDispose;

  bool _disposed = false;

  /// Whether [dispose] has already been called on this entry.
  bool get isDisposed => _disposed;

  /// Disposes the backing [ui.Image] and invokes [onDispose] exactly once.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    try {
      image.dispose();
    } finally {
      onDispose?.call();
    }
  }
}

/// Manages virtualized `[visiblePages ± 1]` raster cache entries and guarantees
/// explicit disposal on replacement, invalidation, eviction, and teardown.
class PageCacheManager {
  static const double _pixelRatioTolerance = 0.01;

  final Map<String, CachedPageEntry> _entries = <String, CachedPageEntry>{};

  /// Number of entries currently stored in the cache.
  int get entryCount => _entries.length;

  /// Returns a valid entry for [pageId], or `null` if missing, disposed, stale,
  /// or rasterized at a different pixel ratio beyond `0.01`.
  CachedPageEntry? getIfValid(
    String pageId,
    int contentRevision,
    double pixelRatio,
  ) {
    final entry = _entries[pageId];
    if (entry == null || entry.isDisposed) return null;
    if (entry.contentRevision != contentRevision) return null;
    if (!pixelRatio.isFinite ||
        (entry.pixelRatio - pixelRatio).abs() > _pixelRatioTolerance) {
      return null;
    }
    return entry;
  }

  /// Stores [entry] for [pageId], disposing any prior non-identical entry.
  void put(String pageId, CachedPageEntry entry) {
    final previous = _entries[pageId];
    _entries[pageId] = entry;
    if (previous != null && !identical(previous, entry)) {
      previous.dispose();
    }
  }

  /// Removes every cached page whose ID is not in [keepPageIds] and returns
  /// them without disposing so callers can defer disposal until after paint.
  List<CachedPageEntry> takeOutside(Set<String> keepPageIds) {
    final removed = <CachedPageEntry>[];
    final toRemove = _entries.keys
        .where((pageId) => !keepPageIds.contains(pageId))
        .toList(growable: false);
    for (final pageId in toRemove) {
      final entry = _entries.remove(pageId);
      if (entry != null) {
        removed.add(entry);
      }
    }
    return removed;
  }

  /// Removes every cached entry and returns them without disposing so callers
  /// can defer disposal until after paint.
  List<CachedPageEntry> takeAll() {
    final values = _entries.values.toList(growable: false);
    _entries.clear();
    return values;
  }

  /// Disposes and removes every cached page whose ID is not in [keepPageIds].
  void evictOutside(Set<String> keepPageIds) {
    for (final entry in takeOutside(keepPageIds)) {
      entry.dispose();
    }
  }

  /// Removes and returns the cached entry for [pageId] without disposing it,
  /// so callers can defer disposal until after paint.
  CachedPageEntry? take(String pageId) {
    return _entries.remove(pageId);
  }

  /// Disposes and removes the cached entry for [pageId], if present.
  void invalidate(String pageId) {
    final removed = _entries.remove(pageId);
    removed?.dispose();
  }

  /// Disposes every cached entry and clears the cache.
  void disposeAll() {
    for (final entry in takeAll()) {
      entry.dispose();
    }
  }
}
