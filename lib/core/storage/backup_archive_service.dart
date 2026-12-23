import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:drift/drift.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../features/library/data/library_repository.dart';
import '../models/page_elements.dart';
import 'app_database.dart' as db_schema;
import 'asset_store.dart';
import 'page_content_store.dart';

/// Scope recorded in a `.noteeiei.zip` backup manifest.
enum BackupScope { notebook, library }

/// Conflict resolution strategy used when restoring a backup archive whose
/// folder or notebook IDs already exist in the local database.
enum BackupConflictStrategy { cloneWithNewIds, overwrite }

/// Thrown when a `.noteeiei.zip` backup archive fails structure, path safety,
/// manifest, metadata, page content, or asset integrity validation.
class InvalidBackupArchiveException implements Exception {
  const InvalidBackupArchiveException(this.message);

  final String message;

  @override
  String toString() => 'InvalidBackupArchiveException: $message';
}

/// Summary of a validated backup archive and its conflicts against the local DB.
class BackupInspection {
  BackupInspection({
    required this.schemaVersion,
    required this.scope,
    required this.exportedAt,
    required this.folderCount,
    required this.notebookCount,
    required this.pageCount,
    required List<String> conflictingNotebookIds,
    required List<String> conflictingFolderIds,
  })  : conflictingNotebookIds =
            List<String>.unmodifiable(conflictingNotebookIds),
        conflictingFolderIds = List<String>.unmodifiable(conflictingFolderIds);

  final int schemaVersion;
  final BackupScope scope;
  final DateTime exportedAt;
  final int folderCount;
  final int notebookCount;
  final int pageCount;
  final List<String> conflictingNotebookIds;
  final List<String> conflictingFolderIds;

  bool get hasConflicts =>
      conflictingNotebookIds.isNotEmpty || conflictingFolderIds.isNotEmpty;
}

/// Result returned after a successful [BackupArchiveService.restoreArchive].
class RestoreResult {
  RestoreResult({
    required this.foldersRestored,
    required this.notebooksRestored,
    required this.pagesRestored,
    required List<String> restoredNotebookIds,
    required this.strategyUsed,
  }) : restoredNotebookIds = List<String>.unmodifiable(restoredNotebookIds);

  final int foldersRestored;
  final int notebooksRestored;
  final int pagesRestored;
  final List<String> restoredNotebookIds;
  final BackupConflictStrategy strategyUsed;
}

class _ManifestData {
  const _ManifestData({
    required this.schemaVersion,
    required this.scope,
    required this.exportedAt,
  });

  final int schemaVersion;
  final BackupScope scope;
  final DateTime exportedAt;
}

class _FolderRecord {
  const _FolderRecord({
    required this.id,
    required this.name,
    required this.parentFolderId,
    required this.colorHex,
    required this.createdAt,
    required this.updatedAt,
    required this.deletedAt,
    required this.syncVersion,
  });

  final String id;
  final String name;
  final String? parentFolderId;
  final String colorHex;
  final int createdAt;
  final int updatedAt;
  final int? deletedAt;
  final int syncVersion;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'parentFolderId': parentFolderId,
        'colorHex': colorHex,
        'createdAt': createdAt,
        'updatedAt': updatedAt,
        'deletedAt': deletedAt,
        'syncVersion': syncVersion,
      };
}

class _NotebookRecord {
  const _NotebookRecord({
    required this.id,
    required this.folderId,
    required this.title,
    required this.coverStyle,
    required this.defaultPaperTemplate,
    required this.defaultPageWidthPt,
    required this.defaultPageHeightPt,
    required this.createdAt,
    required this.updatedAt,
    required this.deletedAt,
    required this.syncVersion,
  });

  final String id;
  final String? folderId;
  final String title;
  final String coverStyle;
  final String defaultPaperTemplate;
  final double defaultPageWidthPt;
  final double defaultPageHeightPt;
  final int createdAt;
  final int updatedAt;
  final int? deletedAt;
  final int syncVersion;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'folderId': folderId,
        'title': title,
        'coverStyle': coverStyle,
        'defaultPaperTemplate': defaultPaperTemplate,
        'defaultPageWidthPt': defaultPageWidthPt,
        'defaultPageHeightPt': defaultPageHeightPt,
        'createdAt': createdAt,
        'updatedAt': updatedAt,
        'deletedAt': deletedAt,
        'syncVersion': syncVersion,
      };
}

class _PageRecord {
  const _PageRecord({
    required this.id,
    required this.notebookId,
    required this.sortOrder,
    required this.pageWidthPt,
    required this.pageHeightPt,
    required this.backgroundType,
    required this.templateType,
    required this.pdfAssetId,
    required this.pdfPageIndex,
    required this.createdAt,
    required this.updatedAt,
    required this.deletedAt,
    required this.syncVersion,
  });

  final String id;
  final String notebookId;
  final int sortOrder;
  final double pageWidthPt;
  final double pageHeightPt;
  final String backgroundType;
  final String? templateType;
  final String? pdfAssetId;
  final int? pdfPageIndex;
  final int createdAt;
  final int updatedAt;
  final int? deletedAt;
  final int syncVersion;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'notebookId': notebookId,
        'sortOrder': sortOrder,
        'pageWidthPt': pageWidthPt,
        'pageHeightPt': pageHeightPt,
        'backgroundType': backgroundType,
        'templateType': templateType,
        'pdfAssetId': pdfAssetId,
        'pdfPageIndex': pdfPageIndex,
        'createdAt': createdAt,
        'updatedAt': updatedAt,
        'deletedAt': deletedAt,
        'syncVersion': syncVersion,
      };
}

class _MetadataData {
  const _MetadataData({
    required this.folders,
    required this.notebooks,
    required this.pages,
  });

  final List<_FolderRecord> folders;
  final List<_NotebookRecord> notebooks;
  final List<_PageRecord> pages;
}

class _ImageAssetEntry {
  const _ImageAssetEntry({required this.extension, required this.file});

  final String extension;
  final ArchiveFile file;
}

class _ValidatedArchive {
  const _ValidatedArchive({
    required this.manifest,
    required this.metadata,
    required this.filesByPath,
    required this.pdfAssetFiles,
    required this.imageAssetFiles,
  });

  final _ManifestData manifest;
  final _MetadataData metadata;
  final Map<String, ArchiveFile> filesByPath;
  final Map<String, ArchiveFile> pdfAssetFiles;
  final Map<String, _ImageAssetEntry> imageAssetFiles;
}

class _PageFileSnapshot {
  const _PageFileSnapshot({
    required this.file,
    required this.hadExistingFile,
    required this.previousBytes,
  });

  final File file;
  final bool hadExistingFile;
  final Uint8List? previousBytes;
}

/// Export, inspect, and conflict-safe restore service for `.noteeiei.zip`
/// notebook and full-library backup archives.
class BackupArchiveService {
  BackupArchiveService({
    required this._db,
    required this._pageStore,
    required this._assetStore,
    required this._repository,
    this._uuid = const Uuid(),
    DateTime Function()? nowUtc,
  }) : _nowUtc = nowUtc ?? (() => DateTime.now().toUtc());

  static const int currentSchemaVersion = 1;

  static const Set<String> _allowedImageExtensions = <String>{
    'png',
    'jpg',
    'jpeg',
    'webp',
    'gif',
    'heic',
  };

  static final RegExp _sha256Pattern = RegExp(r'^[a-f0-9]{64}$');
  static final RegExp _uuidPattern = RegExp(
    r'^[a-fA-F0-9]{8}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{12}$',
  );
  static final RegExp _drivePrefixPattern = RegExp(r'^[a-zA-Z]:');
  static final Set<String> _paperTemplateNames =
      PaperTemplate.values.map((t) => t.name).toSet();

  final db_schema.AppDatabase _db;
  final PageContentStore _pageStore;
  final AssetStore _assetStore;
  final LibraryRepository _repository;
  final Uuid _uuid;
  final DateTime Function() _nowUtc;
  int _rollbackTempCounter = 0;

  /// Exports a single notebook, its ancestor folder chain (root to leaf),
  /// ordered pages, and deduplicated referenced assets as a `.noteeiei.zip`.
  ///
  /// Throws [StateError] if the notebook, an ancestor folder, or a referenced
  /// asset file is missing.
  Future<Uint8List> exportNotebook(String notebookId) async {
    final notebook = await (_db.select(_db.notebooks)
          ..where((t) => t.id.equals(notebookId)))
        .getSingleOrNull();
    if (notebook == null) {
      throw StateError('Notebook not found: $notebookId');
    }

    final ancestorFolders = await _collectAncestorFolders(notebook.folderId);
    final pages = await (_db.select(_db.pages)
          ..where((t) => t.notebookId.equals(notebookId))
          ..orderBy([
            (t) => OrderingTerm.asc(t.sortOrder),
            (t) => OrderingTerm.asc(t.createdAt),
            (t) => OrderingTerm.asc(t.id),
          ]))
        .get();

    return _buildArchiveBytes(
      scope: BackupScope.notebook,
      folders: ancestorFolders.map(_folderRowToRecord).toList(growable: false),
      notebooks: [_notebookRowToRecord(notebook)],
      pages: pages.map(_pageRowToRecord).toList(growable: false),
    );
  }

  /// Exports all folders (topologically ordered root to leaf), notebooks,
  /// pages, and deduplicated referenced assets as a `.noteeiei.zip`.
  Future<Uint8List> exportLibrary() async {
    final folderRows = await (_db.select(_db.folders)
          ..orderBy([
            (t) => OrderingTerm.asc(t.createdAt),
            (t) => OrderingTerm.asc(t.id),
          ]))
        .get();
    final notebookRows = await (_db.select(_db.notebooks)
          ..orderBy([
            (t) => OrderingTerm.asc(t.createdAt),
            (t) => OrderingTerm.asc(t.id),
          ]))
        .get();
    final pageRows = await (_db.select(_db.pages)
          ..orderBy([
            (t) => OrderingTerm.asc(t.notebookId),
            (t) => OrderingTerm.asc(t.sortOrder),
            (t) => OrderingTerm.asc(t.createdAt),
            (t) => OrderingTerm.asc(t.id),
          ]))
        .get();

    final sortedFolders = _sortFoldersTopologically(
      folderRows.map(_folderRowToRecord).toList(growable: false),
      onCycle: (id) =>
          StateError('Cycle detected in folder hierarchy at "$id".'),
    );

    return _buildArchiveBytes(
      scope: BackupScope.library,
      folders: sortedFolders,
      notebooks: notebookRows.map(_notebookRowToRecord).toList(growable: false),
      pages: pageRows.map(_pageRowToRecord).toList(growable: false),
    );
  }

  /// Validates a `.noteeiei.zip` archive without writing to disk or mutating
  /// the database, and reports any conflicting folder/notebook IDs.
  Future<BackupInspection> inspectArchive(Uint8List zipBytes) async {
    final validated = _decodeAndValidateArchive(zipBytes);

    final archiveFolderIds =
        validated.metadata.folders.map((f) => f.id).toSet();
    final archiveNotebookIds =
        validated.metadata.notebooks.map((n) => n.id).toSet();

    final existingFolderIds = archiveFolderIds.isEmpty
        ? const <String>{}
        : (await (_db.select(_db.folders)
                  ..where((t) => t.id.isIn(archiveFolderIds)))
                .get())
            .map((row) => row.id)
            .toSet();
    final existingNotebookIds = archiveNotebookIds.isEmpty
        ? const <String>{}
        : (await (_db.select(_db.notebooks)
                  ..where((t) => t.id.isIn(archiveNotebookIds)))
                .get())
            .map((row) => row.id)
            .toSet();

    final conflictingFolderIds = validated.metadata.folders
        .map((f) => f.id)
        .where(existingFolderIds.contains)
        .toList(growable: false);
    final conflictingNotebookIds = validated.metadata.notebooks
        .map((n) => n.id)
        .where(existingNotebookIds.contains)
        .toList(growable: false);

    return BackupInspection(
      schemaVersion: validated.manifest.schemaVersion,
      scope: validated.manifest.scope,
      exportedAt: validated.manifest.exportedAt,
      folderCount: validated.metadata.folders.length,
      notebookCount: validated.metadata.notebooks.length,
      pageCount: validated.metadata.pages.length,
      conflictingNotebookIds: conflictingNotebookIds,
      conflictingFolderIds: conflictingFolderIds,
    );
  }

  /// Validates and restores a `.noteeiei.zip` archive using [conflictStrategy].
  ///
  /// Defaults to [BackupConflictStrategy.cloneWithNewIds], which never mutates
  /// existing folders, notebooks, or pages. [BackupConflictStrategy.overwrite]
  /// replaces matching rows/files, deletes stale pages from overwritten
  /// notebooks, and triggers asset garbage collection.
  Future<RestoreResult> restoreArchive(
    Uint8List zipBytes, {
    BackupConflictStrategy conflictStrategy =
        BackupConflictStrategy.cloneWithNewIds,
  }) async {
    // 1. Validate archive layout, entry paths, manifest, and metadata before
    // reading any asset bytes or touching disk/DB.
    final validated = _decodeAndValidateArchive(zipBytes);
    final sortedFolders = _sortFoldersTopologically(
      validated.metadata.folders,
      onCycle: (id) => InvalidBackupArchiveException(
        'Cycle detected in archive folder hierarchy at "$id".',
      ),
    );

    // 2. Parse and validate every referenced page JSON before any write.
    final pageContents = <String, PageContent>{};
    final referencedPdfIds = <String>{};
    final referencedImageIds = <String>{};

    for (final page in validated.metadata.pages) {
      final entryPath = 'pages/${page.notebookId}/${page.id}.json';
      final pageFile = validated.filesByPath[entryPath];
      if (pageFile == null) {
        throw InvalidBackupArchiveException(
          'Missing page JSON entry "$entryPath" in backup archive.',
        );
      }

      final content = _parsePageContentEntry(pageFile, entryPath);
      pageContents[page.id] = content;

      final pdfAssetId = page.pdfAssetId;
      if (pdfAssetId != null) {
        referencedPdfIds.add(pdfAssetId);
      }
      for (final image in content.images) {
        _validateAssetIdOrThrow(
          image.assetId,
          'ImageElement.assetId in "$entryPath"',
        );
        referencedImageIds.add(image.assetId);
      }
    }

    // 3. Read all referenced asset bytes into memory and confirm completeness
    // before writing anything to disk.
    final pdfBytesToStore = <String, Uint8List>{};
    for (final pdfId in referencedPdfIds) {
      final archiveEntry = validated.pdfAssetFiles[pdfId];
      if (archiveEntry != null) {
        pdfBytesToStore[pdfId] = _readEntryBytes(
          archiveEntry,
          'assets/pdfs/$pdfId.pdf',
        );
      } else if (!_assetStore.resolvePdfFile(pdfId).existsSync()) {
        throw InvalidBackupArchiveException(
          'Missing referenced PDF asset "$pdfId" in backup archive.',
        );
      }
    }

    final imageBytesToStore = <String, ({String ext, Uint8List bytes})>{};
    for (final imageId in referencedImageIds) {
      final archiveEntry = validated.imageAssetFiles[imageId];
      if (archiveEntry != null) {
        imageBytesToStore[imageId] = (
          ext: archiveEntry.extension,
          bytes: _readEntryBytes(
            archiveEntry.file,
            'assets/images/$imageId.${archiveEntry.extension}',
          ),
        );
      } else if (_assetStore.resolveImageFile(imageId) == null) {
        throw InvalidBackupArchiveException(
          'Missing referenced image asset "$imageId" in backup archive.',
        );
      }
    }

    // 4. For overwrite, validate cross-graph folder acyclicity and confirm no
    // backup page ID belongs to a different local notebook before writing files.
    final existingFolderRows = await _db.select(_db.folders).get();
    final existingFolderIds = existingFolderRows.map((row) => row.id).toSet();
    final incomingPageIds = validated.metadata.pages.map((p) => p.id).toSet();
    if (conflictStrategy == BackupConflictStrategy.overwrite) {
      final archiveFolderIds = sortedFolders.map((f) => f.id).toSet();
      final mergedFoldersById = <String, _FolderRecord>{
        for (final row in existingFolderRows) row.id: _folderRowToRecord(row),
      };
      for (final folder in sortedFolders) {
        final parentId = folder.parentFolderId;
        final resolvedParentId = parentId == null
            ? null
            : (archiveFolderIds.contains(parentId) ||
                    existingFolderIds.contains(parentId))
                ? parentId
                : null;
        mergedFoldersById[folder.id] = _FolderRecord(
          id: folder.id,
          name: folder.name,
          parentFolderId: resolvedParentId,
          colorHex: folder.colorHex,
          createdAt: folder.createdAt,
          updatedAt: folder.updatedAt,
          deletedAt: folder.deletedAt,
          syncVersion: folder.syncVersion,
        );
      }
      _sortFoldersTopologically(
        mergedFoldersById.values.toList(growable: false),
        onCycle: (id) => InvalidBackupArchiveException(
          'Overwrite restore would create a cycle in folder hierarchy at "$id".',
        ),
      );

      if (incomingPageIds.isNotEmpty) {
        final existingPagesById = <String, db_schema.Page>{
          for (final row in await (_db.select(_db.pages)
                ..where((t) => t.id.isIn(incomingPageIds)))
              .get())
            row.id: row,
        };
        for (final page in validated.metadata.pages) {
          final existing = existingPagesById[page.id];
          if (existing != null && existing.notebookId != page.notebookId) {
            throw InvalidBackupArchiveException(
              'Page "${page.id}" already exists in a different local notebook '
              '("${existing.notebookId}").',
            );
          }
        }
      }
    }

    // 5. Persist referenced assets via content-addressed AssetStore. SHA-256
    // IDs match identically; legacy UUID-keyed assets remap cleanly to SHA-256.
    final pdfAssetIdMap = <String, String>{};
    for (final entry in pdfBytesToStore.entries) {
      pdfAssetIdMap[entry.key] = await _assetStore.storePdfBytes(entry.value);
    }

    final imageAssetIdMap = <String, String>{};
    for (final entry in imageBytesToStore.entries) {
      imageAssetIdMap[entry.key] = await _assetStore.storeImageBytes(
        entry.value.bytes,
        extension: entry.value.ext,
      );
    }

    final remappedContents = <String, PageContent>{
      for (final entry in pageContents.entries)
        entry.key: _remapPageImageAssetIds(entry.value, imageAssetIdMap),
    };

    final pagesByNotebook = _groupAndSortPagesByNotebook(
      validated.metadata.pages,
    );

    switch (conflictStrategy) {
      case BackupConflictStrategy.cloneWithNewIds:
        return _restoreCloneWithNewIds(
          sortedFolders: sortedFolders,
          notebooks: validated.metadata.notebooks,
          pagesByNotebook: pagesByNotebook,
          remappedContents: remappedContents,
          pdfAssetIdMap: pdfAssetIdMap,
          existingFolderIds: existingFolderIds,
        );
      case BackupConflictStrategy.overwrite:
        return _restoreOverwrite(
          sortedFolders: sortedFolders,
          notebooks: validated.metadata.notebooks,
          pagesByNotebook: pagesByNotebook,
          remappedContents: remappedContents,
          pdfAssetIdMap: pdfAssetIdMap,
          existingFolderIds: existingFolderIds,
        );
    }
  }

  Future<RestoreResult> _restoreCloneWithNewIds({
    required List<_FolderRecord> sortedFolders,
    required List<_NotebookRecord> notebooks,
    required Map<String, List<_PageRecord>> pagesByNotebook,
    required Map<String, PageContent> remappedContents,
    required Map<String, String> pdfAssetIdMap,
    required Set<String> existingFolderIds,
  }) async {
    final folderIdMap = <String, String>{
      for (final folder in sortedFolders) folder.id: _uuid.v4(),
    };
    final notebookIdMap = <String, String>{
      for (final notebook in notebooks) notebook.id: _uuid.v4(),
    };
    final pageIdMap = <String, String>{};
    for (final pages in pagesByNotebook.values) {
      for (final page in pages) {
        pageIdMap[page.id] = _uuid.v4();
      }
    }

    final createdNotebookDirs = <String>{};
    try {
      for (final notebook in notebooks) {
        final newNotebookId = notebookIdMap[notebook.id]!;
        final notebookPages = pagesByNotebook[notebook.id] ?? const [];
        if (notebookPages.isNotEmpty) {
          createdNotebookDirs.add(newNotebookId);
        }
        for (final page in notebookPages) {
          final newPageId = pageIdMap[page.id]!;
          await _pageStore.writePageContent(
            newNotebookId,
            newPageId,
            remappedContents[page.id]!,
          );
        }
      }

      await _db.transaction(() async {
        for (final folder in sortedFolders) {
          final newFolderId = folderIdMap[folder.id]!;
          final parentId = folder.parentFolderId;
          final resolvedParentId = parentId == null
              ? null
              : folderIdMap[parentId] ??
                  (existingFolderIds.contains(parentId) ? parentId : null);

          await _db.into(_db.folders).insert(
                db_schema.FoldersCompanion.insert(
                  id: newFolderId,
                  createdAt: folder.createdAt,
                  updatedAt: folder.updatedAt,
                  deletedAt: Value(folder.deletedAt),
                  syncVersion: Value(folder.syncVersion),
                  name: folder.name,
                  parentFolderId: Value(resolvedParentId),
                  colorHex: folder.colorHex,
                ),
              );
        }

        for (final notebook in notebooks) {
          final newNotebookId = notebookIdMap[notebook.id]!;
          final folderId = notebook.folderId;
          final resolvedFolderId = folderId == null
              ? null
              : folderIdMap[folderId] ??
                  (existingFolderIds.contains(folderId) ? folderId : null);

          await _db.into(_db.notebooks).insert(
                db_schema.NotebooksCompanion.insert(
                  id: newNotebookId,
                  createdAt: notebook.createdAt,
                  updatedAt: notebook.updatedAt,
                  deletedAt: Value(notebook.deletedAt),
                  syncVersion: Value(notebook.syncVersion),
                  folderId: Value(resolvedFolderId),
                  title: notebook.title,
                  coverStyle: notebook.coverStyle,
                  defaultPaperTemplate: notebook.defaultPaperTemplate,
                  defaultPageWidthPt: notebook.defaultPageWidthPt,
                  defaultPageHeightPt: notebook.defaultPageHeightPt,
                ),
              );
        }

        for (final notebook in notebooks) {
          final newNotebookId = notebookIdMap[notebook.id]!;
          final notebookPages = pagesByNotebook[notebook.id] ?? const [];
          for (var i = 0; i < notebookPages.length; i++) {
            final page = notebookPages[i];
            final newPageId = pageIdMap[page.id]!;
            final resolvedPdfId = page.pdfAssetId == null
                ? null
                : pdfAssetIdMap[page.pdfAssetId!] ?? page.pdfAssetId!;

            await _db.into(_db.pages).insert(
                  db_schema.PagesCompanion.insert(
                    id: newPageId,
                    createdAt: page.createdAt,
                    updatedAt: page.updatedAt,
                    deletedAt: Value(page.deletedAt),
                    syncVersion: Value(page.syncVersion),
                    notebookId: newNotebookId,
                    sortOrder: i,
                    pageWidthPt: page.pageWidthPt,
                    pageHeightPt: page.pageHeightPt,
                    backgroundType: page.backgroundType,
                    templateType: Value(page.templateType),
                    pdfAssetId: Value(resolvedPdfId),
                    pdfPageIndex: Value(page.pdfPageIndex),
                  ),
                );
          }
        }
      });
    } catch (_) {
      for (final notebookId in createdNotebookDirs) {
        await _safeDeleteNotebookDir(notebookId);
      }
      rethrow;
    }

    return RestoreResult(
      foldersRestored: sortedFolders.length,
      notebooksRestored: notebooks.length,
      pagesRestored: pageIdMap.length,
      restoredNotebookIds: notebooks
          .map((n) => notebookIdMap[n.id]!)
          .toList(growable: false),
      strategyUsed: BackupConflictStrategy.cloneWithNewIds,
    );
  }

  Future<RestoreResult> _restoreOverwrite({
    required List<_FolderRecord> sortedFolders,
    required List<_NotebookRecord> notebooks,
    required Map<String, List<_PageRecord>> pagesByNotebook,
    required Map<String, PageContent> remappedContents,
    required Map<String, String> pdfAssetIdMap,
    required Set<String> existingFolderIds,
  }) async {
    final archiveFolderIds = sortedFolders.map((f) => f.id).toSet();
    final notebookIds = notebooks.map((n) => n.id).toSet();

    final stalePages = <db_schema.Page>[];
    if (notebookIds.isNotEmpty) {
      final existingPages = await (_db.select(_db.pages)
            ..where((t) => t.notebookId.isIn(notebookIds)))
          .get();
      for (final existing in existingPages) {
        final keptIds =
            (pagesByNotebook[existing.notebookId] ?? const <_PageRecord>[])
                .map((p) => p.id)
                .toSet();
        if (!keptIds.contains(existing.id)) {
          stalePages.add(existing);
        }
      }
    }

    final snapshots = <_PageFileSnapshot>[];
    var totalPages = 0;

    try {
      for (final notebook in notebooks) {
        final notebookPages = pagesByNotebook[notebook.id] ?? const [];
        for (final page in notebookPages) {
          final targetFile = _pageStore.pageFile(notebook.id, page.id);
          final hadExistingFile = await targetFile.exists();
          final previousBytes =
              hadExistingFile ? await targetFile.readAsBytes() : null;
          snapshots.add(
            _PageFileSnapshot(
              file: targetFile,
              hadExistingFile: hadExistingFile,
              previousBytes: previousBytes,
            ),
          );

          await _pageStore.writePageContent(
            notebook.id,
            page.id,
            remappedContents[page.id]!,
          );
          totalPages++;
        }
      }

      await _db.transaction(() async {
        for (final folder in sortedFolders) {
          final parentId = folder.parentFolderId;
          final resolvedParentId = parentId == null
              ? null
              : (archiveFolderIds.contains(parentId) ||
                      existingFolderIds.contains(parentId))
                  ? parentId
                  : null;

          await _db.into(_db.folders).insertOnConflictUpdate(
                db_schema.FoldersCompanion.insert(
                  id: folder.id,
                  createdAt: folder.createdAt,
                  updatedAt: folder.updatedAt,
                  deletedAt: Value(folder.deletedAt),
                  syncVersion: Value(folder.syncVersion),
                  name: folder.name,
                  parentFolderId: Value(resolvedParentId),
                  colorHex: folder.colorHex,
                ),
              );
        }

        for (final notebook in notebooks) {
          final folderId = notebook.folderId;
          final resolvedFolderId = folderId == null
              ? null
              : (archiveFolderIds.contains(folderId) ||
                      existingFolderIds.contains(folderId))
                  ? folderId
                  : null;

          await _db.into(_db.notebooks).insertOnConflictUpdate(
                db_schema.NotebooksCompanion.insert(
                  id: notebook.id,
                  createdAt: notebook.createdAt,
                  updatedAt: notebook.updatedAt,
                  deletedAt: Value(notebook.deletedAt),
                  syncVersion: Value(notebook.syncVersion),
                  folderId: Value(resolvedFolderId),
                  title: notebook.title,
                  coverStyle: notebook.coverStyle,
                  defaultPaperTemplate: notebook.defaultPaperTemplate,
                  defaultPageWidthPt: notebook.defaultPageWidthPt,
                  defaultPageHeightPt: notebook.defaultPageHeightPt,
                ),
              );
        }

        if (stalePages.isNotEmpty) {
          final stalePageIds = stalePages.map((p) => p.id).toSet();
          await (_db.delete(_db.pages)
                ..where((t) => t.id.isIn(stalePageIds)))
              .go();
        }

        for (final notebook in notebooks) {
          final notebookPages = pagesByNotebook[notebook.id] ?? const [];
          for (var i = 0; i < notebookPages.length; i++) {
            final page = notebookPages[i];
            final resolvedPdfId = page.pdfAssetId == null
                ? null
                : pdfAssetIdMap[page.pdfAssetId!] ?? page.pdfAssetId!;

            await _db.into(_db.pages).insertOnConflictUpdate(
                  db_schema.PagesCompanion.insert(
                    id: page.id,
                    createdAt: page.createdAt,
                    updatedAt: page.updatedAt,
                    deletedAt: Value(page.deletedAt),
                    syncVersion: Value(page.syncVersion),
                    notebookId: notebook.id,
                    sortOrder: i,
                    pageWidthPt: page.pageWidthPt,
                    pageHeightPt: page.pageHeightPt,
                    backgroundType: page.backgroundType,
                    templateType: Value(page.templateType),
                    pdfAssetId: Value(resolvedPdfId),
                    pdfPageIndex: Value(page.pdfPageIndex),
                  ),
                );
          }
        }
      });
    } catch (_) {
      for (final snapshot in snapshots.reversed) {
        await _safeRestorePageFile(snapshot);
      }
      rethrow;
    }

    for (final stalePage in stalePages) {
      await _pageStore.deletePageFile(stalePage.notebookId, stalePage.id);
    }
    await _repository.runAssetGarbageCollection();

    return RestoreResult(
      foldersRestored: sortedFolders.length,
      notebooksRestored: notebooks.length,
      pagesRestored: totalPages,
      restoredNotebookIds: notebooks.map((n) => n.id).toList(growable: false),
      strategyUsed: BackupConflictStrategy.overwrite,
    );
  }

  Future<List<db_schema.Folder>> _collectAncestorFolders(
    String? startingFolderId,
  ) async {
    final reversed = <db_schema.Folder>[];
    final visited = <String>{};
    var currentId = startingFolderId;

    while (currentId != null) {
      if (!visited.add(currentId)) {
        throw StateError('Cycle detected in folder hierarchy at "$currentId".');
      }
      final row = await (_db.select(_db.folders)
            ..where((t) => t.id.equals(currentId!)))
          .getSingleOrNull();
      if (row == null) {
        throw StateError('Ancestor folder not found: $currentId');
      }
      reversed.add(row);
      currentId = row.parentFolderId;
    }

    return reversed.reversed.toList(growable: false);
  }

  Future<Uint8List> _buildArchiveBytes({
    required BackupScope scope,
    required List<_FolderRecord> folders,
    required List<_NotebookRecord> notebooks,
    required List<_PageRecord> pages,
  }) async {
    final archive = Archive();

    final manifest = <String, dynamic>{
      'schemaVersion': currentSchemaVersion,
      'scope': scope.name,
      'exportedAt': _nowUtc().toUtc().toIso8601String(),
    };
    final metadata = <String, dynamic>{
      'folders': folders.map((f) => f.toJson()).toList(growable: false),
      'notebooks': notebooks.map((n) => n.toJson()).toList(growable: false),
      'pages': pages.map((p) => p.toJson()).toList(growable: false),
    };

    archive.addFile(
      ArchiveFile.bytes('manifest.json', utf8.encode(jsonEncode(manifest))),
    );
    archive.addFile(
      ArchiveFile.bytes('metadata.json', utf8.encode(jsonEncode(metadata))),
    );

    final addedPdfAssetIds = <String>{};
    final addedImageAssetIds = <String>{};

    for (final page in pages) {
      final content = await _pageStore.readPageContent(page.notebookId, page.id);
      final encodedPage = utf8.encode(jsonEncode(content.toJson()));
      archive.addFile(
        ArchiveFile.bytes('pages/${page.notebookId}/${page.id}.json', encodedPage),
      );

      final pdfAssetId = page.pdfAssetId;
      if (pdfAssetId != null) {
        addedPdfAssetIds.add(pdfAssetId);
      }
      for (final image in content.images) {
        addedImageAssetIds.add(image.assetId);
      }
    }

    for (final pdfAssetId in addedPdfAssetIds) {
      final pdfFile = _assetStore.resolvePdfFile(pdfAssetId);
      if (!await pdfFile.exists()) {
        throw StateError('Referenced PDF asset file not found: $pdfAssetId');
      }
      final bytes = await pdfFile.readAsBytes();
      archive.addFile(
        ArchiveFile.bytes('assets/pdfs/$pdfAssetId.pdf', bytes),
      );
    }

    for (final imageAssetId in addedImageAssetIds) {
      final imageFile = _assetStore.resolveImageFile(imageAssetId);
      if (imageFile == null) {
        throw StateError(
          'Referenced image asset file not found: $imageAssetId',
        );
      }
      final ext = p.extension(imageFile.path).toLowerCase();
      final bytes = await imageFile.readAsBytes();
      archive.addFile(
        ArchiveFile.bytes('assets/images/$imageAssetId$ext', bytes),
      );
    }

    return ZipEncoder().encodeBytes(archive);
  }

  _ValidatedArchive _decodeAndValidateArchive(Uint8List zipBytes) {
    if (zipBytes.isEmpty) {
      throw const InvalidBackupArchiveException('Backup archive is empty.');
    }

    final seenEntryNames = <String>{};
    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(
        zipBytes,
        verify: true,
        callback: (entry) {
          if (entry.isSymbolicLink || (entry.mode & 0xf000) == 0xa000) {
            throw InvalidBackupArchiveException(
              'Symbolic links are not allowed in backup archive: "${entry.name}".',
            );
          }
          _validateArchiveEntryPath(
            entry.name,
            isDirectory: entry.isDirectory,
          );
          if (!seenEntryNames.add(entry.name)) {
            throw InvalidBackupArchiveException(
              'Duplicate entry in backup archive: "${entry.name}".',
            );
          }
        },
      );
    } on InvalidBackupArchiveException {
      rethrow;
    } on ArchiveException catch (e) {
      throw InvalidBackupArchiveException('Malformed zip archive: ${e.message}');
    } on FormatException catch (e) {
      throw InvalidBackupArchiveException('Malformed zip archive: ${e.message}');
    } on Exception catch (e) {
      throw InvalidBackupArchiveException('Unable to decode zip archive: $e');
    }

    if (archive.isEmpty) {
      throw const InvalidBackupArchiveException('Backup archive is empty.');
    }

    final filesByPath = <String, ArchiveFile>{};
    final pdfAssetFiles = <String, ArchiveFile>{};
    final imageAssetFiles = <String, _ImageAssetEntry>{};

    for (final entry in archive) {
      if (entry.isDirectory) continue;
      filesByPath[entry.name] = entry;

      if (entry.name.startsWith('assets/pdfs/')) {
        final fileName = entry.name.substring('assets/pdfs/'.length);
        final assetId = fileName.substring(0, fileName.length - '.pdf'.length);
        pdfAssetFiles[assetId] = entry;
      } else if (entry.name.startsWith('assets/images/')) {
        final fileName = entry.name.substring('assets/images/'.length);
        final dotIndex = fileName.lastIndexOf('.');
        final assetId = fileName.substring(0, dotIndex);
        final ext = fileName.substring(dotIndex + 1);
        if (imageAssetFiles.containsKey(assetId)) {
          throw InvalidBackupArchiveException(
            'Duplicate image asset ID "$assetId" in backup archive.',
          );
        }
        imageAssetFiles[assetId] = _ImageAssetEntry(extension: ext, file: entry);
      }
    }

    final manifestFile = filesByPath['manifest.json'];
    if (manifestFile == null) {
      throw const InvalidBackupArchiveException(
        'Missing manifest.json in backup archive.',
      );
    }
    final metadataFile = filesByPath['metadata.json'];
    if (metadataFile == null) {
      throw const InvalidBackupArchiveException(
        'Missing metadata.json in backup archive.',
      );
    }

    final manifest = _parseManifest(manifestFile);
    final metadata = _parseMetadata(metadataFile, manifest.scope);

    return _ValidatedArchive(
      manifest: manifest,
      metadata: metadata,
      filesByPath: filesByPath,
      pdfAssetFiles: pdfAssetFiles,
      imageAssetFiles: imageAssetFiles,
    );
  }

  void _validateArchiveEntryPath(
    String entryPath, {
    required bool isDirectory,
  }) {
    if (entryPath.isEmpty) {
      throw const InvalidBackupArchiveException(
        'Archive contains an empty entry path.',
      );
    }
    for (final codeUnit in entryPath.codeUnits) {
      if (codeUnit < 0x20 || codeUnit == 0x7F) {
        throw InvalidBackupArchiveException(
          'Archive entry path contains control or null character: "$entryPath".',
        );
      }
    }
    if (entryPath.startsWith('/') || entryPath.startsWith(r'\')) {
      throw InvalidBackupArchiveException(
        'Archive entry path must be relative: "$entryPath".',
      );
    }
    if (_drivePrefixPattern.hasMatch(entryPath) || entryPath.contains(':')) {
      throw InvalidBackupArchiveException(
        'Archive entry path contains disallowed drive prefix or colon: "$entryPath".',
      );
    }
    if (entryPath.contains(r'\')) {
      throw InvalidBackupArchiveException(
        'Archive entry path contains disallowed backslash separator: "$entryPath".',
      );
    }

    final normalized = isDirectory && entryPath.endsWith('/')
        ? entryPath.substring(0, entryPath.length - 1)
        : entryPath;
    if (normalized.isEmpty) {
      throw InvalidBackupArchiveException(
        'Invalid archive entry path: "$entryPath".',
      );
    }

    final segments = normalized.split('/');
    for (final segment in segments) {
      if (segment.isEmpty || segment == '.' || segment == '..') {
        throw InvalidBackupArchiveException(
          'Archive entry path contains traversal or empty segment: "$entryPath".',
        );
      }
    }

    if (isDirectory) {
      final isAllowedDir = (segments.length == 1 &&
              (segments[0] == 'pages' || segments[0] == 'assets')) ||
          (segments.length == 2 &&
              segments[0] == 'pages' &&
              _isSafeId(segments[1])) ||
          (segments.length == 2 &&
              segments[0] == 'assets' &&
              (segments[1] == 'pdfs' || segments[1] == 'images'));
      if (!isAllowedDir) {
        throw InvalidBackupArchiveException(
          'Archive directory entry is outside expected layout: "$entryPath".',
        );
      }
      return;
    }

    if (segments.length == 1 &&
        (segments[0] == 'manifest.json' || segments[0] == 'metadata.json')) {
      return;
    }

    if (segments.length == 3 && segments[0] == 'pages') {
      final notebookId = segments[1];
      final fileName = segments[2];
      if (!_isSafeId(notebookId) || !fileName.endsWith('.json')) {
        throw InvalidBackupArchiveException(
          'Invalid page archive entry path: "$entryPath".',
        );
      }
      final pageId = fileName.substring(0, fileName.length - '.json'.length);
      if (!_isSafeId(pageId)) {
        throw InvalidBackupArchiveException(
          'Invalid page ID in archive entry path: "$entryPath".',
        );
      }
      return;
    }

    if (segments.length == 3 &&
        segments[0] == 'assets' &&
        segments[1] == 'pdfs') {
      final fileName = segments[2];
      if (!fileName.endsWith('.pdf')) {
        throw InvalidBackupArchiveException(
          'Invalid PDF asset extension in archive entry path: "$entryPath".',
        );
      }
      final assetId = fileName.substring(0, fileName.length - '.pdf'.length);
      if (!_isValidAssetId(assetId)) {
        throw InvalidBackupArchiveException(
          'Invalid PDF asset ID in archive entry path: "$entryPath".',
        );
      }
      return;
    }

    if (segments.length == 3 &&
        segments[0] == 'assets' &&
        segments[1] == 'images') {
      final fileName = segments[2];
      final dotIndex = fileName.lastIndexOf('.');
      if (dotIndex <= 0 || dotIndex == fileName.length - 1) {
        throw InvalidBackupArchiveException(
          'Invalid image asset filename in archive entry path: "$entryPath".',
        );
      }
      final assetId = fileName.substring(0, dotIndex);
      final ext = fileName.substring(dotIndex + 1);
      if (!_isValidAssetId(assetId) || !_allowedImageExtensions.contains(ext)) {
        throw InvalidBackupArchiveException(
          'Invalid image asset ID or extension in archive entry path: "$entryPath".',
        );
      }
      return;
    }

    throw InvalidBackupArchiveException(
      'Archive entry is outside expected backup layout: "$entryPath".',
    );
  }

  _ManifestData _parseManifest(ArchiveFile file) {
    final json = _decodeJsonObject(file, 'manifest.json');

    final schemaVersion = json['schemaVersion'];
    if (schemaVersion is! int || schemaVersion != currentSchemaVersion) {
      throw InvalidBackupArchiveException(
        'Unsupported manifest schemaVersion: $schemaVersion '
        '(expected $currentSchemaVersion).',
      );
    }

    final rawScope = json['scope'];
    final BackupScope scope;
    if (rawScope == BackupScope.notebook.name) {
      scope = BackupScope.notebook;
    } else if (rawScope == BackupScope.library.name) {
      scope = BackupScope.library;
    } else {
      throw InvalidBackupArchiveException(
        'Invalid manifest scope: "$rawScope".',
      );
    }

    final rawExportedAt = json['exportedAt'];
    if (rawExportedAt is! String || rawExportedAt.isEmpty) {
      throw const InvalidBackupArchiveException(
        'Missing or invalid manifest exportedAt timestamp.',
      );
    }
    final exportedAt = DateTime.tryParse(rawExportedAt)?.toUtc();
    if (exportedAt == null) {
      throw InvalidBackupArchiveException(
        'Invalid ISO-8601 manifest exportedAt timestamp: "$rawExportedAt".',
      );
    }

    return _ManifestData(
      schemaVersion: schemaVersion,
      scope: scope,
      exportedAt: exportedAt,
    );
  }

  _MetadataData _parseMetadata(ArchiveFile file, BackupScope scope) {
    final json = _decodeJsonObject(file, 'metadata.json');

    final rawFolders = json['folders'];
    final rawNotebooks = json['notebooks'];
    final rawPages = json['pages'];
    if (rawFolders is! List<dynamic> ||
        rawNotebooks is! List<dynamic> ||
        rawPages is! List<dynamic>) {
      throw const InvalidBackupArchiveException(
        'metadata.json must contain folders, notebooks, and pages arrays.',
      );
    }

    final folders = <_FolderRecord>[];
    final seenFolderIds = <String>{};
    for (var i = 0; i < rawFolders.length; i++) {
      final item = _requireMap(rawFolders[i], 'metadata.folders[$i]');
      final id = _requireSafeId(item['id'], 'metadata.folders[$i].id');
      if (!seenFolderIds.add(id)) {
        throw InvalidBackupArchiveException(
          'Duplicate folder ID "$id" in metadata.json.',
        );
      }
      final parentFolderId = _optionalSafeId(
        item['parentFolderId'],
        'metadata.folders[$i].parentFolderId',
      );
      folders.add(
        _FolderRecord(
          id: id,
          name: _requireString(item['name'], 'metadata.folders[$i].name'),
          parentFolderId: parentFolderId,
          colorHex:
              _requireString(item['colorHex'], 'metadata.folders[$i].colorHex'),
          createdAt: _requireInt(
            item['createdAt'],
            'metadata.folders[$i].createdAt',
          ),
          updatedAt: _requireInt(
            item['updatedAt'],
            'metadata.folders[$i].updatedAt',
          ),
          deletedAt: _optionalInt(
            item['deletedAt'],
            'metadata.folders[$i].deletedAt',
          ),
          syncVersion: _optionalNonNegativeIntOrZero(
            item['syncVersion'],
            'metadata.folders[$i].syncVersion',
          ),
        ),
      );
    }

    final notebooks = <_NotebookRecord>[];
    final seenNotebookIds = <String>{};
    for (var i = 0; i < rawNotebooks.length; i++) {
      final item = _requireMap(rawNotebooks[i], 'metadata.notebooks[$i]');
      final id = _requireSafeId(item['id'], 'metadata.notebooks[$i].id');
      if (!seenNotebookIds.add(id)) {
        throw InvalidBackupArchiveException(
          'Duplicate notebook ID "$id" in metadata.json.',
        );
      }
      final templateName = _requireString(
        item['defaultPaperTemplate'],
        'metadata.notebooks[$i].defaultPaperTemplate',
      );
      if (!_paperTemplateNames.contains(templateName)) {
        throw InvalidBackupArchiveException(
          'Invalid defaultPaperTemplate "$templateName" at '
          'metadata.notebooks[$i].',
        );
      }
      notebooks.add(
        _NotebookRecord(
          id: id,
          folderId: _optionalSafeId(
            item['folderId'],
            'metadata.notebooks[$i].folderId',
          ),
          title: _requireString(item['title'], 'metadata.notebooks[$i].title'),
          coverStyle: _requireString(
            item['coverStyle'],
            'metadata.notebooks[$i].coverStyle',
          ),
          defaultPaperTemplate: templateName,
          defaultPageWidthPt: _requirePositiveDouble(
            item['defaultPageWidthPt'],
            'metadata.notebooks[$i].defaultPageWidthPt',
          ),
          defaultPageHeightPt: _requirePositiveDouble(
            item['defaultPageHeightPt'],
            'metadata.notebooks[$i].defaultPageHeightPt',
          ),
          createdAt: _requireInt(
            item['createdAt'],
            'metadata.notebooks[$i].createdAt',
          ),
          updatedAt: _requireInt(
            item['updatedAt'],
            'metadata.notebooks[$i].updatedAt',
          ),
          deletedAt: _optionalInt(
            item['deletedAt'],
            'metadata.notebooks[$i].deletedAt',
          ),
          syncVersion: _optionalNonNegativeIntOrZero(
            item['syncVersion'],
            'metadata.notebooks[$i].syncVersion',
          ),
        ),
      );
    }

    if (scope == BackupScope.notebook && notebooks.length != 1) {
      throw InvalidBackupArchiveException(
        'Notebook-scope backup must contain exactly 1 notebook, '
        'found ${notebooks.length}.',
      );
    }

    final pages = <_PageRecord>[];
    final seenPageIds = <String>{};
    for (var i = 0; i < rawPages.length; i++) {
      final item = _requireMap(rawPages[i], 'metadata.pages[$i]');
      final id = _requireSafeId(item['id'], 'metadata.pages[$i].id');
      if (!seenPageIds.add(id)) {
        throw InvalidBackupArchiveException(
          'Duplicate page ID "$id" in metadata.json.',
        );
      }
      final notebookId = _requireSafeId(
        item['notebookId'],
        'metadata.pages[$i].notebookId',
      );
      if (!seenNotebookIds.contains(notebookId)) {
        throw InvalidBackupArchiveException(
          'Page "$id" references unknown notebookId "$notebookId".',
        );
      }
      final backgroundType = _requireString(
        item['backgroundType'],
        'metadata.pages[$i].backgroundType',
      );
      if (backgroundType != 'template' && backgroundType != 'pdf') {
        throw InvalidBackupArchiveException(
          'Invalid backgroundType "$backgroundType" at metadata.pages[$i].',
        );
      }
      final rawTemplateType = item['templateType'];
      String? templateType;
      if (rawTemplateType != null) {
        if (rawTemplateType is! String ||
            !_paperTemplateNames.contains(rawTemplateType)) {
          throw InvalidBackupArchiveException(
            'Invalid templateType "$rawTemplateType" at metadata.pages[$i].',
          );
        }
        templateType = rawTemplateType;
      }
      final rawPdfAssetId = item['pdfAssetId'];
      String? pdfAssetId;
      if (rawPdfAssetId != null) {
        if (rawPdfAssetId is! String || !_isValidAssetId(rawPdfAssetId)) {
          throw InvalidBackupArchiveException(
            'Invalid pdfAssetId "$rawPdfAssetId" at metadata.pages[$i].',
          );
        }
        pdfAssetId = rawPdfAssetId;
      }
      final pdfPageIndex = _optionalInt(
        item['pdfPageIndex'],
        'metadata.pages[$i].pdfPageIndex',
      );
      if (pdfPageIndex != null && pdfPageIndex < 0) {
        throw InvalidBackupArchiveException(
          'Negative pdfPageIndex $pdfPageIndex at metadata.pages[$i].',
        );
      }

      pages.add(
        _PageRecord(
          id: id,
          notebookId: notebookId,
          sortOrder: _requireInt(
            item['sortOrder'],
            'metadata.pages[$i].sortOrder',
          ),
          pageWidthPt: _requirePositiveDouble(
            item['pageWidthPt'],
            'metadata.pages[$i].pageWidthPt',
          ),
          pageHeightPt: _requirePositiveDouble(
            item['pageHeightPt'],
            'metadata.pages[$i].pageHeightPt',
          ),
          backgroundType: backgroundType,
          templateType: templateType,
          pdfAssetId: pdfAssetId,
          pdfPageIndex: pdfPageIndex,
          createdAt: _requireInt(
            item['createdAt'],
            'metadata.pages[$i].createdAt',
          ),
          updatedAt: _requireInt(
            item['updatedAt'],
            'metadata.pages[$i].updatedAt',
          ),
          deletedAt: _optionalInt(
            item['deletedAt'],
            'metadata.pages[$i].deletedAt',
          ),
          syncVersion: _optionalNonNegativeIntOrZero(
            item['syncVersion'],
            'metadata.pages[$i].syncVersion',
          ),
        ),
      );
    }

    // Detect folder cycles during inspect as well as restore.
    _sortFoldersTopologically(
      folders,
      onCycle: (id) => InvalidBackupArchiveException(
        'Cycle detected in archive folder hierarchy at "$id".',
      ),
    );

    return _MetadataData(
      folders: folders,
      notebooks: notebooks,
      pages: pages,
    );
  }

  PageContent _parsePageContentEntry(ArchiveFile file, String entryPath) {
    final json = _decodeJsonObject(file, entryPath);
    final rawVersion = json['schemaVersion'];
    if (rawVersion is! int) {
      throw InvalidBackupArchiveException(
        'Missing or non-integer schemaVersion in "$entryPath".',
      );
    }
    if (rawVersion != PageContent.currentSchemaVersion) {
      throw InvalidBackupArchiveException(
        'Unsupported page schemaVersion $rawVersion in "$entryPath" '
        '(expected ${PageContent.currentSchemaVersion}).',
      );
    }

    try {
      return PageContent.fromJson(json);
    } on CorruptPageContentException catch (e) {
      throw InvalidBackupArchiveException(
        'Corrupt page content in "$entryPath": ${e.message}',
      );
    } on FormatException catch (e) {
      throw InvalidBackupArchiveException(
        'Malformed page content in "$entryPath": ${e.message}',
      );
    } on TypeError catch (e) {
      throw InvalidBackupArchiveException(
        'Invalid field type in "$entryPath": $e',
      );
    } on ArgumentError catch (e) {
      throw InvalidBackupArchiveException(
        'Invalid element value in "$entryPath": $e',
      );
    }
  }

  Map<String, dynamic> _decodeJsonObject(ArchiveFile file, String entryPath) {
    final bytes = _readEntryBytes(file, entryPath);
    try {
      final raw = utf8.decode(bytes);
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        throw InvalidBackupArchiveException(
          'Expected JSON object in "$entryPath", got ${decoded.runtimeType}.',
        );
      }
      return decoded;
    } on InvalidBackupArchiveException {
      rethrow;
    } on FormatException catch (e) {
      throw InvalidBackupArchiveException(
        'Malformed UTF-8 or JSON in "$entryPath": ${e.message}',
      );
    }
  }

  Uint8List _readEntryBytes(ArchiveFile file, String entryPath) {
    try {
      return file.readBytes() ?? Uint8List(0);
    } on ArchiveException catch (e) {
      throw InvalidBackupArchiveException(
        'Corrupt archive entry "$entryPath": ${e.message}',
      );
    } on FormatException catch (e) {
      throw InvalidBackupArchiveException(
        'Corrupt archive entry "$entryPath": ${e.message}',
      );
    } on Exception catch (e) {
      throw InvalidBackupArchiveException(
        'Failed to read archive entry "$entryPath": $e',
      );
    }
  }

  List<_FolderRecord> _sortFoldersTopologically(
    List<_FolderRecord> folders, {
    required Object Function(String folderId) onCycle,
  }) {
    final byId = <String, _FolderRecord>{
      for (final folder in folders) folder.id: folder,
    };
    final result = <_FolderRecord>[];
    final state = <String, int>{}; // 1 = visiting, 2 = visited

    void visit(_FolderRecord folder) {
      final current = state[folder.id];
      if (current == 2) return;
      if (current == 1) {
        throw onCycle(folder.id);
      }
      state[folder.id] = 1;
      final parentId = folder.parentFolderId;
      if (parentId != null) {
        final parent = byId[parentId];
        if (parent != null) {
          visit(parent);
        }
      }
      state[folder.id] = 2;
      result.add(folder);
    }

    for (final folder in folders) {
      visit(folder);
    }
    return result;
  }

  Map<String, List<_PageRecord>> _groupAndSortPagesByNotebook(
    List<_PageRecord> pages,
  ) {
    final grouped = <String, List<_PageRecord>>{};
    for (final page in pages) {
      grouped.putIfAbsent(page.notebookId, () => <_PageRecord>[]).add(page);
    }
    for (final list in grouped.values) {
      list.sort((a, b) {
        final byOrder = a.sortOrder.compareTo(b.sortOrder);
        if (byOrder != 0) return byOrder;
        final byCreated = a.createdAt.compareTo(b.createdAt);
        if (byCreated != 0) return byCreated;
        return a.id.compareTo(b.id);
      });
    }
    return grouped;
  }

  PageContent _remapPageImageAssetIds(
    PageContent content,
    Map<String, String> imageAssetIdMap,
  ) {
    if (imageAssetIdMap.isEmpty || content.images.isEmpty) {
      return content;
    }
    var changed = false;
    final remappedImages = content.images.map((image) {
      final mapped = imageAssetIdMap[image.assetId];
      if (mapped == null || mapped == image.assetId) {
        return image;
      }
      changed = true;
      return ImageElement(
        id: image.id,
        assetId: mapped,
        x: image.x,
        y: image.y,
        widthPt: image.widthPt,
        heightPt: image.heightPt,
        rotationRad: image.rotationRad,
      );
    }).toList(growable: false);

    return changed ? content.copyWith(images: remappedImages) : content;
  }

  _FolderRecord _folderRowToRecord(db_schema.Folder row) => _FolderRecord(
        id: row.id,
        name: row.name,
        parentFolderId: row.parentFolderId,
        colorHex: row.colorHex,
        createdAt: row.createdAt,
        updatedAt: row.updatedAt,
        deletedAt: row.deletedAt,
        syncVersion: row.syncVersion,
      );

  _NotebookRecord _notebookRowToRecord(db_schema.Notebook row) =>
      _NotebookRecord(
        id: row.id,
        folderId: row.folderId,
        title: row.title,
        coverStyle: row.coverStyle,
        defaultPaperTemplate: row.defaultPaperTemplate,
        defaultPageWidthPt: row.defaultPageWidthPt,
        defaultPageHeightPt: row.defaultPageHeightPt,
        createdAt: row.createdAt,
        updatedAt: row.updatedAt,
        deletedAt: row.deletedAt,
        syncVersion: row.syncVersion,
      );

  _PageRecord _pageRowToRecord(db_schema.Page row) => _PageRecord(
        id: row.id,
        notebookId: row.notebookId,
        sortOrder: row.sortOrder,
        pageWidthPt: row.pageWidthPt,
        pageHeightPt: row.pageHeightPt,
        backgroundType: row.backgroundType,
        templateType: row.templateType,
        pdfAssetId: row.pdfAssetId,
        pdfPageIndex: row.pdfPageIndex,
        createdAt: row.createdAt,
        updatedAt: row.updatedAt,
        deletedAt: row.deletedAt,
        syncVersion: row.syncVersion,
      );

  bool _isSafeId(String id) {
    if (id.trim().isEmpty) return false;
    for (final codeUnit in id.codeUnits) {
      if (codeUnit < 0x20 || codeUnit == 0x7F) return false;
    }
    if (id == '.' ||
        id.contains('..') ||
        id.contains('/') ||
        id.contains(r'\') ||
        id.contains(':')) {
      return false;
    }
    return true;
  }

  bool _isValidAssetId(String assetId) =>
      _sha256Pattern.hasMatch(assetId) || _uuidPattern.hasMatch(assetId);

  void _validateAssetIdOrThrow(String assetId, String fieldName) {
    if (!_isValidAssetId(assetId)) {
      throw InvalidBackupArchiveException(
        'Invalid asset ID "$assetId" at $fieldName.',
      );
    }
  }

  Map<String, dynamic> _requireMap(Object? value, String fieldName) {
    if (value is! Map<String, dynamic>) {
      throw InvalidBackupArchiveException(
        'Expected JSON object at $fieldName.',
      );
    }
    return value;
  }

  String _requireSafeId(Object? value, String fieldName) {
    final str = _requireString(value, fieldName);
    if (!_isSafeId(str)) {
      throw InvalidBackupArchiveException('Invalid ID "$str" at $fieldName.');
    }
    return str;
  }

  String? _optionalSafeId(Object? value, String fieldName) {
    if (value == null) return null;
    return _requireSafeId(value, fieldName);
  }

  String _requireString(Object? value, String fieldName) {
    if (value is! String) {
      throw InvalidBackupArchiveException('Expected string at $fieldName.');
    }
    return value;
  }

  int _requireInt(Object? value, String fieldName) {
    if (value is! int) {
      throw InvalidBackupArchiveException('Expected integer at $fieldName.');
    }
    return value;
  }

  int? _optionalInt(Object? value, String fieldName) {
    if (value == null) return null;
    return _requireInt(value, fieldName);
  }

  int _optionalNonNegativeIntOrZero(Object? value, String fieldName) {
    if (value == null) return 0;
    final parsed = _requireInt(value, fieldName);
    if (parsed < 0) {
      throw InvalidBackupArchiveException(
        'Expected non-negative integer at $fieldName, got $parsed.',
      );
    }
    return parsed;
  }

  double _requirePositiveDouble(Object? value, String fieldName) {
    if (value is! num) {
      throw InvalidBackupArchiveException('Expected number at $fieldName.');
    }
    final result = value.toDouble();
    if (!result.isFinite || result <= 0) {
      throw InvalidBackupArchiveException(
        'Expected positive finite number at $fieldName, got $result.',
      );
    }
    return result;
  }

  Future<void> _safeDeleteNotebookDir(String notebookId) async {
    try {
      await _pageStore.deleteNotebookDir(notebookId);
    } catch (_) {
      // Preserve the original failure when cleaning up disk state.
    }
  }

  Future<void> _safeRestorePageFile(_PageFileSnapshot snapshot) async {
    try {
      if (!snapshot.hadExistingFile) {
        if (await snapshot.file.exists()) {
          await snapshot.file.delete();
        }
        return;
      }
      final previousBytes = snapshot.previousBytes;
      if (previousBytes == null) return;
      await snapshot.file.parent.create(recursive: true);
      final tmpFile = File(
        '${snapshot.file.path}.rollback-${_rollbackTempCounter++}.tmp',
      );
      try {
        await tmpFile.writeAsBytes(previousBytes, flush: true);
        await tmpFile.rename(snapshot.file.path);
      } finally {
        try {
          if (await tmpFile.exists()) {
            await tmpFile.delete();
          }
        } catch (_) {
          // Preserve the original failure when cleaning up rollback temp file.
        }
      }
    } catch (_) {
      // Preserve the original failure when restoring page file state.
    }
  }
}
