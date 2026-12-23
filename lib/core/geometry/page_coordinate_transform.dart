import 'dart:ui';

/// Physical page dimensions expressed in logical PDF points (`1 pt = 1/72 inch`).
class PageSizePt {
  const PageSizePt(this.width, this.height);

  static const PageSizePt a4Portrait = PageSizePt(595.28, 841.89);
  static const PageSizePt a4Landscape = PageSizePt(841.89, 595.28);
  static const PageSizePt letterPortrait = PageSizePt(612.0, 792.0);
  static const PageSizePt letterLandscape = PageSizePt(792.0, 612.0);
  static const PageSizePt a5Portrait = PageSizePt(419.53, 595.28);
  static const PageSizePt a5Landscape = PageSizePt(595.28, 419.53);

  final double width;
  final double height;

  Size get toSize => Size(width, height);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PageSizePt && width == other.width && height == other.height;

  @override
  int get hashCode => Object.hash(width, height);

  @override
  String toString() => 'PageSizePt($width, $height)';
}

/// Converts between logical PDF-point page coordinates and viewport pixel coordinates.
class PageCoordinateTransform {
  const PageCoordinateTransform({
    required this.pageSize,
    required this.scale,
    this.pageOriginPx = Offset.zero,
  }) : assert(scale > 0);

  final PageSizePt pageSize;
  final double scale;
  final Offset pageOriginPx;

  /// Converts a viewport pixel coordinate into logical PDF-point page space.
  Offset screenToPage(Offset screenPoint) {
    return (screenPoint - pageOriginPx) / scale;
  }

  /// Converts a logical PDF-point coordinate into viewport pixel space.
  Offset pageToScreen(Offset pagePoint) {
    return pageOriginPx + pagePoint * scale;
  }

  /// Converts a logical PDF-point rectangle into viewport pixel space.
  Rect pageRectToScreen(Rect pageRect) {
    final topLeft = pageToScreen(pageRect.topLeft);
    return Rect.fromLTWH(
      topLeft.dx,
      topLeft.dy,
      pageRect.width * scale,
      pageRect.height * scale,
    );
  }

  /// Returns whether [pagePoint] falls within the inclusive page bounds.
  bool isInsidePage(Offset pagePoint) {
    return pagePoint.dx >= 0 &&
        pagePoint.dx <= pageSize.width &&
        pagePoint.dy >= 0 &&
        pagePoint.dy <= pageSize.height;
  }
}
