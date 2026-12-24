import 'dart:async';
import 'dart:ui' as ui;

import '../../../core/storage/asset_store.dart';

/// A decoded [ui.Image] cached for an immutable image `assetId`.
class CachedDecodedImage {
  CachedDecodedImage({
    required this.assetId,
    required this.image,
  });

  final String assetId;
  final ui.Image image;

  bool _disposed = false;

  /// Whether [dispose] has already been invoked.
  bool get isDisposed => _disposed;

  /// Releases the backing GPU/native [ui.Image] exactly once.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    image.dispose();
  }
}

/// Manages decoded [ui.Image] instances for embedded page images with deferred
/// eviction and in-flight load deduplication.
class PageImageCache {
  final Map<String, CachedDecodedImage> _entries =
      <String, CachedDecodedImage>{};
  final Map<String, Future<CachedDecodedImage?>> _inFlight =
      <String, Future<CachedDecodedImage?>>{};

  /// Number of currently cached decoded images.
  int get entryCount => _entries.length;

  /// Returns a valid decoded [ui.Image] for [assetId], or `null`.
  ui.Image? getIfAvailable(String assetId) {
    final entry = _entries[assetId];
    if (entry == null || entry.isDisposed) return null;
    return entry.image;
  }

  /// Returns a snapshot map of all live decoded images currently in the cache.
  Map<String, ui.Image> snapshotImages() {
    final result = <String, ui.Image>{};
    for (final entry in _entries.entries) {
      if (!entry.value.isDisposed) {
        result[entry.key] = entry.value.image;
      }
    }
    return result;
  }

  /// Decodes and caches the image file referenced by [assetId], deduplicating
  /// concurrent requests and disposing the result if no longer needed.
  Future<CachedDecodedImage?> ensureLoaded({
    required String assetId,
    required AssetStore assetStore,
    required bool Function() isStillNeeded,
  }) {
    final existing = _entries[assetId];
    if (existing != null && !existing.isDisposed) {
      return Future<CachedDecodedImage?>.value(existing);
    }
    final pending = _inFlight[assetId];
    if (pending != null) {
      return pending;
    }

    final future = _decodeAndStore(
      assetId: assetId,
      assetStore: assetStore,
      isStillNeeded: isStillNeeded,
    );
    _inFlight[assetId] = future;
    future.whenComplete(() {
      if (identical(_inFlight[assetId], future)) {
        _inFlight.remove(assetId);
      }
    });
    return future;
  }

  Future<CachedDecodedImage?> _decodeAndStore({
    required String assetId,
    required AssetStore assetStore,
    required bool Function() isStillNeeded,
  }) async {
    ui.Codec? codec;
    ui.Image? decoded;
    try {
      final file = assetStore.resolveImageFile(assetId);
      if (file == null || !await file.exists()) {
        return null;
      }
      if (!isStillNeeded()) {
        return null;
      }
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty || !isStillNeeded()) {
        return null;
      }
      codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      decoded = frame.image;
      if (!isStillNeeded()) {
        decoded.dispose();
        decoded = null;
        return null;
      }
      final entry = CachedDecodedImage(assetId: assetId, image: decoded);
      decoded = null;
      final previous = _entries[assetId];
      _entries[assetId] = entry;
      if (previous != null && !identical(previous, entry)) {
        previous.dispose();
      }
      return entry;
    } catch (_) {
      decoded?.dispose();
      return null;
    } finally {
      codec?.dispose();
    }
  }

  /// Removes entries whose `assetId` is not in [keepAssetIds] without disposing
  /// them, so callers can defer GPU disposal until after the frame paints.
  List<CachedDecodedImage> takeOutside(Set<String> keepAssetIds) {
    final removed = <CachedDecodedImage>[];
    final toRemove = _entries.keys
        .where((id) => !keepAssetIds.contains(id))
        .toList(growable: false);
    for (final id in toRemove) {
      final entry = _entries.remove(id);
      if (entry != null) {
        removed.add(entry);
      }
    }
    return removed;
  }

  /// Removes every entry without disposing it.
  List<CachedDecodedImage> takeAll() {
    final values = _entries.values.toList(growable: false);
    _entries.clear();
    return values;
  }

  /// Disposes every cached image and clears the cache.
  void disposeAll() {
    for (final entry in takeAll()) {
      entry.dispose();
    }
    _inFlight.clear();
  }
}
