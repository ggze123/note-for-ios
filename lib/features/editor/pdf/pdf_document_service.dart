import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:pdfrx/pdfrx.dart' as pdfrx;

/// Thrown when importing or opening a password-protected PDF file.
class PasswordProtectedPdfException implements Exception {
  const PasswordProtectedPdfException(this.message);

  final String message;

  @override
  String toString() => 'PasswordProtectedPdfException: $message';
}

/// Thrown when a PDF file is empty, malformed, has zero pages, or has invalid page bounds.
class InvalidPdfException implements Exception {
  const InvalidPdfException(this.message, {this.cause});

  final String message;
  final Object? cause;

  @override
  String toString() {
    if (cause == null) {
      return 'InvalidPdfException: $message';
    }
    return 'InvalidPdfException: $message (cause: $cause)';
  }
}

/// Immutable logical dimensions (in PDF points) for a 1-based PDF page.
class PdfPageMetrics {
  const PdfPageMetrics({
    required this.pageNumber,
    required this.widthPt,
    required this.heightPt,
  });

  final int pageNumber;
  final double widthPt;
  final double heightPt;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PdfPageMetrics &&
          pageNumber == other.pageNumber &&
          widthPt == other.widthPt &&
          heightPt == other.heightPt;

  @override
  int get hashCode => Object.hash(pageNumber, widthPt, heightPt);
}

/// Raw RGBA8888 bitmap rendered from a PDF page or overlay layer.
class PdfRenderedBitmap {
  PdfRenderedBitmap({
    required this.widthPx,
    required this.heightPx,
    required this.rgbaBytes,
  }) : assert(
          widthPx > 0 && heightPx > 0 && rgbaBytes.length == widthPx * heightPx * 4,
          'Invalid RGBA bitmap dimensions or buffer length.',
        );

  final int widthPx;
  final int heightPx;
  final Uint8List rgbaBytes;

  /// Converts a BGRA8888 pixel buffer into a new RGBA8888 buffer.
  static Uint8List bgraToRgba(Uint8List bgra) {
    final rgba = Uint8List(bgra.length);
    for (var i = 0; i + 3 < bgra.length; i += 4) {
      rgba[i] = bgra[i + 2];
      rgba[i + 1] = bgra[i + 1];
      rgba[i + 2] = bgra[i];
      rgba[i + 3] = bgra[i + 3];
    }
    return rgba;
  }

  /// Decodes [rgbaBytes] into a disposable Flutter [ui.Image].
  Future<ui.Image> toUiImage() async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(rgbaBytes);
    ui.ImageDescriptor? descriptor;
    try {
      descriptor = ui.ImageDescriptor.raw(
        buffer,
        width: widthPx,
        height: heightPx,
        pixelFormat: ui.PixelFormat.rgba8888,
      );
      final codec = await descriptor.instantiateCodec();
      try {
        return (await codec.getNextFrame()).image;
      } finally {
        codec.dispose();
      }
    } finally {
      descriptor?.dispose();
      buffer.dispose();
    }
  }

  /// Composites RGBA8888 pixels over opaque white (`#FFFFFF`) and returns
  /// packed RGB888 bytes (`widthPx * heightPx * 3`) suitable for `PdfImage(..., alpha: false)`.
  Uint8List toRgbBytesOpaqueWhite() {
    final pixelCount = widthPx * heightPx;
    final rgb = Uint8List(pixelCount * 3);
    for (var i = 0; i < pixelCount; i++) {
      final srcIdx = i * 4;
      final dstIdx = i * 3;
      final a = rgbaBytes[srcIdx + 3];
      if (a == 255) {
        rgb[dstIdx] = rgbaBytes[srcIdx];
        rgb[dstIdx + 1] = rgbaBytes[srcIdx + 1];
        rgb[dstIdx + 2] = rgbaBytes[srcIdx + 2];
      } else if (a == 0) {
        rgb[dstIdx] = 255;
        rgb[dstIdx + 1] = 255;
        rgb[dstIdx + 2] = 255;
      } else {
        final invA = 255 - a;
        rgb[dstIdx] = ((rgbaBytes[srcIdx] * a + 255 * invA) ~/ 255);
        rgb[dstIdx + 1] = ((rgbaBytes[srcIdx + 1] * a + 255 * invA) ~/ 255);
        rgb[dstIdx + 2] = ((rgbaBytes[srcIdx + 2] * a + 255 * invA) ~/ 255);
      }
    }
    return rgb;
  }
}

/// Handle to an opened PDF document that must be disposed when no longer needed.
abstract class PdfDocumentHandle {
  int get pageCount;
  List<PdfPageMetrics> get pages;

  Future<ui.Image?> renderPageImage({
    required int pageNumber,
    required int widthPx,
    required int heightPx,
    bool lowPriority = false,
  });

  Future<PdfRenderedBitmap?> renderPageBitmap({
    required int pageNumber,
    required int widthPx,
    required int heightPx,
    bool lowPriority = false,
  });

  Future<void> dispose();
}

/// Service abstraction over native PDFium rendering (`pdfrx`) for import,
/// virtualized viewport display, and flattened export.
abstract class PdfDocumentService {
  Future<PdfDocumentHandle> openFile(File file);
  Future<PdfDocumentHandle> openBytes(
    Uint8List bytes, {
    required String sourceName,
  });
}

/// Production [PdfDocumentService] backed by `pdfrx` (PDFium).
class PdfrxDocumentService implements PdfDocumentService {
  PdfrxDocumentService();

  static const String _passwordErrorMessage =
      'Password-protected PDF files are not supported in v1.';

  Future<void>? _initFuture;

  Future<void> _ensureInitialized() {
    final existing = _initFuture;
    if (existing != null) {
      return existing;
    }
    final next = pdfrx.pdfrxFlutterInitialize().catchError((Object error) {
      _initFuture = null;
      throw error;
    });
    _initFuture = next;
    return next;
  }

  @override
  Future<PdfDocumentHandle> openFile(File file) async {
    await _ensureInitialized();
    try {
      final document = await pdfrx.PdfDocument.openFile(
        file.path,
        passwordProvider: () => null,
        firstAttemptByEmptyPassword: true,
      );
      return await _wrapDocument(document, sourceLabel: file.path);
    } on pdfrx.PdfPasswordException {
      throw const PasswordProtectedPdfException(_passwordErrorMessage);
    } on PasswordProtectedPdfException {
      rethrow;
    } on InvalidPdfException {
      rethrow;
    } on pdfrx.PdfException catch (error) {
      throw InvalidPdfException('Could not open PDF file.', cause: error);
    } catch (error) {
      throw InvalidPdfException('Could not open PDF file.', cause: error);
    }
  }

  @override
  Future<PdfDocumentHandle> openBytes(
    Uint8List bytes, {
    required String sourceName,
  }) async {
    if (bytes.isEmpty) {
      throw const InvalidPdfException('PDF file is empty.');
    }
    await _ensureInitialized();
    try {
      final document = await pdfrx.PdfDocument.openData(
        bytes,
        sourceName: sourceName,
        passwordProvider: () => null,
        firstAttemptByEmptyPassword: true,
      );
      return await _wrapDocument(document, sourceLabel: sourceName);
    } on pdfrx.PdfPasswordException {
      throw const PasswordProtectedPdfException(_passwordErrorMessage);
    } on PasswordProtectedPdfException {
      rethrow;
    } on InvalidPdfException {
      rethrow;
    } on pdfrx.PdfException catch (error) {
      throw InvalidPdfException('Could not open PDF document.', cause: error);
    } catch (error) {
      throw InvalidPdfException('Could not open PDF document.', cause: error);
    }
  }

  Future<PdfDocumentHandle> _wrapDocument(
    pdfrx.PdfDocument document, {
    required String sourceLabel,
  }) async {
    if (document.pages.isEmpty) {
      await document.dispose();
      throw InvalidPdfException('PDF "$sourceLabel" contains no pages.');
    }

    final metrics = <PdfPageMetrics>[];
    for (var i = 0; i < document.pages.length; i++) {
      final page = document.pages[i];
      if (!page.width.isFinite ||
          !page.height.isFinite ||
          page.width <= 0 ||
          page.height <= 0) {
        await document.dispose();
        throw InvalidPdfException(
          'PDF "$sourceLabel" page ${i + 1} has invalid dimensions '
          '(${page.width}x${page.height}).',
        );
      }
      metrics.add(
        PdfPageMetrics(
          pageNumber: i + 1,
          widthPt: page.width,
          heightPt: page.height,
        ),
      );
    }
    return _PdfrxDocumentHandle(document, List<PdfPageMetrics>.unmodifiable(metrics));
  }
}

class _PdfrxDocumentHandle implements PdfDocumentHandle {
  _PdfrxDocumentHandle(this._document, this._pages);

  final pdfrx.PdfDocument _document;
  final List<PdfPageMetrics> _pages;
  bool _disposed = false;

  @override
  int get pageCount => _pages.length;

  @override
  List<PdfPageMetrics> get pages => _pages;

  @override
  Future<ui.Image?> renderPageImage({
    required int pageNumber,
    required int widthPx,
    required int heightPx,
    bool lowPriority = false,
  }) async {
    if (_disposed || pageNumber < 1 || pageNumber > _pages.length) {
      return null;
    }
    if (widthPx <= 0 || heightPx <= 0) {
      return null;
    }

    final page = _document.pages[pageNumber - 1];
    final pdfImage = await page.render(
      width: widthPx,
      height: heightPx,
      fullWidth: widthPx.toDouble(),
      fullHeight: heightPx.toDouble(),
      backgroundColor: 0xFFFFFFFF,
      priority: lowPriority
          ? pdfrx.PdfPageRenderPriority.low
          : pdfrx.PdfPageRenderPriority.normal,
    );
    if (pdfImage == null) {
      return null;
    }
    try {
      return await pdfImage.createImage();
    } finally {
      pdfImage.dispose();
    }
  }

  @override
  Future<PdfRenderedBitmap?> renderPageBitmap({
    required int pageNumber,
    required int widthPx,
    required int heightPx,
    bool lowPriority = false,
  }) async {
    if (_disposed || pageNumber < 1 || pageNumber > _pages.length) {
      return null;
    }
    if (widthPx <= 0 || heightPx <= 0) {
      return null;
    }

    final page = _document.pages[pageNumber - 1];
    final pdfImage = await page.render(
      width: widthPx,
      height: heightPx,
      fullWidth: widthPx.toDouble(),
      fullHeight: heightPx.toDouble(),
      backgroundColor: 0xFFFFFFFF,
      priority: lowPriority
          ? pdfrx.PdfPageRenderPriority.low
          : pdfrx.PdfPageRenderPriority.normal,
    );
    if (pdfImage == null) {
      return null;
    }
    try {
      // pdfrx_engine always returns BGRA8888 raw pixel data.
      final rgba = PdfRenderedBitmap.bgraToRgba(pdfImage.pixels);
      return PdfRenderedBitmap(
        widthPx: pdfImage.width,
        heightPx: pdfImage.height,
        rgbaBytes: rgba,
      );
    } finally {
      pdfImage.dispose();
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    await _document.dispose();
  }
}
