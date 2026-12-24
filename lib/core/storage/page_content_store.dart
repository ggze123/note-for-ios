import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/page_elements.dart';

/// Thrown when a persisted page JSON file is malformed, unreadable as UTF-8,
/// has an unsupported or missing schema version, or cannot be decoded into
/// [PageContent].
class CorruptPageContentException implements Exception {
  const CorruptPageContentException(this.message, {this.cause});

  final String message;
  final Object? cause;

  @override
  String toString() {
    if (cause == null) {
      return 'CorruptPageContentException: $message';
    }
    return 'CorruptPageContentException: $message (cause: $cause)';
  }
}

/// Atomic file store for page JSON documents under
/// `<rootDir>/notebooks/<notebookId>/pages/<pageId>.json`.
class PageContentStore {
  PageContentStore(this.rootDir);

  final Directory rootDir;
  int _tempCounter = 0;

  Directory get _notebooksDir =>
      Directory(p.normalize(p.join(rootDir.absolute.path, 'notebooks')));

  /// Returns the target JSON [File] for ([notebookId], [pageId]), throwing
  /// [ArgumentError] if either identifier is empty or attempts path traversal.
  File pageFile(String notebookId, String pageId) {
    _validateId(notebookId, 'notebookId');
    _validateId(pageId, 'pageId');

    final notebooksPath = _notebooksDir.path;
    final candidatePath = p.normalize(
      p.join(notebooksPath, notebookId, 'pages', '$pageId.json'),
    );
    if (!p.isWithin(notebooksPath, candidatePath)) {
      throw ArgumentError(
        'Resolved page path escapes notebooks directory: $candidatePath',
      );
    }
    return File(candidatePath);
  }

  /// Atomically writes [content] as UTF-8 JSON to `<pageId>.json`.
  Future<void> writePageContent(
    String notebookId,
    String pageId,
    PageContent content,
  ) async {
    final target = pageFile(notebookId, pageId);
    await target.parent.create(recursive: true);

    final encoded = jsonEncode(content.toJson());
    final tmpFile = File('${target.path}.${_tempCounter++}.tmp');

    try {
      await tmpFile.writeAsString(encoded, encoding: utf8, flush: true);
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

  /// Reads and validates [PageContent] for ([notebookId], [pageId]).
  ///
  /// Returns [PageContent.empty()] if the file does not exist yet. Throws
  /// [CorruptPageContentException] if the file contains invalid UTF-8/JSON,
  /// a non-object payload, a missing/unsupported `schemaVersion`, or invalid
  /// element fields.
  Future<PageContent> readPageContent(String notebookId, String pageId) async {
    final file = pageFile(notebookId, pageId);
    if (!await file.exists()) {
      return PageContent.empty();
    }

    try {
      final bytes = await file.readAsBytes();
      final raw = utf8.decode(bytes);
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        throw CorruptPageContentException(
          'Expected JSON object in ${file.path}, got ${decoded.runtimeType}.',
        );
      }

      final rawVersion = decoded['schemaVersion'];
      if (rawVersion is! int) {
        throw CorruptPageContentException(
          'Missing or non-integer schemaVersion in ${file.path}.',
        );
      }
      if (rawVersion != PageContent.currentSchemaVersion) {
        throw CorruptPageContentException(
          'Unsupported schemaVersion $rawVersion in ${file.path} '
          '(expected ${PageContent.currentSchemaVersion}).',
        );
      }

      return PageContent.fromJson(decoded);
    } on CorruptPageContentException {
      rethrow;
    } on FormatException catch (e) {
      throw CorruptPageContentException(
        'Malformed UTF-8 or JSON in ${file.path}.',
        cause: e,
      );
    } on TypeError catch (e) {
      throw CorruptPageContentException(
        'Invalid field type in ${file.path}.',
        cause: e,
      );
    } on ArgumentError catch (e) {
      throw CorruptPageContentException(
        'Invalid element value in ${file.path}.',
        cause: e,
      );
    }
  }

  /// Deletes the page JSON file for ([notebookId], [pageId]) if it exists.
  Future<void> deletePageFile(String notebookId, String pageId) async {
    final file = pageFile(notebookId, pageId);
    if (await file.exists()) {
      await file.delete();
    }
  }

  /// Recursively deletes `<rootDir>/notebooks/<notebookId>` if it exists.
  Future<void> deleteNotebookDir(String notebookId) async {
    _validateId(notebookId, 'notebookId');

    final notebooksPath = _notebooksDir.path;
    final notebookPath = p.normalize(p.join(notebooksPath, notebookId));
    if (!p.isWithin(notebooksPath, notebookPath) ||
        !p.equals(p.dirname(notebookPath), notebooksPath)) {
      throw ArgumentError(
        'Resolved notebook path escapes notebooks directory: $notebookPath',
      );
    }

    final dir = Directory(notebookPath);
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }

  static final RegExp _windowsIllegalChars = RegExp(r'[<>:"/\\|?*\x00-\x1F]');
  static const Set<String> _windowsReservedNames = <String>{
    'CON',
    'PRN',
    'AUX',
    'NUL',
    'COM1',
    'COM2',
    'COM3',
    'COM4',
    'COM5',
    'COM6',
    'COM7',
    'COM8',
    'COM9',
    'LPT1',
    'LPT2',
    'LPT3',
    'LPT4',
    'LPT5',
    'LPT6',
    'LPT7',
    'LPT8',
    'LPT9',
  };

  void _validateId(String id, String fieldName) {
    if (id.trim().isEmpty) {
      throw ArgumentError.value(id, fieldName, 'Must not be empty or blank.');
    }
    if (id != id.trim()) {
      throw ArgumentError.value(
        id,
        fieldName,
        'Must not have leading or trailing whitespace.',
      );
    }
    if (id.endsWith('.')) {
      throw ArgumentError.value(
        id,
        fieldName,
        'Must not end with a period.',
      );
    }
    if (id == '.' ||
        id.contains('..') ||
        _windowsIllegalChars.hasMatch(id)) {
      throw ArgumentError.value(
        id,
        fieldName,
        'Contains disallowed path or control characters.',
      );
    }
    final dotIndex = id.indexOf('.');
    final baseName = (dotIndex == -1 ? id : id.substring(0, dotIndex))
        .toUpperCase();
    if (_windowsReservedNames.contains(baseName)) {
      throw ArgumentError.value(
        id,
        fieldName,
        'Matches a reserved Windows device name.',
      );
    }
  }
}
