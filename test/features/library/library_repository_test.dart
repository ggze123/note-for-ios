import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:noteeiei/core/geometry/page_coordinate_transform.dart';
import 'package:noteeiei/core/models/page_elements.dart';
import 'package:noteeiei/core/storage/app_database.dart' as db_schema;
import 'package:noteeiei/core/storage/asset_store.dart';
import 'package:noteeiei/core/storage/page_content_store.dart';
import 'package:noteeiei/features/library/data/library_repository.dart';
import 'package:noteeiei/features/library/models/library_models.dart';
import 'package:path/path.dart' as p;

Stroke _sampleStroke(String id, {double x = 10, double y = 20}) {
  return Stroke(
    id: id,
    toolType: ToolType.pen,
    penKind: PenKind.fountain,
    colorArgb: 0xFF1C2B29,
    baseWidthPt: 2.5,
    points: [
      StrokePoint(
        x: x,
        y: y,
        pressure: 0.6,
        tilt: 0.1,
        orientation: 0.2,
        timestampMs: 1000,
      ),
      StrokePoint(
        x: x + 25,
        y: y + 15,
        pressure: 0.8,
        tilt: 0.15,
        orientation: 0.25,
        timestampMs: 1016,
      ),
    ],
  );
}

ImageElement _sampleImage(String id, String assetId) {
  return ImageElement(
    id: id,
    assetId: assetId,
    x: 40,
    y: 60,
    widthPt: 120,
    heightPt: 90,
    rotationRad: 0,
  );
}

class _PausedPageContentStore extends PageContentStore {
  _PausedPageContentStore(super.rootDir);

  Completer<void>? onWriteEntered;
  Completer<void>? releaseWrite;

  @override
  Future<void> writePageContent(
    String notebookId,
    String pageId,
    PageContent content,
  ) async {
    final entered = onWriteEntered;
    final release = releaseWrite;
    if (entered != null && !entered.isCompleted) {
      entered.complete();
    }
    if (release != null) {
      await release.future;
    }
    await super.writePageContent(notebookId, pageId, content);
  }
}

void main() {
  late Directory tempDir;
  late db_schema.AppDatabase db;
  late PageContentStore pageStore;
  late AssetStore assetStore;
  late int clockMs;
  late LibraryRepository repo;

  int nextClockMs() => clockMs += 1000;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('noteeiei_lib_repo_test_');
    db = db_schema.AppDatabase.inMemory();
    pageStore = PageContentStore(tempDir);
    assetStore = AssetStore(tempDir);
    clockMs = 1700000000000;
    repo = LibraryRepository(
      db: db,
      pageStore: pageStore,
      assetStore: assetStore,
      nowMs: nextClockMs,
    );
  });

  tearDown(() async {
    await db.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('Folder hierarchy & cycle guard', () {
    test('creates, lists stably, renames, and moves folders validly', () async {
      final work = await repo.createFolder(name: 'Work');
      final alpha = await repo.createFolder(name: 'Alpha', colorHex: '#2563EB');
      final sub = await repo.createFolder(
        name: 'Projects',
        parentFolderId: work.id,
      );

      final initial = await repo.listFolders();
      expect(initial.map((f) => f.name), equals(['Alpha', 'Projects', 'Work']));
      expect(sub.parentFolderId, equals(work.id));
      expect(alpha.colorHex, equals('#2563EB'));
      expect(work.syncVersion, equals(0));

      await repo.renameFolder(sub.id, 'Active Projects');
      await repo.moveFolder(sub.id, alpha.id);

      final updated = await repo.listFolders();
      final movedSub = updated.singleWhere((f) => f.id == sub.id);
      expect(movedSub.name, equals('Active Projects'));
      expect(movedSub.parentFolderId, equals(alpha.id));
      expect(movedSub.updatedAt, greaterThan(sub.updatedAt));
      expect(movedSub.syncVersion, greaterThan(sub.syncVersion));

      // Moving back to root (null parent) is allowed.
      await repo.moveFolder(sub.id, null);
      final atRoot = (await repo.listFolders()).singleWhere((f) => f.id == sub.id);
      expect(atRoot.parentFolderId, isNull);
    });

    test('moving folder into itself, child, or grandchild throws FolderCycleException',
        () async {
      final root = await repo.createFolder(name: 'Root');
      final child = await repo.createFolder(
        name: 'Child',
        parentFolderId: root.id,
      );
      final grandchild = await repo.createFolder(
        name: 'Grandchild',
        parentFolderId: child.id,
      );

      await expectLater(
        repo.moveFolder(root.id, root.id),
        throwsA(isA<FolderCycleException>()),
      );
      await expectLater(
        repo.moveFolder(root.id, child.id),
        throwsA(isA<FolderCycleException>()),
      );
      await expectLater(
        repo.moveFolder(root.id, grandchild.id),
        throwsA(isA<FolderCycleException>()),
      );

      // Hierarchy remains intact after rejected moves.
      final folders = await repo.listFolders();
      expect(folders.singleWhere((f) => f.id == root.id).parentFolderId, isNull);
      expect(
        folders.singleWhere((f) => f.id == child.id).parentFolderId,
        equals(root.id),
      );
      expect(
        folders.singleWhere((f) => f.id == grandchild.id).parentFolderId,
        equals(child.id),
      );
    });

    test('moveFolder terminates and throws FolderCycleException on pre-existing cycle',
        () async {
      final a = await repo.createFolder(name: 'A');
      final b = await repo.createFolder(name: 'B', parentFolderId: a.id);
      final c = await repo.createFolder(name: 'C');

      // Corrupt the DB directly to introduce A -> B -> A.
      await (db.update(db.folders)..where((t) => t.id.equals(a.id))).write(
        db_schema.FoldersCompanion(parentFolderId: Value(b.id)),
      );

      await expectLater(
        repo.moveFolder(c.id, a.id),
        throwsA(isA<FolderCycleException>()),
      );
    });

    test(
        'deleteFolder recursively deletes child folders, notebooks, page dirs, and unreferenced assets',
        () async {
      final parent = await repo.createFolder(name: 'Parent');
      final child = await repo.createFolder(
        name: 'Child',
        parentFolderId: parent.id,
      );
      final outsideFolder = await repo.createFolder(name: 'Outside');

      final nbInParent = await repo.createNotebook(
        title: 'Parent NB',
        folderId: parent.id,
        coverStyle: '#0D9488',
        defaultTemplate: PaperTemplate.ruled,
        defaultPageSize: PageSizePt.a4Portrait,
      );
      final nbInChild = await repo.createNotebook(
        title: 'Child NB',
        folderId: child.id,
        coverStyle: '#2563EB',
        defaultTemplate: PaperTemplate.grid,
        defaultPageSize: PageSizePt.a5Portrait,
      );
      final nbOutside = await repo.createNotebook(
        title: 'Outside NB',
        folderId: outsideFolder.id,
        coverStyle: '#7C3AED',
        defaultTemplate: PaperTemplate.blank,
        defaultPageSize: PageSizePt.letterPortrait,
      );

      final sharedImgId = await assetStore.storeImageBytes(
        Uint8List.fromList([1, 2, 3, 4]),
        extension: 'png',
      );
      final uniqueImgId = await assetStore.storeImageBytes(
        Uint8List.fromList([5, 6, 7, 8]),
        extension: 'png',
      );

      final docChild = await repo.loadNotebookDocument(nbInChild.id);
      await repo.savePageContent(
        nbInChild.id,
        docChild.pages.first.pageId,
        PageContent(
          images: [
            _sampleImage('img-shared-1', sharedImgId),
            _sampleImage('img-unique', uniqueImgId),
          ],
        ),
      );

      final docOutside = await repo.loadNotebookDocument(nbOutside.id);
      await repo.savePageContent(
        nbOutside.id,
        docOutside.pages.first.pageId,
        PageContent(images: [_sampleImage('img-shared-2', sharedImgId)]),
      );

      await repo.deleteFolder(parent.id);

      final remainingFolders = await repo.listFolders();
      expect(remainingFolders.map((f) => f.id), equals([outsideFolder.id]));

      final remainingNotebooks = await repo.listNotebooks();
      expect(remainingNotebooks.map((n) => n.id), equals([nbOutside.id]));

      expect(
        await Directory(p.join(tempDir.path, 'notebooks', nbInParent.id))
            .exists(),
        isFalse,
      );
      expect(
        await Directory(p.join(tempDir.path, 'notebooks', nbInChild.id))
            .exists(),
        isFalse,
      );
      expect(
        await Directory(p.join(tempDir.path, 'notebooks', nbOutside.id))
            .exists(),
        isTrue,
      );
      expect(assetStore.resolveImageFile(uniqueImgId), isNull);
      expect(assetStore.resolveImageFile(sharedImgId), isNotNull);
    });
  });

  group('Notebook CRUD & persistence', () {
    test('creates notebooks with A4/A5/Letter sizes and initial page at sortOrder 0',
        () async {
      final a4 = await repo.createNotebook(
        title: 'A4 Notes',
        coverStyle: '#0D9488',
        defaultTemplate: PaperTemplate.ruled,
        defaultPageSize: PageSizePt.a4Portrait,
      );
      final a5 = await repo.createNotebook(
        title: 'A5 Pocket',
        coverStyle: '#2563EB',
        defaultTemplate: PaperTemplate.dotted,
        defaultPageSize: PageSizePt.a5Landscape,
      );
      final letter = await repo.createNotebook(
        title: 'Letter Draft',
        coverStyle: '#D97706',
        defaultTemplate: PaperTemplate.grid,
        defaultPageSize: PageSizePt.letterPortrait,
      );

      for (final item in [
        (a4, PageSizePt.a4Portrait, PaperTemplate.ruled),
        (a5, PageSizePt.a5Landscape, PaperTemplate.dotted),
        (letter, PageSizePt.letterPortrait, PaperTemplate.grid),
      ]) {
        final (summary, expectedSize, expectedTemplate) = item;
        expect(summary.pageCount, equals(1));
        expect(summary.hasPdfPages, isFalse);
        expect(summary.defaultPageWidthPt, equals(expectedSize.width));
        expect(summary.defaultPageHeightPt, equals(expectedSize.height));
        expect(summary.defaultPaperTemplate, equals(expectedTemplate));

        final doc = await repo.loadNotebookDocument(summary.id);
        expect(doc.notebook.pageCount, equals(1));
        expect(doc.pages, hasLength(1));
        expect(doc.pageMetadata, hasLength(1));
        expect(doc.pageMetadata.single.sortOrder, equals(0));
        expect(doc.pageMetadata.single.sizePt, equals(expectedSize));
        expect(doc.pageMetadata.single.backgroundType, equals('template'));
        expect(doc.pageMetadata.single.templateType, equals(expectedTemplate));
        expect(
          await pageStore.pageFile(summary.id, doc.pages.single.pageId).exists(),
          isTrue,
        );
      }

      // listNotebooks() returns all sorted by updatedAt desc.
      final listed = await repo.listNotebooks();
      expect(listed.map((n) => n.id), equals([letter.id, a5.id, a4.id]));
    });

    test('filters listNotebooks by folderId, renames, and moves notebooks',
        () async {
      final f1 = await repo.createFolder(name: 'Folder 1');
      final f2 = await repo.createFolder(name: 'Folder 2');

      final nb1 = await repo.createNotebook(
        title: 'NB 1',
        folderId: f1.id,
        coverStyle: '#0D9488',
        defaultTemplate: PaperTemplate.blank,
        defaultPageSize: PageSizePt.a4Portrait,
      );
      final nb2 = await repo.createNotebook(
        title: 'NB 2',
        folderId: f2.id,
        coverStyle: '#0D9488',
        defaultTemplate: PaperTemplate.blank,
        defaultPageSize: PageSizePt.a4Portrait,
      );

      expect(
        (await repo.listNotebooks(folderId: f1.id)).map((n) => n.id),
        equals([nb1.id]),
      );

      await repo.renameNotebook(nb1.id, 'Renamed NB 1');
      await repo.moveNotebook(nb1.id, f2.id);

      final inF1 = await repo.listNotebooks(folderId: f1.id);
      final inF2 = await repo.listNotebooks(folderId: f2.id);
      expect(inF1, isEmpty);
      expect(inF2.map((n) => n.id), equals([nb1.id, nb2.id]));
      expect(inF2.first.title, equals('Renamed NB 1'));
      expect(inF2.first.updatedAt, greaterThan(nb1.updatedAt));
    });

    test('savePageContent persists strokes and bumps updatedAt and syncVersion',
        () async {
      final nb = await repo.createNotebook(
        title: 'Ink Book',
        coverStyle: '#0D9488',
        defaultTemplate: PaperTemplate.ruled,
        defaultPageSize: PageSizePt.a4Portrait,
      );
      final before = await repo.loadNotebookDocument(nb.id);
      final pageMetaBefore = before.pageMetadata.single;
      final content = PageContent(strokes: [_sampleStroke('s-1')]);

      await repo.savePageContent(nb.id, pageMetaBefore.id, content);

      final after = await repo.loadNotebookDocument(nb.id);
      final pageMetaAfter = after.pageMetadata.single;
      expect(after.pages.single.content, equals(content));
      expect(pageMetaAfter.updatedAt, greaterThan(pageMetaBefore.updatedAt));
      expect(pageMetaAfter.syncVersion, equals(pageMetaBefore.syncVersion + 1));
      expect(after.notebook.updatedAt, greaterThan(before.notebook.updatedAt));
      expect(after.pages.single.contentRevision, equals(pageMetaAfter.syncVersion));
    });

    test('createNotebook cleans up written JSON when DB insert fails', () async {
      await expectLater(
        repo.createNotebook(
          title: 'Orphan',
          folderId: 'missing-folder-id',
          coverStyle: '#0D9488',
          defaultTemplate: PaperTemplate.blank,
          defaultPageSize: PageSizePt.a4Portrait,
        ),
        throwsA(anything),
      );

      final notebooksDir = Directory(p.join(tempDir.path, 'notebooks'));
      if (await notebooksDir.exists()) {
        expect(await notebooksDir.list().toList(), isEmpty);
      }
      expect(await repo.listNotebooks(), isEmpty);
    });

    test('loadNotebookDocument throws StateError for missing notebook', () async {
      await expectLater(
        repo.loadNotebookDocument('does-not-exist'),
        throwsStateError,
      );
    });

    test('listNotebooks reports hasPdfPages accurately', () async {
      final nb = await repo.createNotebook(
        title: 'PDF Mix',
        coverStyle: '#0D9488',
        defaultTemplate: PaperTemplate.blank,
        defaultPageSize: PageSizePt.a4Portrait,
      );
      final pdfId = await assetStore.storePdfBytes(
        Uint8List.fromList([0x25, 0x50, 0x44, 0x46, 1, 2]),
      );

      await db.into(db.pages).insert(
            db_schema.PagesCompanion.insert(
              id: 'pdf-page-1',
              createdAt: nextClockMs(),
              updatedAt: nextClockMs(),
              notebookId: nb.id,
              sortOrder: 1,
              pageWidthPt: PageSizePt.a4Portrait.width,
              pageHeightPt: PageSizePt.a4Portrait.height,
              backgroundType: 'pdf',
              pdfAssetId: Value(pdfId),
              pdfPageIndex: const Value(0),
            ),
          );

      final summary = (await repo.listNotebooks()).single;
      expect(summary.pageCount, equals(2));
      expect(summary.hasPdfPages, isTrue);
    });
  });

  group('Shared-asset garbage collection', () {
    test(
        'deleting notebook removes unique image and PDF assets while preserving shared image until last reference is deleted',
        () async {
      final nbA = await repo.createNotebook(
        title: 'Notebook A',
        coverStyle: '#0D9488',
        defaultTemplate: PaperTemplate.ruled,
        defaultPageSize: PageSizePt.a4Portrait,
      );
      final nbB = await repo.createNotebook(
        title: 'Notebook B',
        coverStyle: '#2563EB',
        defaultTemplate: PaperTemplate.ruled,
        defaultPageSize: PageSizePt.a4Portrait,
      );

      final sharedImgId = await assetStore.storeImageBytes(
        Uint8List.fromList([10, 20, 30, 40]),
        extension: 'png',
      );
      final uniqueImgId = await assetStore.storeImageBytes(
        Uint8List.fromList([50, 60, 70, 80]),
        extension: 'jpg',
      );
      final uniquePdfId = await assetStore.storePdfBytes(
        Uint8List.fromList([0x25, 0x50, 0x44, 0x46, 9, 9]),
      );

      final docA = await repo.loadNotebookDocument(nbA.id);
      final pageAId = docA.pages.single.pageId;
      await repo.savePageContent(
        nbA.id,
        pageAId,
        PageContent(
          images: [
            _sampleImage('a-shared', sharedImgId),
            _sampleImage('a-unique', uniqueImgId),
          ],
        ),
      );
      // Attach a unique PDF reference on notebook A's page.
      await (db.update(db.pages)..where((t) => t.id.equals(pageAId))).write(
        db_schema.PagesCompanion(
          backgroundType: const Value('pdf'),
          pdfAssetId: Value(uniquePdfId),
          pdfPageIndex: const Value(0),
        ),
      );

      final docB = await repo.loadNotebookDocument(nbB.id);
      await repo.savePageContent(
        nbB.id,
        docB.pages.single.pageId,
        PageContent(images: [_sampleImage('b-shared', sharedImgId)]),
      );

      await repo.deleteNotebook(nbA.id);

      expect(
        await Directory(p.join(tempDir.path, 'notebooks', nbA.id)).exists(),
        isFalse,
      );
      expect(assetStore.resolveImageFile(uniqueImgId), isNull);
      expect(await assetStore.resolvePdfFile(uniquePdfId).exists(), isFalse);
      expect(assetStore.resolveImageFile(sharedImgId), isNotNull);

      // Verify deleting notebook B also deletes the now-unreferenced shared image.
      await repo.deleteNotebook(nbB.id);
      expect(
        await Directory(p.join(tempDir.path, 'notebooks', nbB.id)).exists(),
        isFalse,
      );
      expect(assetStore.resolveImageFile(sharedImgId), isNull);

      // Verify direct runAssetGarbageCollection returns exact removed count (1).
      final orphanId = await assetStore.storeImageBytes(
        Uint8List.fromList([99, 100, 101]),
        extension: 'webp',
      );
      expect(await repo.runAssetGarbageCollection(), equals(1));
      expect(assetStore.resolveImageFile(orphanId), isNull);
    });
  });

  group('Page mutations, last-page guard & contiguous sortOrder', () {
    test('deletePage throws CannotDeleteLastPageException on a 1-page notebook',
        () async {
      final nb = await repo.createNotebook(
        title: 'Single Page',
        coverStyle: '#0D9488',
        defaultTemplate: PaperTemplate.blank,
        defaultPageSize: PageSizePt.a4Portrait,
      );
      final doc = await repo.loadNotebookDocument(nb.id);

      await expectLater(
        repo.deletePage(notebookId: nb.id, pageId: doc.pages.single.pageId),
        throwsA(isA<CannotDeleteLastPageException>()),
      );

      final after = await repo.loadNotebookDocument(nb.id);
      expect(after.pages, hasLength(1));
      expect(after.pageMetadata.single.sortOrder, equals(0));
    });

    test(
        'insertPage, duplicatePage, deletePage, and reorderPages keep sortOrder 0..N-1 contiguous',
        () async {
      final nb = await repo.createNotebook(
        title: 'Multi Page',
        coverStyle: '#0D9488',
        defaultTemplate: PaperTemplate.ruled,
        defaultPageSize: PageSizePt.a4Portrait,
      );
      final p0 = (await repo.loadNotebookDocument(nb.id)).pages.single;
      final stroke = _sampleStroke('stroke-orig');
      await repo.savePageContent(
        nb.id,
        p0.pageId,
        PageContent(strokes: [stroke]),
      );

      // Insert at index 0 -> [front, p0]
      final front = await repo.insertPage(
        notebookId: nb.id,
        insertIndex: 0,
        template: PaperTemplate.blank,
        sizePt: PageSizePt.letterPortrait,
      );
      var doc = await repo.loadNotebookDocument(nb.id);
      expect(doc.pages.map((p) => p.pageId), equals([front.pageId, p0.pageId]));
      expect(doc.pageMetadata.map((m) => m.sortOrder), equals([0, 1]));
      expect(doc.pageMetadata.first.sizePt, equals(PageSizePt.letterPortrait));

      // Insert in middle (index 1) -> [front, middle, p0]
      final middle = await repo.insertPage(
        notebookId: nb.id,
        insertIndex: 1,
        template: PaperTemplate.grid,
      );
      doc = await repo.loadNotebookDocument(nb.id);
      expect(
        doc.pages.map((p) => p.pageId),
        equals([front.pageId, middle.pageId, p0.pageId]),
      );
      expect(doc.pageMetadata.map((m) => m.sortOrder), equals([0, 1, 2]));
      expect(doc.pageMetadata[1].sizePt, equals(PageSizePt.a4Portrait));

      // Duplicate p0 -> [front, middle, p0, dup]
      final dup = await repo.duplicatePage(
        notebookId: nb.id,
        sourcePageId: p0.pageId,
      );
      expect(dup.pageId, isNot(equals(p0.pageId)));
      expect(dup.content.strokes, equals([stroke]));

      doc = await repo.loadNotebookDocument(nb.id);
      expect(
        doc.pages.map((p) => p.pageId),
        equals([front.pageId, middle.pageId, p0.pageId, dup.pageId]),
      );
      expect(doc.pageMetadata.map((m) => m.sortOrder), equals([0, 1, 2, 3]));
      expect(doc.pages.last.content.strokes, equals([stroke]));

      // Reorder -> [dup, front, p0, middle]
      final beforeReorderAt = doc.notebook.updatedAt;
      final newOrder = [dup.pageId, front.pageId, p0.pageId, middle.pageId];
      await repo.reorderPages(notebookId: nb.id, orderedPageIds: newOrder);
      doc = await repo.loadNotebookDocument(nb.id);
      expect(doc.pages.map((p) => p.pageId), equals(newOrder));
      expect(doc.pageMetadata.map((m) => m.sortOrder), equals([0, 1, 2, 3]));
      expect(doc.notebook.updatedAt, greaterThan(beforeReorderAt));

      // Attach unique image to middle and delete middle -> GC removes image.
      final middleImgId = await assetStore.storeImageBytes(
        Uint8List.fromList([7, 7, 7, 7]),
        extension: 'png',
      );
      await repo.savePageContent(
        nb.id,
        middle.pageId,
        PageContent(images: [_sampleImage('mid-img', middleImgId)]),
      );

      final beforeDeleteAt = (await repo.loadNotebookDocument(nb.id)).notebook.updatedAt;
      await repo.deletePage(notebookId: nb.id, pageId: middle.pageId);
      doc = await repo.loadNotebookDocument(nb.id);
      expect(
        doc.pages.map((p) => p.pageId),
        equals([dup.pageId, front.pageId, p0.pageId]),
      );
      expect(doc.pageMetadata.map((m) => m.sortOrder), equals([0, 1, 2]));
      expect(doc.notebook.updatedAt, greaterThan(beforeDeleteAt));
      expect(await pageStore.pageFile(nb.id, middle.pageId).exists(), isFalse);
      expect(assetStore.resolveImageFile(middleImgId), isNull);
    });

    test('duplicatePage preserves PDF metadata fields', () async {
      final nb = await repo.createNotebook(
        title: 'PDF Dup',
        coverStyle: '#0D9488',
        defaultTemplate: PaperTemplate.blank,
        defaultPageSize: PageSizePt.a4Portrait,
      );
      final pdfId = await assetStore.storePdfBytes(
        Uint8List.fromList([0x25, 0x50, 0x44, 0x46, 3, 4]),
      );
      final sourceId = (await repo.loadNotebookDocument(nb.id)).pages.single.pageId;
      await (db.update(db.pages)..where((t) => t.id.equals(sourceId))).write(
        db_schema.PagesCompanion(
          backgroundType: const Value('pdf'),
          templateType: const Value(null),
          pdfAssetId: Value(pdfId),
          pdfPageIndex: const Value(2),
          pageWidthPt: const Value(792.0),
          pageHeightPt: const Value(612.0),
        ),
      );

      final dup = await repo.duplicatePage(
        notebookId: nb.id,
        sourcePageId: sourceId,
      );
      final doc = await repo.loadNotebookDocument(nb.id);
      final dupMeta = doc.pageMetadata.singleWhere((m) => m.id == dup.pageId);
      expect(dupMeta.sortOrder, equals(1));
      expect(dupMeta.backgroundType, equals('pdf'));
      expect(dupMeta.templateType, isNull);
      expect(dupMeta.pdfAssetId, equals(pdfId));
      expect(dupMeta.pdfPageIndex, equals(2));
      expect(dupMeta.sizePt, equals(PageSizePt.letterLandscape));
    });

    test('reorderPages rejects invalid permutations with ArgumentError',
        () async {
      final nb = await repo.createNotebook(
        title: 'Reorder Guard',
        coverStyle: '#0D9488',
        defaultTemplate: PaperTemplate.blank,
        defaultPageSize: PageSizePt.a4Portrait,
      );
      final p0 = (await repo.loadNotebookDocument(nb.id)).pages.single.pageId;
      final p1 = (await repo.insertPage(
        notebookId: nb.id,
        insertIndex: 1,
        template: PaperTemplate.ruled,
      ))
          .pageId;

      // Wrong length
      await expectLater(
        repo.reorderPages(notebookId: nb.id, orderedPageIds: [p0]),
        throwsArgumentError,
      );
      // Duplicate ID
      await expectLater(
        repo.reorderPages(notebookId: nb.id, orderedPageIds: [p0, p0]),
        throwsArgumentError,
      );
      // Unknown ID
      await expectLater(
        repo.reorderPages(notebookId: nb.id, orderedPageIds: [p0, 'unknown']),
        throwsArgumentError,
      );

      // Existing order remains unchanged.
      final doc = await repo.loadNotebookDocument(nb.id);
      expect(doc.pages.map((p) => p.pageId), equals([p0, p1]));
      expect(doc.pageMetadata.map((m) => m.sortOrder), equals([0, 1]));
    });
  });

  group('Concurrency serialization & save rollback', () {
    test(
        'concurrent savePageContent and deleteNotebook never leave recreated dir or page JSON',
        () async {
      final pausedStore = _PausedPageContentStore(tempDir);
      final pausedRepo = LibraryRepository(
        db: db,
        pageStore: pausedStore,
        assetStore: assetStore,
        nowMs: nextClockMs,
      );
      final nb = await pausedRepo.createNotebook(
        title: 'Race NB',
        coverStyle: '#0D9488',
        defaultTemplate: PaperTemplate.ruled,
        defaultPageSize: PageSizePt.a4Portrait,
      );
      final pageId =
          (await pausedRepo.loadNotebookDocument(nb.id)).pages.single.pageId;
      final nbDir = Directory(p.join(tempDir.path, 'notebooks', nb.id));
      final pageFile = pausedStore.pageFile(nb.id, pageId);

      pausedStore.onWriteEntered = Completer<void>();
      pausedStore.releaseWrite = Completer<void>();

      final saveFuture = pausedRepo.savePageContent(
        nb.id,
        pageId,
        PageContent(strokes: [_sampleStroke('race-nb-stroke')]),
      );
      await pausedStore.onWriteEntered!.future;

      final deleteFuture = pausedRepo.deleteNotebook(nb.id);
      await Future<void>.delayed(Duration.zero);
      pausedStore.releaseWrite!.complete();

      Object? saveError;
      try {
        await saveFuture;
      } catch (e) {
        saveError = e;
      }
      await deleteFuture;

      expect(saveError, isNull);
      expect(await nbDir.exists(), isFalse);
      expect(await pageFile.exists(), isFalse);
      expect(await pausedRepo.listNotebooks(), isEmpty);
    });

    test(
        'concurrent savePageContent and deletePage never leave orphaned page JSON',
        () async {
      final pausedStore = _PausedPageContentStore(tempDir);
      final pausedRepo = LibraryRepository(
        db: db,
        pageStore: pausedStore,
        assetStore: assetStore,
        nowMs: nextClockMs,
      );
      final nb = await pausedRepo.createNotebook(
        title: 'Race Page NB',
        coverStyle: '#0D9488',
        defaultTemplate: PaperTemplate.ruled,
        defaultPageSize: PageSizePt.a4Portrait,
      );
      final p0 =
          (await pausedRepo.loadNotebookDocument(nb.id)).pages.single.pageId;
      final p1 = (await pausedRepo.insertPage(
        notebookId: nb.id,
        insertIndex: 1,
        template: PaperTemplate.blank,
      ))
          .pageId;
      final p1File = pausedStore.pageFile(nb.id, p1);

      pausedStore.onWriteEntered = Completer<void>();
      pausedStore.releaseWrite = Completer<void>();

      final saveFuture = pausedRepo.savePageContent(
        nb.id,
        p1,
        PageContent(strokes: [_sampleStroke('race-page-stroke')]),
      );
      await pausedStore.onWriteEntered!.future;

      final deleteFuture = pausedRepo.deletePage(notebookId: nb.id, pageId: p1);
      await Future<void>.delayed(Duration.zero);
      pausedStore.releaseWrite!.complete();

      Object? saveError;
      try {
        await saveFuture;
      } catch (e) {
        saveError = e;
      }
      await deleteFuture;

      expect(saveError, isNull);
      expect(await p1File.exists(), isFalse);
      final doc = await pausedRepo.loadNotebookDocument(nb.id);
      expect(doc.pages.map((p) => p.pageId), equals([p0]));
      expect(doc.pageMetadata.map((m) => m.sortOrder), equals([0]));
    });

    test(
        'savePageContent restores previous page JSON when DB transaction fails after write',
        () async {
      final nb = await repo.createNotebook(
        title: 'Rollback NB',
        coverStyle: '#0D9488',
        defaultTemplate: PaperTemplate.ruled,
        defaultPageSize: PageSizePt.a4Portrait,
      );
      final before = await repo.loadNotebookDocument(nb.id);
      final pageId = before.pages.single.pageId;
      final originalContent = PageContent(strokes: [_sampleStroke('orig')]);
      await repo.savePageContent(nb.id, pageId, originalContent);
      final savedBefore = await repo.loadNotebookDocument(nb.id);

      await db.customStatement('''
        CREATE TRIGGER fail_page_update
        BEFORE UPDATE ON pages
        BEGIN
          SELECT RAISE(ABORT, 'injected update failure');
        END;
      ''');

      await expectLater(
        repo.savePageContent(
          nb.id,
          pageId,
          PageContent(strokes: [_sampleStroke('new-stroke')]),
        ),
        throwsA(anything),
      );

      expect(
        await pageStore.readPageContent(nb.id, pageId),
        equals(originalContent),
      );
      final after = await repo.loadNotebookDocument(nb.id);
      expect(
        after.pageMetadata.single.syncVersion,
        equals(savedBefore.pageMetadata.single.syncVersion),
      );
      expect(
        after.pageMetadata.single.updatedAt,
        equals(savedBefore.pageMetadata.single.updatedAt),
      );
    });

    test(
        'savePageContent deletes newly created file when DB transaction fails and no file existed before',
        () async {
      final nb = await repo.createNotebook(
        title: 'Rollback Missing File NB',
        coverStyle: '#0D9488',
        defaultTemplate: PaperTemplate.ruled,
        defaultPageSize: PageSizePt.a4Portrait,
      );
      final pageId = (await repo.loadNotebookDocument(nb.id)).pages.single.pageId;
      final file = pageStore.pageFile(nb.id, pageId);
      await file.delete();
      expect(await file.exists(), isFalse);

      await db.customStatement('''
        CREATE TRIGGER fail_page_update_missing
        BEFORE UPDATE ON pages
        BEGIN
          SELECT RAISE(ABORT, 'injected update failure');
        END;
      ''');

      await expectLater(
        repo.savePageContent(
          nb.id,
          pageId,
          PageContent(strokes: [_sampleStroke('should-rollback')]),
        ),
        throwsA(anything),
      );

      expect(await file.exists(), isFalse);
    });
  });

  group('Corrupt content propagation & models', () {
    test(
        'loadNotebookDocument and runAssetGarbageCollection propagate CorruptPageContentException',
        () async {
      final nb = await repo.createNotebook(
        title: 'Corrupt NB',
        coverStyle: '#0D9488',
        defaultTemplate: PaperTemplate.blank,
        defaultPageSize: PageSizePt.a4Portrait,
      );
      final pageId = (await repo.loadNotebookDocument(nb.id)).pages.single.pageId;
      final file = pageStore.pageFile(nb.id, pageId);
      await file.writeAsString('{not valid json');

      await expectLater(
        repo.loadNotebookDocument(nb.id),
        throwsA(isA<CorruptPageContentException>()),
      );
      await expectLater(
        repo.runAssetGarbageCollection(),
        throwsA(isA<CorruptPageContentException>()),
      );
    });

    test('exceptions implement readable toString()', () {
      expect(
        const FolderCycleException('cycle').toString(),
        contains('FolderCycleException'),
      );
      expect(
        const FolderCycleException('cycle').toString(),
        contains('cycle'),
      );
      expect(
        const CannotDeleteLastPageException('last').toString(),
        contains('CannotDeleteLastPageException'),
      );
      expect(
        const CannotDeleteLastPageException('last').toString(),
        contains('last'),
      );
    });
  });
}
