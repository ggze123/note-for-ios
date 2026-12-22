import 'dart:ui' show Offset, Size;

import 'package:flutter/foundation.dart';

/// Manages clamped zoom scale, pan offset, and virtualized page buffer indices
/// for a continuous vertical multi-page canvas.
class CanvasViewportController extends ChangeNotifier {
  /// Minimum allowed zoom scale (50%).
  static const double minScale = 0.5;

  /// Maximum allowed zoom scale (500%).
  static const double maxScale = 5.0;

  /// Vertical gap between consecutive pages in page points.
  static const double pageGapPt = 16.0;

  double _scale = 1.0;
  Offset _panOffset = Offset.zero;

  /// Current zoom factor, always finite and clamped to `[minScale, maxScale]`.
  double get scale => _scale;

  /// Screen-space translation in pixels (`screenPx = contentPt * scale + panOffset`).
  Offset get panOffset => _panOffset;

  /// Updates [scale] clamped to `[minScale, maxScale]`.
  ///
  /// Non-finite values (`NaN`, `Infinity`) are ignored so the previous valid
  /// finite scale remains intact. When [focalPointPx] is provided and finite,
  /// [panOffset] is adjusted so the content point beneath [focalPointPx] stays
  /// anchored at the same screen position.
  void setScale(double newScale, {Offset? focalPointPx}) {
    if (!newScale.isFinite) {
      return;
    }
    final clampedScale = newScale.clamp(minScale, maxScale);
    var nextPan = _panOffset;
    if (focalPointPx != null &&
        focalPointPx.isFinite &&
        clampedScale != _scale) {
      final scaleRatio = clampedScale / _scale;
      nextPan = focalPointPx - (focalPointPx - _panOffset) * scaleRatio;
    }
    if (clampedScale == _scale && nextPan == _panOffset) {
      return;
    }
    _scale = clampedScale;
    _panOffset = nextPan;
    notifyListeners();
  }

  /// Translates [panOffset] by [deltaPx], ignoring non-finite or zero deltas.
  void panBy(Offset deltaPx) {
    if (!deltaPx.isFinite || deltaPx == Offset.zero) {
      return;
    }
    _panOffset += deltaPx;
    notifyListeners();
  }

  /// Scrolls the viewport vertically by [deltaY] screen pixels.
  ///
  /// Positive [deltaY] scrolls downward through the document by translating
  /// content upward (`panBy(Offset(0, -deltaY))`), matching positive-down
  /// `scrollOffsetPx` passed to [computeBufferedPageIndices].
  void scrollVertical(double deltaY) {
    if (!deltaY.isFinite || deltaY == 0.0) {
      return;
    }
    panBy(Offset(0.0, -deltaY));
  }

  /// Resets [scale] to `1.0` and [panOffset] to [Offset.zero].
  void resetView() {
    if (_scale == 1.0 && _panOffset == Offset.zero) {
      return;
    }
    _scale = 1.0;
    _panOffset = Offset.zero;
    notifyListeners();
  }

  /// Computes the contiguous `[firstVisible - 1 .. lastVisible + 1]` set of
  /// page indices (clamped to `[0, pageSizesPt.length - 1]`) for a vertical
  /// continuous document layout scaled by [scale].
  Set<int> computeBufferedPageIndices({
    required List<Size> pageSizesPt,
    required double viewportHeightPx,
    required double scrollOffsetPx,
  }) {
    if (pageSizesPt.isEmpty ||
        !viewportHeightPx.isFinite ||
        viewportHeightPx <= 0 ||
        !scrollOffsetPx.isFinite) {
      return <int>{};
    }

    final viewTop = scrollOffsetPx;
    final viewBottom = scrollOffsetPx + viewportHeightPx;
    final gapPx = pageGapPt * _scale;

    int? firstVisible;
    int? lastVisible;
    var cursorY = 0.0;

    for (var i = 0; i < pageSizesPt.length; i++) {
      final pageTop = cursorY;
      final pageBottom = pageTop + pageSizesPt[i].height * _scale;
      if (pageTop >= viewBottom) {
        break;
      }
      if (pageBottom > viewTop) {
        firstVisible ??= i;
        lastVisible = i;
      }
      cursorY = pageBottom + gapPx;
    }

    if (firstVisible == null || lastVisible == null) {
      return <int>{};
    }

    final start = (firstVisible - 1).clamp(0, pageSizesPt.length - 1);
    final end = (lastVisible + 1).clamp(0, pageSizesPt.length - 1);
    return <int>{for (var i = start; i <= end; i++) i};
  }
}
