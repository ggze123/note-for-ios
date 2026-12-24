import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:noteeiei/core/geometry/page_coordinate_transform.dart';
import 'package:noteeiei/core/models/page_elements.dart';
import 'package:noteeiei/core/storage/app_database.dart';
import 'package:noteeiei/core/storage/asset_store.dart';
import 'package:noteeiei/core/storage/backup_archive_service.dart';
import 'package:noteeiei/core/storage/page_content_store.dart';
import 'package:noteeiei/features/editor/pdf/pdf_document_service.dart';
import 'package:noteeiei/features/library/data/library_repository.dart';

class _StubPdfHandle implements PdfDocumentHandle {
  _StubPdfHandle(this.pages);

  @override
  final List<PdfPageMetrics> pages;

  int disposeCalls = 0;

  @override
  int get pageCount => pages.length;

  @override
  Future<ui.Image?> renderPageImage({
    required int pageNumber,
    required int widthPx,
    required int heightPx,
    bool lowPriority = false,
  }) async =>
      null;

  @override
  Future<PdfRenderedBitmap?> renderPageBitmap({
    required int pageNumber,
    required int widthPx,
    required int heightPx,
    bool lowPriority = false,
  }) async =>
      null;

  @override
  Future<void> dispose() async {
    disposeCalls++;
  }
}

class _StubPdfService implements PdfDocumentService {
  _StubPdfService({
    this.pages = const <PdfPageMetrics>[
      PdfPageMetrics(pageNumber: 1, widthPt: 595.28, heightPt: 841.89),
      PdfPageMetrics(pageNumber: 2, widthPt: 841.89, heightPt: 595.28),
      PdfPageMetrics(pageNumber: 3, widthPt: 500.0, heightPt: 700.0),
    ],
    this.errorToThrow,
  });

  final List<PdfPageMetrics> pages;
  final Object? errorToThrow;
  final List<_StubPdfHandle> opened = <_StubPdfHandle>[];

  @override
  Future<PdfDocumentHandle> openBytes(
    Uint8List bytes, {
    required String sourceName,
  }) async {
    if (errorToThrow != null) throw errorToThrow!;
    final handle = _StubPdfHandle(pages);
    opened.add(handle);
    return handle;
  }

  @override
  Future<PdfDocumentHandle> openFile(File file) async {
    if (errorToThrow != null) throw errorToThrow!;
    final handle = _StubPdfHandle(pages);
    opened.add(handle);
    return handle;
  }
}

Stroke _sampleStroke(String id) => Stroke(
      id: id,
      toolType: ToolType.pen,
      penKind: PenKind.ballpoint,
      colorArgb: 0xFF1C2B29,
      baseWidthPt: 2.0,
      points: const <StrokePoint>[
        StrokePoint(
          x: 10,
          y: 20,
          pressure: 0.5,
          tilt: 0,
          orientation: 0,
          timestampMs: 1,
        ),
        StrokePoint(
          x: 60,
          y: 80,
          pressure: 0.6,
          tilt: 0,
          orientation: 0,
          timestampMs: 20,
        ),
      ],
    );

void main() {
  late Directory tempDir;
  late AppDatabase db;
  late PageContentStore pageStore;
  late AssetStore assetStore;
  late LibraryRepository repo;
  late BackupArchiveService backupService;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('noteeiei_pdf_import_test_');
    db = AppDatabase.inMemory();
    pageStore = PageContentStore(tempDir);
    assetStore = AssetStore(tempDir);
    repo = LibraryRepository(db: db, pageStore: pageStore, assetStore: assetStore);
    backupService = BackupArchiveService(
      db: db,
      pageStore: pageStore,
      assetStore: assetStore,
      repository: repo,
    );
  });

  tearDown(() async {
    await db.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  final sampleBytes = Uint8List.fromList(<int>[0x25, 0x50, 0x44, 0x46, 0x2D, 0x31]);

  test('imports 3-page mixed-size PDF preserving exact dimensions and 1-based pdfPageIndex', () async {
    final pdfService = _StubPdfService();
    final summary = await repo.importPdfNotebook(
      pdfBytes: sampleBytes,
      title: 'Lecture Slides',
      pdfService: pdfService,
    );

    expect(summary.pageCount, 3);
    expect(summary.hasPdfPages, isTrue);
    expect(pdfService.opened.single.disposeCalls, 1);

    final doc = await repo.loadNotebookDocument(summary.id);
    expect(doc.notebook.hasPdfPages, isTrue);
    expect(doc.pages.length, 3);

    expect(doc.pages[0].isPdfPage, isTrue);
    expect(doc.pages[0].sizePt, PageSizePt.a4Portrait);
    expect(doc.pages[0].pdfPageIndex, 1);
    expect(doc.pages[1].sizePt, PageSizePt.a4Landscape);
    expect(doc.pages[1].pdfPageIndex, 2);
    expect(doc.pages[2].sizePt, const PageSizePt(500.0, 700.0));
    expect(doc.pages[2].pdfPageIndex, 3);

    final assetId = doc.pages[0].pdfAssetId!;
    expect(doc.pages[1].pdfAssetId, assetId);
    expect(doc.pages[2].pdfAssetId, assetId);
    expect(await assetStore.resolvePdfFile(assetId).exists(), isTrue);
  });

  test('rejects password-protected, corrupt, empty, and 0-page PDFs with zero DB/asset residue', () async {
    await expectLater(
      () => repo.importPdfNotebook(
        pdfBytes: Uint8List(0),
        title: 'Empty',
        pdfService: _StubPdfService(),
      ),
      throwsA(isA<InvalidPdfException>()),
    );
    await expectLater(
      () => repo.importPdfNotebook(
        pdfBytes: sampleBytes,
        title: 'Locked',
        pdfService: _StubPdfService(
          errorToThrow: const PasswordProtectedPdfException('locked'),
        ),
      ),
      throwsA(isA<PasswordProtectedPdfException>()),
    );
    await expectLater(
      () => repo.importPdfNotebook(
        pdfBytes: sampleBytes,
        title: 'Corrupt',
        pdfService: _StubPdfService(
          errorToThrow: const InvalidPdfException('bad pdf'),
        ),
      ),
      throwsA(isA<InvalidPdfException>()),
    );
    await expectLater(
      () => repo.importPdfNotebook(
        pdfBytes: sampleBytes,
        title: 'ZeroPages',
        pdfService: _StubPdfService(pages: const <PdfPageMetrics>[]),
      ),
      throwsA(isA<InvalidPdfException>()),
    );

    expect(await repo.listNotebooks(), isEmpty);
    final pdfsDir = Directory('${tempDir.path}/assets/pdfs');
    expect(await pdfsDir.exists(), isFalse);
  });

  test('deduplicates identical PDF bytes and keeps asset alive until all referencing notebooks are deleted', () async {
    final pdfService = _StubPdfService();
    final nb1 = await repo.importPdfNotebook(
      pdfBytes: sampleBytes,
      title: 'Copy 1',
      pdfService: pdfService,
    );
    final nb2 = await repo.importPdfNotebook(
      pdfBytes: sampleBytes,
      title: 'Copy 2',
      pdfService: pdfService,
    );

    final doc1 = await repo.loadNotebookDocument(nb1.id);
    final doc2 = await repo.loadNotebookDocument(nb2.id);
    final assetId = doc1.pages.first.pdfAssetId!;
    expect(doc2.pages.first.pdfAssetId, assetId);

    final pdfFile = assetStore.resolvePdfFile(assetId);
    expect(await pdfFile.exists(), isTrue);

    await repo.deleteNotebook(nb1.id);
    expect(await pdfFile.exists(), isTrue);

    await repo.deleteNotebook(nb2.id);
    expect(await pdfFile.exists(), isFalse);
  });

  test('supports inserting note page between PDF pages, duplicating PDF page, and GC when all PDF pages are deleted', () async {
    final summary = await repo.importPdfNotebook(
      pdfBytes: sampleBytes,
      title: 'Mixed Notes',
      pdfService: _StubPdfService(
        pages: const <PdfPageMetrics>[
          PdfPageMetrics(pageNumber: 1, widthPt: 595.28, heightPt: 841.89),
          PdfPageMetrics(pageNumber: 2, widthPt: 841.89, heightPt: 595.28),
        ],
      ),
    );
    final initialDoc = await repo.loadNotebookDocument(summary.id);
    final pdfAssetId = initialDoc.pages.first.pdfAssetId!;

    // Insert a ruled note page between PDF page 1 and PDF page 2.
    final notePage = await repo.insertPage(
      notebookId: summary.id,
      insertIndex: 1,
      template: PaperTemplate.ruled,
    );
    expect(notePage.isPdfPage, isFalse);
    expect(notePage.sizePt, PageSizePt.a4Portrait);

    final afterInsert = await repo.loadNotebookDocument(summary.id);
    expect(afterInsert.pages.length, 3);
    expect(afterInsert.pages[0].isPdfPage, isTrue);
    expect(afterInsert.pages[0].pdfPageIndex, 1);
    expect(afterInsert.pages[1].isPdfPage, isFalse);
    expect(afterInsert.pages[1].template, PaperTemplate.ruled);
    expect(afterInsert.pages[2].isPdfPage, isTrue);
    expect(afterInsert.pages[2].pdfPageIndex, 2);
    expect(afterInsert.pageMetadata.map((m) => m.sortOrder), equals(<int>[0, 1, 2]));

    // Annotate PDF page 1 and duplicate it.
    final annotated = PageContent(strokes: <Stroke>[_sampleStroke('s1')]);
    await repo.savePageContent(summary.id, afterInsert.pages[0].pageId, annotated);
    final duplicated = await repo.duplicatePage(
      notebookId: summary.id,
      sourcePageId: afterInsert.pages[0].pageId,
    );
    expect(duplicated.isPdfPage, isTrue);
    expect(duplicated.pdfAssetId, pdfAssetId);
    expect(duplicated.pdfPageIndex, 1);
    expect(duplicated.content.strokes.single.id, 's1');

    // Delete all PDF pages leaving only the ruled note page.
    final pdfIdsToDelete = <String>[
      afterInsert.pages[0].pageId,
      duplicated.pageId,
      afterInsert.pages[2].pageId,
    ];
    for (final pageId in pdfIdsToDelete) {
      await repo.deletePage(notebookId: summary.id, pageId: pageId);
    }

    final remaining = await repo.loadNotebookDocument(summary.id);
    expect(remaining.pages.length, 1);
    expect(remaining.pages.single.isPdfPage, isFalse);
    expect(remaining.notebook.hasPdfPages, isFalse);
    expect(await assetStore.resolvePdfFile(pdfAssetId).exists(), isFalse);
  });

  test('.noteeiei.zip export and clone restore preserves mixed PDF+Note pages and strokes', () async {
    final summary = await repo.importPdfNotebook(
      pdfBytes: sampleBytes,
      title: 'Archive Test',
      pdfService: _StubPdfService(
        pages: const <PdfPageMetrics>[
          PdfPageMetrics(pageNumber: 1, widthPt: 595.28, heightPt: 841.89),
        ],
      ),
    );
    await repo.insertPage(
      notebookId: summary.id,
      insertIndex: 1,
      template: PaperTemplate.dotted,
    );
    final doc = await repo.loadNotebookDocument(summary.id);
    await repo.savePageContent(
      summary.id,
      doc.pages[0].pageId,
      PageContent(strokes: <Stroke>[_sampleStroke('st-backup')]),
    );

    final zipBytes = await backupService.exportNotebook(summary.id);
    final result = await backupService.restoreArchive(
      zipBytes,
      conflictStrategy: BackupConflictStrategy.cloneWithNewIds,
    );
    expect(result.notebooksRestored, 1);
    final clonedId = result.restoredNotebookIds.single;
    expect(clonedId, isNot(summary.id));

    final clonedDoc = await repo.loadNotebookDocument(clonedId);
    expect(clonedDoc.notebook.hasPdfPages, isTrue);
    expect(clonedDoc.pages.length, 2);
    expect(clonedDoc.pages[0].isPdfPage, isTrue);
    expect(clonedDoc.pages[0].pdfPageIndex, 1);
    expect(clonedDoc.pages[0].content.strokes.single.id, 'st-backup');
    expect(clonedDoc.pages[1].isPdfPage, isFalse);
    expect(clonedDoc.pages[1].template, PaperTemplate.dotted);
  });
}
