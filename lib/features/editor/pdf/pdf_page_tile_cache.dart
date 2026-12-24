import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import '../../../core/geometry/page_coordinate_transform.dart';
import '../../../core/models/page_elements.dart';
import '../../../core/storage/asset_store.dart';
import 'pdf_document_service.dart';

/// A cached rasterized PDF background tile paired with its identity and density.
class CachedPdfTile {
  CachedPdfTile({
    required this.image,
    required this.pdfAssetId,
    required this.pdfPageIndex,
    required this.pixelRatio,
    this.onDispose,
  });

  final ui.Image image;
  final String pdfAssetId;
  final int pdfPageIndex;
  final double pixelRatio;
  final ui.VoidCallback? onDispose;

  bool _disposed = false;

  /// Whether [dispose] has already been called on this tile.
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

/// Manages virtualized `[visiblePages ± 1]` PDF background tiles and lazily
/// cached [PdfDocumentHandle]s with strict explicit disposal.
class PdfPageTileCache {
  PdfPageTileCache({
    required this.assetStore,
    required this.pdfService,
    this.maxTileDimensionPx = defaultMaxTileDimensionPx,
    this.maxCachedTiles,
    this.onTileDisposed,
  }) : assert(maxCachedTiles == null || maxCachedTiles > 0);

  static const int defaultMaxTileDimensionPx = 4096;
  static const double _pixelRatioTolerance = 0.01;

  final AssetStore assetStore;
  final PdfDocumentService pdfService;
  final int maxTileDimensionPx;
  final int? maxCachedTiles;
  final ui.VoidCallback? onTileDisposed;

  final Map<String, CachedPdfTile> _tiles = <String, CachedPdfTile>{};
  final Map<String, String> _pendingKeys = <String, String>{};
  final Map<String, Future<CachedPdfTile?>> _pendingFutures =
      <String, Future<CachedPdfTile?>>{};
  final Map<String, PdfDocumentHandle> _openHandles =
      <String, PdfDocumentHandle>{};
  final Map<String, Future<PdfDocumentHandle?>> _openingHandles =
      <String, Future<PdfDocumentHandle?>>{};
  bool _disposed = false;

  /// Number of live cached PDF page tiles.
  int get tileCount => _tiles.length;

  /// Number of currently opened PDF document handles.
  int get openDocumentCount => _openHandles.length;

  /// Computes bounded integer pixel dimensions preserving aspect ratio.
  static ({int widthPx, int heightPx}) computeRenderDimensions(
    PageSizePt sizePt,
    double pixelRatio, {
    int maxDimensionPx = defaultMaxTileDimensionPx,
  }) {
    final safeRatio =
        (pixelRatio.isFinite && pixelRatio > 0) ? pixelRatio : 1.0;
    final safeMax = math.max(1, maxDimensionPx);
    var rawW = sizePt.width * safeRatio;
    var rawH = sizePt.height * safeRatio;
    if (!rawW.isFinite || !rawH.isFinite || rawW <= 0 || rawH <= 0) {
      return (widthPx: 1, heightPx: 1);
    }
    final longest = math.max(rawW, rawH);
    if (longest > safeMax) {
      final scale = safeMax / longest;
      rawW *= scale;
      rawH *= scale;
    }
    return (
      widthPx: math.max(1, rawW.round()),
      heightPx: math.max(1, rawH.round()),
    );
  }

  void _touch(String pageId) {
    final tile = _tiles.remove(pageId);
    if (tile != null) {
      _tiles[pageId] = tile;
    }
  }

  /// Returns an exact valid cached tile for [pageId], or `null` if stale/missing.
  CachedPdfTile? getIfValid(
    String pageId, {
    required String pdfAssetId,
    required int pdfPageIndex,
    required double pixelRatio,
  }) {
    final tile = _tiles[pageId];
    if (tile == null || tile.isDisposed) return null;
    if (tile.pdfAssetId != pdfAssetId || tile.pdfPageIndex != pdfPageIndex) {
      return null;
    }
    if (!pixelRatio.isFinite ||
        (tile.pixelRatio - pixelRatio).abs() > _pixelRatioTolerance) {
      return null;
    }
    _touch(pageId);
    return tile;
  }

  /// Returns any live tile matching the same PDF asset and 1-based page index
  /// so pinch-zoom transitions remain smooth without flashing blank paper.
  CachedPdfTile? getBestAvailable(
    String pageId, {
    required String pdfAssetId,
    required int pdfPageIndex,
  }) {
    final tile = _tiles[pageId];
    if (tile == null || tile.isDisposed) return null;
    if (tile.pdfAssetId != pdfAssetId || tile.pdfPageIndex != pdfPageIndex) {
      return null;
    }
    _touch(pageId);
    return tile;
  }

  /// Ensures a tile matching [page] and [pixelRatio] is rendered and cached.
  ///
  /// Concurrent requests for the exact same identity share one render future.
  /// Any render completing after disposal, eviction, or superseding disposes
  /// its [ui.Image] immediately without entering the cache.
  Future<CachedPdfTile?> ensureRendered({
    required EditorPageState page,
    required double pixelRatio,
    required bool Function() isStillBuffered,
    bool lowPriority = false,
    List<CachedPdfTile>? replacedTilesSink,
  }) {
    if (_disposed || !page.isPdfPage) {
      return Future<CachedPdfTile?>.value(null);
    }

    final assetId = page.pdfAssetId!;
    final pdfPageIndex = page.pdfPageIndex!;
    final existing = getIfValid(
      page.pageId,
      pdfAssetId: assetId,
      pdfPageIndex: pdfPageIndex,
      pixelRatio: pixelRatio,
    );
    if (existing != null) {
      return Future<CachedPdfTile?>.value(existing);
    }

    final key = '$assetId:$pdfPageIndex:${pixelRatio.toStringAsFixed(3)}';
    if (_pendingKeys[page.pageId] == key) {
      return _pendingFutures[page.pageId]!;
    }

    _pendingKeys[page.pageId] = key;
    final future = _renderTile(
      page: page,
      assetId: assetId,
      pdfPageIndex: pdfPageIndex,
      pixelRatio: pixelRatio,
      key: key,
      isStillBuffered: isStillBuffered,
      lowPriority: lowPriority,
      replacedTilesSink: replacedTilesSink,
    );
    _pendingFutures[page.pageId] = future;
    return future;
  }

  Future<CachedPdfTile?> _renderTile({
    required EditorPageState page,
    required String assetId,
    required int pdfPageIndex,
    required double pixelRatio,
    required String key,
    required bool Function() isStillBuffered,
    required bool lowPriority,
    required List<CachedPdfTile>? replacedTilesSink,
  }) async {
    try {
      final handle = await _getOrOpenHandle(assetId);
      if (handle == null || _disposed || !isStillBuffered()) {
        if (_pendingKeys[page.pageId] == key) {
          _pendingKeys.remove(page.pageId);
          _pendingFutures.remove(page.pageId);
        }
        return null;
      }

      final dims = computeRenderDimensions(
        page.sizePt,
        pixelRatio,
        maxDimensionPx: maxTileDimensionPx,
      );
      final image = await handle.renderPageImage(
        pageNumber: pdfPageIndex,
        widthPx: dims.widthPx,
        heightPx: dims.heightPx,
        lowPriority: lowPriority,
      );
      if (image == null) {
        if (_pendingKeys[page.pageId] == key) {
          _pendingKeys.remove(page.pageId);
          _pendingFutures.remove(page.pageId);
        }
        return null;
      }

      if (_disposed ||
          _pendingKeys[page.pageId] != key ||
          !isStillBuffered()) {
        image.dispose();
        if (_pendingKeys[page.pageId] == key) {
          _pendingKeys.remove(page.pageId);
          _pendingFutures.remove(page.pageId);
        }
        return null;
      }

      _pendingKeys.remove(page.pageId);
      _pendingFutures.remove(page.pageId);

      final tile = CachedPdfTile(
        image: image,
        pdfAssetId: assetId,
        pdfPageIndex: pdfPageIndex,
        pixelRatio: pixelRatio,
        onDispose: onTileDisposed,
      );
      final previous = _tiles.remove(page.pageId);
      _tiles[page.pageId] = tile;
      if (previous != null && !identical(previous, tile)) {
        if (replacedTilesSink != null) {
          replacedTilesSink.add(previous);
        } else {
          previous.dispose();
        }
      }
      final limit = maxCachedTiles;
      if (limit != null && _tiles.length > limit) {
        final keysToEvict = <String>[];
        for (final cachedPageId in _tiles.keys) {
          if (_tiles.length - keysToEvict.length <= limit) break;
          if (cachedPageId == page.pageId) continue;
          keysToEvict.add(cachedPageId);
        }
        for (final evictedKey in keysToEvict) {
          final evicted = _tiles.remove(evictedKey);
          if (evicted == null) continue;
          if (replacedTilesSink != null) {
            replacedTilesSink.add(evicted);
          } else {
            evicted.dispose();
          }
        }
      }
      return tile;
    } catch (_) {
      if (_pendingKeys[page.pageId] == key) {
        _pendingKeys.remove(page.pageId);
        _pendingFutures.remove(page.pageId);
      }
      return null;
    }
  }

  Future<PdfDocumentHandle?> _getOrOpenHandle(String assetId) {
    final open = _openHandles[assetId];
    if (open != null) {
      return Future<PdfDocumentHandle?>.value(open);
    }
    final opening = _openingHandles[assetId];
    if (opening != null) {
      return opening;
    }

    final future = () async {
      try {
        final file = assetStore.resolvePdfFile(assetId);
        if (!await file.exists()) {
          return null;
        }
        final handle = await pdfService.openFile(file);
        if (_disposed) {
          await handle.dispose();
          return null;
        }
        _openHandles[assetId] = handle;
        return handle;
      } catch (_) {
        return null;
      } finally {
        _openingHandles.remove(assetId);
      }
    }();
    _openingHandles[assetId] = future;
    return future;
  }

  /// Detaches every tile outside [keepPageIds] and cancels pending keys for
  /// evicted pages so callers can defer disposal until after paint.
  List<CachedPdfTile> takeOutside(Set<String> keepPageIds) {
    final removed = <CachedPdfTile>[];
    final toRemove = _tiles.keys
        .where((pageId) => !keepPageIds.contains(pageId))
        .toList(growable: false);
    for (final pageId in toRemove) {
      final tile = _tiles.remove(pageId);
      if (tile != null) {
        removed.add(tile);
      }
    }
    final evictedPending = _pendingKeys.keys
        .where((pageId) => !keepPageIds.contains(pageId))
        .toList(growable: false);
    for (final pageId in evictedPending) {
      _pendingKeys.remove(pageId);
      _pendingFutures.remove(pageId);
    }
    return removed;
  }

  /// Detaches every cached tile and clears pending render tracking.
  List<CachedPdfTile> takeAll() {
    final values = _tiles.values.toList(growable: false);
    _tiles.clear();
    _pendingKeys.clear();
    _pendingFutures.clear();
    return values;
  }

  /// Disposes and removes every tile outside [keepPageIds].
  void evictOutside(Set<String> keepPageIds) {
    for (final tile in takeOutside(keepPageIds)) {
      tile.dispose();
    }
  }

  /// Disposes all cached tiles and awaits disposal of every opened and
  /// in-flight [PdfDocumentHandle].
  Future<void> disposeAll() async {
    _disposed = true;
    for (final tile in takeAll()) {
      tile.dispose();
    }

    final pendingOpens = _openingHandles.values.toList(growable: false);
    _openingHandles.clear();
    for (final opening in pendingOpens) {
      try {
        final handle = await opening;
        if (handle != null) {
          await handle.dispose();
        }
      } catch (_) {
        // Ignore failures while tearing down in-flight document opens.
      }
    }

    final handles = _openHandles.values.toList(growable: false);
    _openHandles.clear();
    for (final handle in handles) {
      try {
        await handle.dispose();
      } catch (_) {
        // Ignore failures during handle teardown so all handles are attempted.
      }
    }
  }
}
