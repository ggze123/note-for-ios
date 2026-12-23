import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// Thrown when an asset identifier fails SHA-256 / UUID format validation.
class InvalidAssetIdException implements Exception {
  const InvalidAssetIdException(this.message);

  final String message;

  @override
  String toString() => 'InvalidAssetIdException: $message';
}

/// Content-addressed immutable binary store for PDF and image assets under
/// `<rootDir>/assets/{pdfs,images}/`.
class AssetStore {
  AssetStore(this.rootDir);

  static const List<String> _allowedImageExtensions = <String>[
    'png',
    'jpg',
    'jpeg',
    'webp',
    'gif',
    'heic',
  ];

  static final RegExp _sha256Pattern = RegExp(r'^[a-f0-9]{64}$');
  static final RegExp _uuidPattern = RegExp(
    r'^[a-fA-F0-9]{8}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{12}$',
  );

  final Directory rootDir;
  int _tempCounter = 0;

  Directory get _pdfsDir =>
      Directory(p.normalize(p.join(rootDir.absolute.path, 'assets', 'pdfs')));

  Directory get _imagesDir =>
      Directory(p.normalize(p.join(rootDir.absolute.path, 'assets', 'images')));

  /// Stores [bytes] as an immutable PDF keyed by its lowercase hex SHA-256
  /// digest and returns the asset ID.
  Future<String> storePdfBytes(Uint8List bytes) async {
    final assetId = sha256.convert(bytes).toString();
    final target = resolvePdfFile(assetId);
    if (!await target.exists()) {
      await _writeBytesAtomically(target, bytes);
    }
    return assetId;
  }

  /// Stores [bytes] as an immutable image keyed by its lowercase hex SHA-256
  /// digest and normalized allowlisted [extension].
  Future<String> storeImageBytes(
    Uint8List bytes, {
    required String extension,
  }) async {
    var normalizedExt = extension.trim().toLowerCase();
    if (normalizedExt.startsWith('.')) {
      normalizedExt = normalizedExt.substring(1);
    }
    if (!_allowedImageExtensions.contains(normalizedExt)) {
      throw ArgumentError.value(
        extension,
        'extension',
        'Unsupported image extension. Allowed: $_allowedImageExtensions',
      );
    }

    final assetId = sha256.convert(bytes).toString();
    final target = File(
      p.normalize(p.join(_imagesDir.path, '$assetId.$normalizedExt')),
    );
    if (!p.isWithin(_imagesDir.path, target.path)) {
      throw ArgumentError('Resolved image path escapes images directory.');
    }
    if (!await target.exists()) {
      await _writeBytesAtomically(target, bytes);
    }
    return assetId;
  }

  /// Resolves the PDF [File] for [assetId] after validating its format.
  File resolvePdfFile(String assetId) {
    _validateAssetId(assetId);
    final candidatePath = p.normalize(p.join(_pdfsDir.path, '$assetId.pdf'));
    if (!p.isWithin(_pdfsDir.path, candidatePath)) {
      throw InvalidAssetIdException(
        'Resolved PDF path escapes pdfs directory for "$assetId".',
      );
    }
    return File(candidatePath);
  }

  /// Resolves an existing image [File] for [assetId] across allowlisted
  /// extensions, or returns `null` if no matching file exists.
  File? resolveImageFile(String assetId) {
    _validateAssetId(assetId);
    for (final ext in _allowedImageExtensions) {
      final candidatePath = p.normalize(
        p.join(_imagesDir.path, '$assetId.$ext'),
      );
      if (!p.isWithin(_imagesDir.path, candidatePath)) {
        throw InvalidAssetIdException(
          'Resolved image path escapes images directory for "$assetId".',
        );
      }
      final file = File(candidatePath);
      if (file.existsSync()) {
        return file;
      }
    }
    return null;
  }

  /// Deletes unreferenced PDF and image files and returns the count removed.
  Future<int> collectGarbage({
    required Set<String> referencedPdfAssetIds,
    required Set<String> referencedImageAssetIds,
  }) async {
    final deletedPdfs = await _collectDirGarbage(
      _pdfsDir,
      referencedPdfAssetIds,
    );
    final deletedImages = await _collectDirGarbage(
      _imagesDir,
      referencedImageAssetIds,
    );
    return deletedPdfs + deletedImages;
  }

  Future<int> _collectDirGarbage(
    Directory dir,
    Set<String> referencedIds,
  ) async {
    if (!await dir.exists()) {
      return 0;
    }

    var deletedCount = 0;
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File) continue;
      if (p.extension(entity.path).toLowerCase() == '.tmp') continue;

      final assetId = p.basenameWithoutExtension(entity.path);
      if (!referencedIds.contains(assetId)) {
        await entity.delete();
        deletedCount++;
      }
    }
    return deletedCount;
  }

  Future<void> _writeBytesAtomically(File target, Uint8List bytes) async {
    await target.parent.create(recursive: true);
    final tmpFile = File('${target.path}.${_tempCounter++}.tmp');

    try {
      await tmpFile.writeAsBytes(bytes, flush: true);
      await tmpFile.rename(target.path);
    } finally {
      try {
        if (await tmpFile.exists()) {
          await tmpFile.delete();
        }
      } catch (_) {
        // Ignore cleanup failures so the original error propagates.
      }
    }
  }

  void _validateAssetId(String assetId) {
    if (!_sha256Pattern.hasMatch(assetId) && !_uuidPattern.hasMatch(assetId)) {
      throw InvalidAssetIdException(
        'Invalid assetId "$assetId": expected 64-char lowercase SHA-256 or UUID.',
      );
    }
  }
}
