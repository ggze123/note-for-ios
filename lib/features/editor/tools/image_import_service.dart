import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:path/path.dart' as p;

import '../../../core/storage/asset_store.dart';

/// Thrown when an imported image is empty, unsupported, or cannot be decoded.
class InvalidImageException implements Exception {
  const InvalidImageException(this.message);

  final String message;

  @override
  String toString() => 'InvalidImageException: $message';
}

/// Raw image payload returned by a file/photo picker before validation and storage.
class PickedImageFile {
  const PickedImageFile({
    required this.bytes,
    required this.fileName,
    this.extension,
  });

  final Uint8List bytes;
  final String fileName;
  final String? extension;
}

/// Metadata returned after validating and persisting an image in [AssetStore].
class ImportedImageAsset {
  const ImportedImageAsset({
    required this.assetId,
    required this.widthPx,
    required this.heightPx,
  });

  final String assetId;
  final int widthPx;
  final int heightPx;
}

/// Validates, decodes dimensions of, stores, and calculates initial page placement
/// for embedded note images.
class ImageImportService {
  const ImageImportService();

  static const Set<String> _supportedExtensions = <String>{
    'png',
    'jpg',
    'jpeg',
    'webp',
    'gif',
    'heic',
  };

  /// Validates [picked] image bytes, stores them in [assetStore] keyed by
  /// SHA-256, and returns the decoded pixel dimensions.
  Future<ImportedImageAsset> importImage({
    required PickedImageFile picked,
    required AssetStore assetStore,
  }) async {
    if (picked.bytes.isEmpty) {
      throw const InvalidImageException('Selected image file is empty.');
    }

    final ext = resolveExtension(picked);
    if (ext == null) {
      throw const InvalidImageException(
        'Unsupported image format. Please choose a PNG, JPEG, WebP, GIF, or HEIC image.',
      );
    }

    final (widthPx, heightPx) = await _decodeDimensions(picked.bytes);
    final assetId = await assetStore.storeImageBytes(
      picked.bytes,
      extension: ext,
    );
    return ImportedImageAsset(
      assetId: assetId,
      widthPx: widthPx,
      heightPx: heightPx,
    );
  }

  /// Resolves an allowlisted lowercase image extension from metadata or magic bytes.
  String? resolveExtension(PickedImageFile picked) {
    final fromExplicit = _normalizeExt(picked.extension);
    if (fromExplicit != null && _supportedExtensions.contains(fromExplicit)) {
      return fromExplicit;
    }

    final fromFileName = _normalizeExt(p.extension(picked.fileName));
    if (fromFileName != null && _supportedExtensions.contains(fromFileName)) {
      return fromFileName;
    }

    return _sniffExtensionFromBytes(picked.bytes);
  }

  /// Computes an aspect-locked placement rectangle fitting comfortably inside
  /// `45%` of [pageSizePt], centered on [centerPt] (or the page center).
  static ui.Rect computeInitialPlacement({
    required ui.Size pageSizePt,
    required int widthPx,
    required int heightPx,
    ui.Offset? centerPt,
  }) {
    final safeW = widthPx > 0 ? widthPx.toDouble() : 100.0;
    final safeH = heightPx > 0 ? heightPx.toDouble() : 100.0;
    final aspect = safeW / safeH;

    final maxW = math.max(48.0, pageSizePt.width * 0.45);
    final maxH = math.max(48.0, pageSizePt.height * 0.45);

    var targetW = maxW;
    var targetH = targetW / aspect;
    if (targetH > maxH) {
      targetH = maxH;
      targetW = targetH * aspect;
    }
    if (targetW < 48.0 && targetH < 48.0) {
      if (aspect >= 1.0) {
        targetH = 48.0;
        targetW = math.min(pageSizePt.width, targetH * aspect);
      } else {
        targetW = 48.0;
        targetH = math.min(pageSizePt.height, targetW / aspect);
      }
    }

    final anchor = centerPt ?? ui.Offset(pageSizePt.width * 0.5, pageSizePt.height * 0.5);
    final maxLeft = math.max(0.0, pageSizePt.width - targetW);
    final maxTop = math.max(0.0, pageSizePt.height - targetH);
    final left = (anchor.dx - targetW * 0.5).clamp(0.0, maxLeft);
    final top = (anchor.dy - targetH * 0.5).clamp(0.0, maxTop);
    return ui.Rect.fromLTWH(left, top, targetW, targetH);
  }

  Future<(int, int)> _decodeDimensions(Uint8List bytes) async {
    ui.Codec? codec;
    ui.Image? image;
    try {
      codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      image = frame.image;
      if (image.width <= 0 || image.height <= 0) {
        throw const InvalidImageException('Image has invalid dimensions.');
      }
      return (image.width, image.height);
    } on InvalidImageException {
      rethrow;
    } catch (_) {
      throw const InvalidImageException(
        'Could not decode the selected image file.',
      );
    } finally {
      image?.dispose();
      codec?.dispose();
    }
  }

  String? _normalizeExt(String? raw) {
    if (raw == null) return null;
    var normalized = raw.trim().toLowerCase();
    if (normalized.startsWith('.')) {
      normalized = normalized.substring(1);
    }
    return normalized.isEmpty ? null : normalized;
  }

  String? _sniffExtensionFromBytes(Uint8List bytes) {
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47 &&
        bytes[4] == 0x0D &&
        bytes[5] == 0x0A &&
        bytes[6] == 0x1A &&
        bytes[7] == 0x0A) {
      return 'png';
    }
    if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return 'jpg';
    }
    if (bytes.length >= 6 &&
        bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x38) {
      return 'gif';
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return 'webp';
    }
    if (bytes.length >= 12 &&
        bytes[4] == 0x66 &&
        bytes[5] == 0x74 &&
        bytes[6] == 0x79 &&
        bytes[7] == 0x70) {
      final brand = String.fromCharCodes(bytes.sublist(8, 12)).toLowerCase();
      if (brand == 'heic' ||
          brand == 'heix' ||
          brand == 'hevc' ||
          brand == 'hevx' ||
          brand == 'mif1' ||
          brand == 'msf1') {
        return 'heic';
      }
    }
    return null;
  }
}
