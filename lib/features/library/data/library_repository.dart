import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../../core/geometry/page_coordinate_transform.dart';
import '../../../core/models/page_elements.dart';
import '../../../core/storage/app_database.dart' as db_schema;
import '../../../core/storage/asset_store.dart';
import '../../../core/storage/page_content_store.dart';
import '../../editor/pdf/pdf_document_service.dart';
import '../models/library_models.dart';

/// Transactional repository coordinating SQLite metadata, atomic page JSON
/// files, and content-addressed asset garbage collection.
class LibraryRepository {
  LibraryRepository({
    required this._db,
    required this._pageStore,
    required this._assetStore,
    this._uuid = const Uuid(),
    int Function()? nowMs,
  }) : _nowMs = nowMs ?? (() => DateTime.now().toUtc().millisecondsSinceEpoch);

  final db_schema.AppDatabase _db;
  final PageContentStore _pageStore;
  final AssetStore _assetStore;
  final Uuid _uuid;
  final int Function() _nowMs;
  Future<void> _operationChain = Future<void>.value();
  int _rollbackTempCounter = 0;

  Future<T> _enqueue<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    final previous = _operationChain;
    _operationChain = () async {
      await previous;
      try {
        completer.complete(await action());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    }();
    return completer.future;
  }

  /// Lists all folders sorted stably by `name` ascending, then `createdAt` ascending.
  Future<List<FolderModel>> listFolders() => _enqueue(() async {
        final rows = await (_db.select(_db.folders)
              ..orderBy([
                (t) => OrderingTerm.asc(t.name),
                (t) => OrderingTerm.asc(t.createdAt),
                (t) => OrderingTerm.asc(t.id),
              ]))
            .get();
        return rows.map(_toFolderModel).toList(growable: false);
      });

  /// Creates and persists a new folder.
  Future<FolderModel> createFolder({
    required String name,
    String? parentFolderId,
    String colorHex = '#0D9488',
  }) =>
      _enqueue(() async {
        final id = _uuid.v4();
        final now = _nowMs();
        await _db.into(_db.folders).insert(
              db_schema.FoldersCompanion.insert(
                id: id,
                createdAt: now,
                updatedAt: now,
                name: name,
                parentFolderId: Value(parentFolderId),
                colorHex: colorHex,
              ),
            );
        return FolderModel(
          id: id,
          name: name,
          parentFolderId: parentFolderId,
          colorHex: colorHex,
          createdAt: now,
          updatedAt: now,
          syncVersion: 0,
        );
      });

  /// Renames an existing folder and bumps its `updatedAt` and `syncVersion`.
  Future<void> renameFolder(String folderId, String newName) =>
      _enqueue(() async {
        final now = _nowMs();
        await _db.transaction(() async {
          final existing = await _requireFolder(folderId);
          await (_db.update(_db.folders)..where((t) => t.id.equals(folderId)))
              .write(
            db_schema.FoldersCompanion(
              name: Value(newName),
              updatedAt: Value(now),
              syncVersion: Value(existing.syncVersion + 1),
            ),
          );
        });
      });

  /// Moves [folderId] under [newParentFolderId], rejecting self-moves and cycles.
  Future<void> moveFolder(String folderId, String? newParentFolderId) =>
      _enqueue(() async {
        final now = _nowMs();
        await _db.transaction(() async {
          final folder = await _requireFolder(folderId);

          if (newParentFolderId != null) {
            if (newParentFolderId == folderId) {
              throw FolderCycleException(
                'Cannot move folder "$folderId" into itself.',
              );
            }

            final visited = <String>{folderId};
            String? currentId = newParentFolderId;
            while (currentId != null) {
              if (!visited.add(currentId)) {
                if (currentId == folderId) {
                  throw FolderCycleException(
                    'Cannot move folder "$folderId" into its descendant "$newParentFolderId".',
                  );
                }
                throw FolderCycleException(
                  'Detected existing cycle in folder hierarchy at "$currentId".',
                );
              }

              final current = await (_db.select(_db.folders)
                    ..where((t) => t.id.equals(currentId!)))
                  .getSingleOrNull();
              if (current == null) {
                throw StateError('Target parent folder not found: $currentId');
              }
              currentId = current.parentFolderId;
            }
          }

          await (_db.update(_db.folders)..where((t) => t.id.equals(folderId)))
              .write(
            db_schema.FoldersCompanion(
              parentFolderId: Value(newParentFolderId),
              updatedAt: Value(now),
              syncVersion: Value(folder.syncVersion + 1),
            ),
          );
        });
      });

  /// Hard-deletes a folder, its descendant folders and notebooks, their page
  /// directories on disk, and unreferenced assets.
  Future<void> deleteFolder(String folderId) => _enqueue(() async {
        final affectedNotebookIds = await _db.transaction(() async {
          final root = await (_db.select(_db.folders)
                ..where((t) => t.id.equals(folderId)))
              .getSingleOrNull();
          if (root == null) {
            return const <String>[];
          }

          final folderIds = <String>{};
          final stack = <String>[folderId];
          while (stack.isNotEmpty) {
            final currentId = stack.removeLast();
            if (!folderIds.add(currentId)) continue;
            final children = await (_db.select(_db.folders)
                  ..where((t) => t.parentFolderId.equals(currentId)))
                .get();
            for (final child in children) {
              stack.add(child.id);
            }
          }

          final affectedNotebooks = await (_db.select(_db.notebooks)
                ..where((t) => t.folderId.isIn(folderIds)))
              .get();
          final notebookIds =
              affectedNotebooks.map((row) => row.id).toList(growable: false);

          await (_db.delete(_db.folders)..where((t) => t.id.equals(folderId)))
              .go();
          return notebookIds;
        });

        if (affectedNotebookIds.isEmpty) {
          return;
        }

        for (final notebookId in affectedNotebookIds) {
          await _pageStore.deleteNotebookDir(notebookId);
        }
        await _runAssetGarbageCollectionLocked();
      });

  /// Lists notebooks sorted by `updatedAt` descending, optionally filtered by [folderId].
  Future<List<NotebookSummary>> listNotebooks({String? folderId}) =>
      _enqueue(() async {
        final query = _db.select(_db.notebooks);
        if (folderId != null) {
          query.where((t) => t.folderId.equals(folderId));
        }
        query.orderBy([
          (t) => OrderingTerm.desc(t.updatedAt),
          (t) => OrderingTerm.desc(t.createdAt),
          (t) => OrderingTerm.asc(t.id),
        ]);

        final notebookRows = await query.get();
        if (notebookRows.isEmpty) {
          return const <NotebookSummary>[];
        }

        final notebookIds = notebookRows.map((row) => row.id).toSet();
        final pageRows = await (_db.select(_db.pages)
              ..where((t) => t.notebookId.isIn(notebookIds)))
            .get();

        final pageCounts = <String, int>{};
        final hasPdfByNotebook = <String, bool>{};
        for (final page in pageRows) {
          pageCounts[page.notebookId] = (pageCounts[page.notebookId] ?? 0) + 1;
          if (_isPdfPage(page)) {
            hasPdfByNotebook[page.notebookId] = true;
          }
        }

        return notebookRows
            .map(
              (row) => _toNotebookSummary(
                row,
                pageCount: pageCounts[row.id] ?? 0,
                hasPdfPages: hasPdfByNotebook[row.id] ?? false,
              ),
            )
            .toList(growable: false);
      });

  /// Creates a notebook with one initial template page at `sortOrder: 0` and
  /// writes its empty page JSON atomically before committing DB rows.
  Future<NotebookSummary> createNotebook({
    required String title,
    String? folderId,
    required String coverStyle,
    required PaperTemplate defaultTemplate,
    required PageSizePt defaultPageSize,
  }) =>
      _enqueue(() async {
        final notebookId = _uuid.v4();
        final pageId = _uuid.v4();
        final now = _nowMs();

        await _pageStore.writePageContent(
          notebookId,
          pageId,
          PageContent.empty(),
        );
        try {
          await _db.transaction(() async {
            await _db.into(_db.notebooks).insert(
                  db_schema.NotebooksCompanion.insert(
                    id: notebookId,
                    createdAt: now,
                    updatedAt: now,
                    folderId: Value(folderId),
                    title: title,
                    coverStyle: coverStyle,
                    defaultPaperTemplate: defaultTemplate.name,
                    defaultPageWidthPt: defaultPageSize.width,
                    defaultPageHeightPt: defaultPageSize.height,
                  ),
                );
            await _db.into(_db.pages).insert(
                  db_schema.PagesCompanion.insert(
                    id: pageId,
                    createdAt: now,
                    updatedAt: now,
                    notebookId: notebookId,
                    sortOrder: 0,
                    pageWidthPt: defaultPageSize.width,
                    pageHeightPt: defaultPageSize.height,
                    backgroundType: 'template',
                    templateType: Value(defaultTemplate.name),
                  ),
                );
          });
        } catch (_) {
          await _safeDeleteNotebookDir(notebookId);
          rethrow;
        }

        return NotebookSummary(
          id: notebookId,
          folderId: folderId,
          title: title,
          coverStyle: coverStyle,
          defaultPaperTemplate: defaultTemplate,
          defaultPageWidthPt: defaultPageSize.width,
          defaultPageHeightPt: defaultPageSize.height,
          pageCount: 1,
          hasPdfPages: false,
          createdAt: now,
          updatedAt: now,
          syncVersion: 0,
        );
      });

  /// Imports a PDF as a new notebook, preserving exact per-page dimensions
  /// and 1-based page indices with atomic rollback and asset GC on failure.
  Future<NotebookSummary> importPdfNotebook({
    required Uint8List pdfBytes,
    required String title,
    String? folderId,
    String coverStyle = '#475569',
    PaperTemplate defaultTemplate = PaperTemplate.ruled,
    required PdfDocumentService pdfService,
  }) =>
      _enqueue(() async {
        if (pdfBytes.isEmpty) {
          throw const InvalidPdfException('PDF file is empty.');
        }

        final List<PdfPageMetrics> pdfPages;
        final handle = await pdfService.openBytes(
          pdfBytes,
          sourceName: '$title.pdf',
        );
        try {
          pdfPages = List<PdfPageMetrics>.of(handle.pages);
        } finally {
          await handle.dispose();
        }
        if (pdfPages.isEmpty) {
          throw const InvalidPdfException('PDF file contains no pages.');
        }

        final pdfAssetId = await _assetStore.storePdfBytes(pdfBytes);
        final notebookId = _uuid.v4();
        final now = _nowMs();
        final pageIds = List<String>.generate(
          pdfPages.length,
          (_) => _uuid.v4(),
          growable: false,
        );

        try {
          for (final pageId in pageIds) {
            await _pageStore.writePageContent(
              notebookId,
              pageId,
              PageContent.empty(),
            );
          }

          await _db.transaction(() async {
            await _db.into(_db.notebooks).insert(
                  db_schema.NotebooksCompanion.insert(
                    id: notebookId,
                    createdAt: now,
                    updatedAt: now,
                    folderId: Value(folderId),
                    title: title,
                    coverStyle: coverStyle,
                    defaultPaperTemplate: defaultTemplate.name,
                    defaultPageWidthPt: pdfPages.first.widthPt,
                    defaultPageHeightPt: pdfPages.first.heightPt,
                  ),
                );
            for (var i = 0; i < pdfPages.length; i++) {
              final metrics = pdfPages[i];
              await _db.into(_db.pages).insert(
                    db_schema.PagesCompanion.insert(
                      id: pageIds[i],
                      createdAt: now,
                      updatedAt: now,
                      notebookId: notebookId,
                      sortOrder: i,
                      pageWidthPt: metrics.widthPt,
                      pageHeightPt: metrics.heightPt,
                      backgroundType: 'pdf',
                      templateType: const Value(null),
                      pdfAssetId: Value(pdfAssetId),
                      pdfPageIndex: Value(metrics.pageNumber),
                    ),
                  );
            }
          });
        } catch (_) {
          await _safeDeleteNotebookDir(notebookId);
          await _safeRunAssetGarbageCollectionLocked();
          rethrow;
        }

        return NotebookSummary(
          id: notebookId,
          folderId: folderId,
          title: title,
          coverStyle: coverStyle,
          defaultPaperTemplate: defaultTemplate,
          defaultPageWidthPt: pdfPages.first.widthPt,
          defaultPageHeightPt: pdfPages.first.heightPt,
          pageCount: pdfPages.length,
          hasPdfPages: true,
          createdAt: now,
          updatedAt: now,
          syncVersion: 0,
        );
      });

  /// Renames an existing notebook and bumps its `updatedAt` and `syncVersion`.
  Future<void> renameNotebook(String notebookId, String newTitle) =>
      _enqueue(() async {
        final now = _nowMs();
        await _db.transaction(() async {
          final existing = await _requireNotebook(notebookId);
          await (_db.update(_db.notebooks)
                ..where((t) => t.id.equals(notebookId)))
              .write(
            db_schema.NotebooksCompanion(
              title: Value(newTitle),
              updatedAt: Value(now),
              syncVersion: Value(existing.syncVersion + 1),
            ),
          );
        });
      });

  /// Moves a notebook into [folderId] (or root when `null`).
  Future<void> moveNotebook(String notebookId, String? folderId) =>
      _enqueue(() async {
        final now = _nowMs();
        await _db.transaction(() async {
          final existing = await _requireNotebook(notebookId);
          await (_db.update(_db.notebooks)
                ..where((t) => t.id.equals(notebookId)))
              .write(
            db_schema.NotebooksCompanion(
              folderId: Value(folderId),
              updatedAt: Value(now),
              syncVersion: Value(existing.syncVersion + 1),
            ),
          );
        });
      });

  /// Hard-deletes a notebook, its pages (via FK cascade), its directory on disk,
  /// and unreferenced assets.
  Future<void> deleteNotebook(String notebookId) => _enqueue(() async {
        await _db.transaction(() async {
          await (_db.delete(_db.notebooks)
                ..where((t) => t.id.equals(notebookId)))
              .go();
        });
        await _pageStore.deleteNotebookDir(notebookId);
        await _runAssetGarbageCollectionLocked();
      });

  /// Loads a notebook's summary, ordered metadata, and page JSON contents.
  ///
  /// Throws [StateError] if the notebook does not exist. Propagates
  /// [CorruptPageContentException] unchanged if any page file is corrupt.
  Future<NotebookDocument> loadNotebookDocument(String notebookId) =>
      _enqueue(() async {
        final notebookRow = await _requireNotebook(notebookId);
        final pageRows = await _orderedPages(notebookId);

        final pages = <EditorPageState>[];
        final metadata = <PageMetadata>[];
        var hasPdfPages = false;

        for (final row in pageRows) {
          final content = await _pageStore.readPageContent(notebookId, row.id);
          final meta = _toPageMetadata(row);
          if (_isPdfPage(row)) {
            hasPdfPages = true;
          }
          metadata.add(meta);
          pages.add(
            EditorPageState(
              pageId: row.id,
              sizePt: meta.sizePt,
              template: meta.templateType ?? PaperTemplate.blank,
              content: content,
              contentRevision: row.syncVersion,
              backgroundType: meta.backgroundType == 'pdf'
                  ? PageBackgroundType.pdf
                  : PageBackgroundType.template,
              pdfAssetId: meta.pdfAssetId,
              pdfPageIndex: meta.pdfPageIndex,
            ),
          );
        }

        return NotebookDocument(
          notebook: _toNotebookSummary(
            notebookRow,
            pageCount: pageRows.length,
            hasPdfPages: hasPdfPages,
          ),
          pages: pages,
          pageMetadata: metadata,
        );
      });

  /// Atomically writes [content] for [pageId] and updates timestamps and
  /// `syncVersion` on both the page and its owning notebook.
  Future<void> savePageContent(
    String notebookId,
    String pageId,
    PageContent content,
  ) =>
      _enqueue(() async {
        await _requirePage(notebookId, pageId);
        final targetFile = _pageStore.pageFile(notebookId, pageId);
        final hadExistingFile = await targetFile.exists();
        final previousBytes =
            hadExistingFile ? await targetFile.readAsBytes() : null;

        await _pageStore.writePageContent(notebookId, pageId, content);

        final now = _nowMs();
        try {
          await _db.transaction(() async {
            final page = await _requirePage(notebookId, pageId);
            final notebook = await _requireNotebook(notebookId);

            await (_db.update(_db.pages)..where((t) => t.id.equals(pageId)))
                .write(
              db_schema.PagesCompanion(
                updatedAt: Value(now),
                syncVersion: Value(page.syncVersion + 1),
              ),
            );
            await (_db.update(_db.notebooks)
                  ..where((t) => t.id.equals(notebookId)))
                .write(
              db_schema.NotebooksCompanion(
                updatedAt: Value(now),
                syncVersion: Value(notebook.syncVersion + 1),
              ),
            );
          });
        } catch (_) {
          await _safeRestorePageFile(
            targetFile,
            hadExistingFile: hadExistingFile,
            previousBytes: previousBytes,
          );
          rethrow;
        }
      });

  /// Inserts a new empty template page at [insertIndex] (clamped to `0..N`),
  /// normalizing `sortOrder` contiguously to `0..N-1`.
  Future<EditorPageState> insertPage({
    required String notebookId,
    required int insertIndex,
    required PaperTemplate template,
    PageSizePt? sizePt,
  }) =>
      _enqueue(() async {
        final initialNotebook = await _requireNotebook(notebookId);
        final resolvedSize = sizePt ??
            PageSizePt(
              initialNotebook.defaultPageWidthPt,
              initialNotebook.defaultPageHeightPt,
            );
        final pageId = _uuid.v4();
        final emptyContent = PageContent.empty();

        await _pageStore.writePageContent(notebookId, pageId, emptyContent);
        try {
          final now = _nowMs();
          await _db.transaction(() async {
            final notebook = await _requireNotebook(notebookId);
            final existingPages = await _orderedPages(notebookId);
            final clampedIndex = insertIndex.clamp(0, existingPages.length);

            await _db.into(_db.pages).insert(
                  db_schema.PagesCompanion.insert(
                    id: pageId,
                    createdAt: now,
                    updatedAt: now,
                    notebookId: notebookId,
                    sortOrder: clampedIndex,
                    pageWidthPt: resolvedSize.width,
                    pageHeightPt: resolvedSize.height,
                    backgroundType: 'template',
                    templateType: Value(template.name),
                  ),
                );

            for (var i = 0; i < existingPages.length; i++) {
              final targetOrder = i < clampedIndex ? i : i + 1;
              await _updateSortOrderIfChanged(existingPages[i], targetOrder, now);
            }

            await _bumpNotebookUpdated(notebook, now);
          });
        } catch (_) {
          await _safeDeletePageFile(notebookId, pageId);
          rethrow;
        }

        return EditorPageState(
          pageId: pageId,
          sizePt: resolvedSize,
          template: template,
          content: emptyContent,
          contentRevision: 0,
        );
      });

  /// Duplicates [sourcePageId] immediately after itself, preserving metadata
  /// and copying its JSON content into a distinct page file.
  Future<EditorPageState> duplicatePage({
    required String notebookId,
    required String sourcePageId,
  }) =>
      _enqueue(() async {
        await _requireNotebook(notebookId);
        final initialSource = await _requirePage(notebookId, sourcePageId);
        final sourceContent =
            await _pageStore.readPageContent(notebookId, sourcePageId);
        final newPageId = _uuid.v4();

        await _pageStore.writePageContent(notebookId, newPageId, sourceContent);
        try {
          final now = _nowMs();
          await _db.transaction(() async {
            final notebook = await _requireNotebook(notebookId);
            final existingPages = await _orderedPages(notebookId);
            final sourceIndex =
                existingPages.indexWhere((page) => page.id == sourcePageId);
            if (sourceIndex == -1) {
              throw StateError(
                'Page "$sourcePageId" not found in notebook "$notebookId".',
              );
            }

            final source = existingPages[sourceIndex];
            final insertAt = sourceIndex + 1;

            await _db.into(_db.pages).insert(
                  db_schema.PagesCompanion.insert(
                    id: newPageId,
                    createdAt: now,
                    updatedAt: now,
                    notebookId: notebookId,
                    sortOrder: insertAt,
                    pageWidthPt: source.pageWidthPt,
                    pageHeightPt: source.pageHeightPt,
                    backgroundType: source.backgroundType,
                    templateType: Value(source.templateType),
                    pdfAssetId: Value(source.pdfAssetId),
                    pdfPageIndex: Value(source.pdfPageIndex),
                  ),
                );

            for (var i = 0; i < existingPages.length; i++) {
              final targetOrder = i < insertAt ? i : i + 1;
              await _updateSortOrderIfChanged(existingPages[i], targetOrder, now);
            }

            await _bumpNotebookUpdated(notebook, now);
          });
        } catch (_) {
          await _safeDeletePageFile(notebookId, newPageId);
          rethrow;
        }

        final template = initialSource.templateType == null
            ? PaperTemplate.blank
            : PaperTemplate.values.byName(initialSource.templateType!);
        return EditorPageState(
          pageId: newPageId,
          sizePt: PageSizePt(
            initialSource.pageWidthPt,
            initialSource.pageHeightPt,
          ),
          template: template,
          content: sourceContent,
          contentRevision: 0,
          backgroundType: initialSource.backgroundType == 'pdf'
              ? PageBackgroundType.pdf
              : PageBackgroundType.template,
          pdfAssetId: initialSource.pdfAssetId,
          pdfPageIndex: initialSource.pdfPageIndex,
        );
      });

  /// Deletes [pageId] from [notebookId], guarding against deleting the last
  /// remaining page, reindexing `sortOrder` to `0..N-1`, deleting its JSON file,
  /// and running asset garbage collection.
  Future<void> deletePage({
    required String notebookId,
    required String pageId,
  }) =>
      _enqueue(() async {
        final now = _nowMs();
        await _db.transaction(() async {
          final notebook = await _requireNotebook(notebookId);
          final existingPages = await _orderedPages(notebookId);
          final targetIndex =
              existingPages.indexWhere((page) => page.id == pageId);
          if (targetIndex == -1) {
            throw StateError(
              'Page "$pageId" not found in notebook "$notebookId".',
            );
          }
          if (existingPages.length <= 1) {
            throw CannotDeleteLastPageException(
              'Cannot delete the last remaining page in notebook "$notebookId".',
            );
          }

          await (_db.delete(_db.pages)
                ..where(
                  (t) => t.id.equals(pageId) & t.notebookId.equals(notebookId),
                ))
              .go();

          var nextOrder = 0;
          for (final page in existingPages) {
            if (page.id == pageId) continue;
            await _updateSortOrderIfChanged(page, nextOrder++, now);
          }

          await _bumpNotebookUpdated(notebook, now);
        });

        await _pageStore.deletePageFile(notebookId, pageId);
        await _runAssetGarbageCollectionLocked();
      });

  /// Reorders notebook pages according to [orderedPageIds], requiring an exact
  /// permutation of the notebook's page IDs.
  Future<void> reorderPages({
    required String notebookId,
    required List<String> orderedPageIds,
  }) =>
      _enqueue(() async {
        final now = _nowMs();
        await _db.transaction(() async {
          final notebook = await _requireNotebook(notebookId);
          final existingPages = await _orderedPages(notebookId);
          final pagesById = <String, db_schema.Page>{
            for (final page in existingPages) page.id: page,
          };
          final requestedIds = orderedPageIds.toSet();
          if (orderedPageIds.length != existingPages.length ||
              requestedIds.length != orderedPageIds.length ||
              !requestedIds.containsAll(pagesById.keys)) {
            throw ArgumentError.value(
              orderedPageIds,
              'orderedPageIds',
              'Must be an exact permutation of the notebook page IDs.',
            );
          }

          for (var i = 0; i < orderedPageIds.length; i++) {
            await _updateSortOrderIfChanged(
              pagesById[orderedPageIds[i]]!,
              i,
              now,
            );
          }

          await _bumpNotebookUpdated(notebook, now);
        });
      });

  /// Scans all remaining pages' PDF references and JSON image references and
  /// deletes unreferenced asset binaries from [AssetStore].
  ///
  /// Propagates [CorruptPageContentException] unchanged.
  Future<int> runAssetGarbageCollection() =>
      _enqueue(_runAssetGarbageCollectionLocked);

  /// Runs [action] exclusively on the repository's operation queue so callers
  /// coordinating multi-step SQLite and filesystem mutations (such as backup
  /// restore) cannot interleave with concurrent deletes or asset GC.
  ///
  /// Invoke the provided [runAssetGarbageCollection] callback inside [action]
  /// instead of calling [LibraryRepository.runAssetGarbageCollection] directly
  /// to avoid deadlocking the operation queue.
  Future<T> runExclusive<T>(
    Future<T> Function(Future<int> Function() runAssetGarbageCollection)
        action,
  ) =>
      _enqueue(() => action(_runAssetGarbageCollectionLocked));

  Future<int> _runAssetGarbageCollectionLocked() async {
    final allPages = await _db.select(_db.pages).get();
    final referencedPdfIds = <String>{};
    final referencedImageIds = <String>{};

    for (final page in allPages) {
      final pdfAssetId = page.pdfAssetId;
      if (pdfAssetId != null) {
        referencedPdfIds.add(pdfAssetId);
      }

      final content = await _pageStore.readPageContent(page.notebookId, page.id);
      for (final image in content.images) {
        referencedImageIds.add(image.assetId);
      }
    }

    return _assetStore.collectGarbage(
      referencedPdfAssetIds: referencedPdfIds,
      referencedImageAssetIds: referencedImageIds,
    );
  }

  Future<db_schema.Folder> _requireFolder(String folderId) async {
    final row = await (_db.select(_db.folders)
          ..where((t) => t.id.equals(folderId)))
        .getSingleOrNull();
    if (row == null) {
      throw StateError('Folder not found: $folderId');
    }
    return row;
  }

  Future<db_schema.Notebook> _requireNotebook(String notebookId) async {
    final row = await (_db.select(_db.notebooks)
          ..where((t) => t.id.equals(notebookId)))
        .getSingleOrNull();
    if (row == null) {
      throw StateError('Notebook not found: $notebookId');
    }
    return row;
  }

  Future<db_schema.Page> _requirePage(String notebookId, String pageId) async {
    final row = await (_db.select(_db.pages)
          ..where((t) => t.id.equals(pageId) & t.notebookId.equals(notebookId)))
        .getSingleOrNull();
    if (row == null) {
      throw StateError('Page "$pageId" not found in notebook "$notebookId".');
    }
    return row;
  }

  Future<List<db_schema.Page>> _orderedPages(String notebookId) {
    return (_db.select(_db.pages)
          ..where((t) => t.notebookId.equals(notebookId))
          ..orderBy([
            (t) => OrderingTerm.asc(t.sortOrder),
            (t) => OrderingTerm.asc(t.createdAt),
            (t) => OrderingTerm.asc(t.id),
          ]))
        .get();
  }

  Future<void> _updateSortOrderIfChanged(
    db_schema.Page page,
    int targetSortOrder,
    int now,
  ) async {
    if (page.sortOrder == targetSortOrder) return;
    await (_db.update(_db.pages)..where((t) => t.id.equals(page.id))).write(
      db_schema.PagesCompanion(
        sortOrder: Value(targetSortOrder),
        updatedAt: Value(now),
        syncVersion: Value(page.syncVersion + 1),
      ),
    );
  }

  Future<void> _bumpNotebookUpdated(db_schema.Notebook notebook, int now) {
    return (_db.update(_db.notebooks)
          ..where((t) => t.id.equals(notebook.id)))
        .write(
      db_schema.NotebooksCompanion(
        updatedAt: Value(now),
        syncVersion: Value(notebook.syncVersion + 1),
      ),
    );
  }

  Future<void> _safeDeleteNotebookDir(String notebookId) async {
    try {
      await _pageStore.deleteNotebookDir(notebookId);
    } catch (_) {
      // Preserve the original failure when cleaning up disk state.
    }
  }

  Future<void> _safeRunAssetGarbageCollectionLocked() async {
    try {
      await _runAssetGarbageCollectionLocked();
    } catch (_) {
      // Preserve the original failure if unrelated page JSON is corrupt.
    }
  }

  Future<void> _safeDeletePageFile(String notebookId, String pageId) async {
    try {
      await _pageStore.deletePageFile(notebookId, pageId);
    } catch (_) {
      // Preserve the original failure when cleaning up disk state.
    }
  }

  Future<void> _safeRestorePageFile(
    File targetFile, {
    required bool hadExistingFile,
    required Uint8List? previousBytes,
  }) async {
    try {
      if (!hadExistingFile) {
        if (await targetFile.exists()) {
          await targetFile.delete();
        }
        return;
      }
      if (previousBytes == null) return;
      await targetFile.parent.create(recursive: true);
      final tmpFile =
          File('${targetFile.path}.rollback-${_rollbackTempCounter++}.tmp');
      try {
        await tmpFile.writeAsBytes(previousBytes, flush: true);
        await tmpFile.rename(targetFile.path);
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
      // Preserve the original DB failure when restoring page file state.
    }
  }

  bool _isPdfPage(db_schema.Page row) =>
      row.backgroundType == 'pdf' || row.pdfAssetId != null;

  FolderModel _toFolderModel(db_schema.Folder row) => FolderModel(
        id: row.id,
        name: row.name,
        parentFolderId: row.parentFolderId,
        colorHex: row.colorHex,
        createdAt: row.createdAt,
        updatedAt: row.updatedAt,
        syncVersion: row.syncVersion,
      );

  NotebookSummary _toNotebookSummary(
    db_schema.Notebook row, {
    required int pageCount,
    required bool hasPdfPages,
  }) =>
      NotebookSummary(
        id: row.id,
        folderId: row.folderId,
        title: row.title,
        coverStyle: row.coverStyle,
        defaultPaperTemplate:
            PaperTemplate.values.byName(row.defaultPaperTemplate),
        defaultPageWidthPt: row.defaultPageWidthPt,
        defaultPageHeightPt: row.defaultPageHeightPt,
        pageCount: pageCount,
        hasPdfPages: hasPdfPages,
        createdAt: row.createdAt,
        updatedAt: row.updatedAt,
        syncVersion: row.syncVersion,
      );

  PageMetadata _toPageMetadata(db_schema.Page row) => PageMetadata(
        id: row.id,
        notebookId: row.notebookId,
        sortOrder: row.sortOrder,
        sizePt: PageSizePt(row.pageWidthPt, row.pageHeightPt),
        backgroundType: row.backgroundType,
        templateType: row.templateType == null
            ? null
            : PaperTemplate.values.byName(row.templateType!),
        pdfAssetId: row.pdfAssetId,
        pdfPageIndex: row.pdfPageIndex,
        createdAt: row.createdAt,
        updatedAt: row.updatedAt,
        syncVersion: row.syncVersion,
      );
}
