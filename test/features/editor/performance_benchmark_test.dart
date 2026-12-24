import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noteeiei/core/geometry/page_coordinate_transform.dart';
import 'package:noteeiei/core/models/page_elements.dart';
import 'package:noteeiei/core/storage/app_database.dart' as db_schema;
import 'package:noteeiei/core/storage/asset_store.dart';
import 'package:noteeiei/core/storage/backup_archive_service.dart';
import 'package:noteeiei/core/storage/page_content_store.dart';
import 'package:noteeiei/core/theme/app_theme.dart';
import 'package:noteeiei/features/editor/canvas/active_stroke_painter.dart';
import 'package:noteeiei/features/editor/canvas/template_paper_painter.dart';
import 'package:noteeiei/features/editor/canvas/viewport_controller.dart';
import 'package:noteeiei/features/editor/pdf/flattened_pdf_exporter.dart';
import 'package:noteeiei/features/editor/pdf/pdf_document_service.dart';
import 'package:noteeiei/features/editor/pdf/pdf_page_tile_cache.dart';
import 'package:noteeiei/features/editor/tools/eraser_engine.dart';
import 'package:noteeiei/features/editor/tools/lasso_engine.dart';
import 'package:noteeiei/features/library/data/library_repository.dart';
import 'package:noteeiei/features/library/presentation/notebook_dialogs.dart';

class _TrackingPdfHandle implements PdfDocumentHandle {
  _TrackingPdfHandle({
    required this.pages,
    required this.onImageCreated,
  });

  @override
  final List<PdfPageMetrics> pages;
  final VoidCallback onImageCreated;
  bool disposed = false;

  @override
  int get pageCount => pages.length;

  @override
  Future<ui.Image?> renderPageImage({
    required int pageNumber,
    required int widthPx,
    required int heightPx,
    bool lowPriority = false,
  }) async {
    onImageCreated();
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawColor(const ui.Color(0xFFFFFFFF), ui.BlendMode.src);
    final picture = recorder.endRecording();
    try {
      return await picture.toImage(16, 16);
    } finally {
      picture.dispose();
    }
  }

  @override
  Future<PdfRenderedBitmap?> renderPageBitmap({
    required int pageNumber,
    required int widthPx,
    required int heightPx,
    bool lowPriority = false,
  }) async {
    return null;
  }

  @override
  Future<void> dispose() async {
    disposed = true;
  }
}

class _TrackingPdfService implements PdfDocumentService {
  _TrackingPdfService({
    required int totalPages,
    this.pageSizePt = PageSizePt.a4Portrait,
  }) : _pages = List<PdfPageMetrics>.generate(
          totalPages,
          (i) => PdfPageMetrics(
            pageNumber: i + 1,
            widthPt: pageSizePt.width,
            heightPt: pageSizePt.height,
          ),
          growable: false,
        );

  final PageSizePt pageSizePt;
  final List<PdfPageMetrics> _pages;
  int createdImages = 0;

  @override
  Future<PdfDocumentHandle> openFile(File file) async {
    return _TrackingPdfHandle(
      pages: _pages,
      onImageCreated: () => createdImages++,
    );
  }

  @override
  Future<PdfDocumentHandle> openBytes(
    Uint8List bytes, {
    required String sourceName,
  }) async {
    return _TrackingPdfHandle(
      pages: _pages,
      onImageCreated: () => createdImages++,
    );
  }
}

Stroke _buildStroke({
  required String id,
  required int index,
  required ToolType toolType,
  required PenKind penKind,
  required int pointCount,
}) {
  final row = index ~/ 30;
  final col = index % 30;
  final startX = 24.0 + col * 18.0;
  final startY = 32.0 + row * 19.0;
  final colorArgb = switch (toolType) {
    ToolType.highlighter => 0x73FDE047,
    ToolType.pen => penKind == PenKind.fountain ? 0xFF0F172A : 0xFF0D9488,
    _ => 0xFF0F172A,
  };
  final widthPt = switch (toolType) {
    ToolType.highlighter => 10.0,
    ToolType.pen => penKind == PenKind.fountain ? 2.4 : 1.6,
    _ => 2.0,
  };

  return Stroke(
    id: id,
    toolType: toolType,
    penKind: toolType == ToolType.pen ? penKind : null,
    colorArgb: colorArgb,
    baseWidthPt: widthPt,
    points: List<StrokePoint>.generate(
      pointCount,
      (j) => StrokePoint(
        x: startX + j * 0.75,
        y: startY + (j.isEven ? 0.0 : 3.5),
        pressure: 0.35 + (j % 5) * 0.14,
        tilt: 0.1,
        orientation: 0.2,
        timestampMs: 1000 + index * 50 + j * 8,
      ),
      growable: false,
    ),
  );
}

PageContent _buildDensePageContent() {
  final strokes = List<Stroke>.generate(1200, (i) {
    if (i < 600) {
      return _buildStroke(
        id: 'f-$i',
        index: i,
        toolType: ToolType.pen,
        penKind: PenKind.fountain,
        pointCount: 20,
      );
    }
    if (i < 1000) {
      return _buildStroke(
        id: 'b-$i',
        index: i,
        toolType: ToolType.pen,
        penKind: PenKind.ballpoint,
        pointCount: 20,
      );
    }
    return _buildStroke(
      id: 'h-$i',
      index: i,
      toolType: ToolType.highlighter,
      penKind: PenKind.ballpoint,
      pointCount: 20,
    );
  }, growable: false);

  final shapes = List<ShapeElement>.generate(
    20,
    (i) => ShapeElement(
      id: 'shape-$i',
      kind: ShapeKind.values[i % ShapeKind.values.length],
      colorArgb: i.isEven ? 0xFF0D9488 : 0x73FDE047,
      strokeWidthPt: i.isEven ? 2.0 : 8.0,
      isHighlighter: i.isOdd,
      start: Offset(40.0 + (i % 5) * 100.0, 40.0 + (i ~/ 5) * 160.0),
      end: Offset(100.0 + (i % 5) * 100.0, 100.0 + (i ~/ 5) * 160.0),
    ),
    growable: false,
  );

  final textBoxes = List<TextElement>.generate(
    10,
    (i) => TextElement(
      id: 'text-$i',
      text: 'สรุปบทที่ ${i + 1} วรรณยุกต์น้ำก่ำ 📝',
      x: 36.0 + (i % 2) * 260.0,
      y: 40.0 + (i ~/ 2) * 140.0,
      widthPt: 220.0,
      fontSizePt: 14.0,
      colorArgb: 0xFF1C2B29,
      isBold: i.isEven,
      isItalic: i.isOdd,
      textAlign: i % 3 == 0 ? 'left' : (i % 3 == 1 ? 'center' : 'right'),
    ),
    growable: false,
  );

  return PageContent(
    strokes: strokes,
    shapes: shapes,
    textBoxes: textBoxes,
  );
}

void main() {
  group('Milestone 5 performance benchmarks & virtualization', () {
    late Directory tempDir;
    late AssetStore assetStore;
    late String pdfAssetId;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('noteeiei_m5_bench_');
      assetStore = AssetStore(tempDir);
      pdfAssetId = await assetStore.storePdfBytes(
        Uint8List.fromList(utf8.encode('%PDF-1.4\n%fake-120-page-fixture\n')),
      );
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('120-page PDF virtualization keeps <= 4 live tiles and disposes all',
        () async {
      const totalPages = 120;
      final pages = List<EditorPageState>.generate(
        totalPages,
        (i) => EditorPageState(
          pageId: 'pdf-page-$i',
          sizePt: PageSizePt.a4Portrait,
          template: PaperTemplate.blank,
          content: PageContent.empty(),
          contentRevision: 0,
          backgroundType: PageBackgroundType.pdf,
          pdfAssetId: pdfAssetId,
          pdfPageIndex: i + 1,
        ),
        growable: false,
      );
      final pageSizes =
          pages.map((p) => p.sizePt.toSize).toList(growable: false);

      final pdfService = _TrackingPdfService(totalPages: totalPages);
      var disposedTiles = 0;
      final tileCache = PdfPageTileCache(
        assetStore: assetStore,
        pdfService: pdfService,
        onTileDisposed: () => disposedTiles++,
      );
      final viewport = CanvasViewportController();
      addTearDown(viewport.dispose);

      final pageStridePx =
          PageSizePt.a4Portrait.height + CanvasViewportController.pageGapPt;
      for (var i = 0; i < totalPages; i++) {
        final buffered = viewport.computeBufferedPageIndices(
          pageSizesPt: pageSizes,
          viewportHeightPx: 1024.0,
          scrollOffsetPx: i * pageStridePx,
        );
        expect(buffered.length, lessThanOrEqualTo(4));

        final keepIds = <String>{
          for (final index in buffered) pages[index].pageId,
        };
        tileCache.evictOutside(keepIds);

        for (final index in buffered) {
          await tileCache.ensureRendered(
            page: pages[index],
            pixelRatio: 1.0,
            isStillBuffered: () => keepIds.contains(pages[index].pageId),
          );
        }
        expect(tileCache.tileCount, lessThanOrEqualTo(4));
      }

      await tileCache.disposeAll();
      expect(tileCache.tileCount, 0);
      expect(disposedTiles, pdfService.createdImages);
      expect(pdfService.createdImages, greaterThanOrEqualTo(totalPages));
    });

    test(
        'PdfPageTileCache LRU caps 120 overview thumbnails at 24 and preserves MRU',
        () async {
      const totalPages = 120;
      const cacheLimit = 24;
      final pages = List<EditorPageState>.generate(
        totalPages,
        (i) => EditorPageState(
          pageId: 'thumb-$i',
          sizePt: PageSizePt.a4Portrait,
          template: PaperTemplate.blank,
          content: PageContent.empty(),
          contentRevision: 0,
          backgroundType: PageBackgroundType.pdf,
          pdfAssetId: pdfAssetId,
          pdfPageIndex: i + 1,
        ),
        growable: false,
      );

      final pdfService = _TrackingPdfService(totalPages: totalPages);
      var disposedTiles = 0;
      final cache = PdfPageTileCache(
        assetStore: assetStore,
        pdfService: pdfService,
        maxTileDimensionPx: 320,
        maxCachedTiles: cacheLimit,
        onTileDisposed: () => disposedTiles++,
      );

      // Fill exactly 24 entries: thumb-0 (LRU) .. thumb-23 (MRU).
      for (var i = 0; i < cacheLimit; i++) {
        await cache.ensureRendered(
          page: pages[i],
          pixelRatio: 0.5,
          lowPriority: true,
          isStillBuffered: () => true,
        );
        expect(cache.tileCount, lessThanOrEqualTo(cacheLimit));
      }

      // Touch thumb-0 so it becomes MRU; thumb-1 should be evicted next.
      final touched = cache.getBestAvailable(
        pages[0].pageId,
        pdfAssetId: pdfAssetId,
        pdfPageIndex: 1,
      );
      expect(touched, isNotNull);

      await cache.ensureRendered(
        page: pages[24],
        pixelRatio: 0.5,
        lowPriority: true,
        isStillBuffered: () => true,
      );
      expect(cache.tileCount, cacheLimit);
      expect(
        cache.getBestAvailable(
          pages[0].pageId,
          pdfAssetId: pdfAssetId,
          pdfPageIndex: 1,
        ),
        isNotNull,
      );
      expect(
        cache.getBestAvailable(
          pages[1].pageId,
          pdfAssetId: pdfAssetId,
          pdfPageIndex: 2,
        ),
        isNull,
      );

      // Stream through the remaining pages up to 120.
      for (var i = 25; i < totalPages; i++) {
        await cache.ensureRendered(
          page: pages[i],
          pixelRatio: 0.5,
          lowPriority: true,
          isStillBuffered: () => true,
        );
        expect(cache.tileCount, lessThanOrEqualTo(cacheLimit));
      }

      await cache.disposeAll();
      expect(cache.tileCount, 0);
      expect(disposedTiles, pdfService.createdImages);
    });

    test(
        'CommittedPageRenderer caps poster-size rasters and aligns A4 right edge',
        () async {
      final posterDims = CommittedPageRenderer.computeRasterDimensions(
        const PageSizePt(6000, 3000),
        2.0,
      );
      expect(posterDims.widthPx, 4096);
      expect(posterDims.heightPx, 2048);

      final posterPage = EditorPageState(
        pageId: 'poster',
        sizePt: const PageSizePt(6000, 3000),
        template: PaperTemplate.blank,
        content: PageContent.empty(),
        contentRevision: 1,
      );
      final posterImage = await CommittedPageRenderer.rasterize(
        posterPage,
        pixelRatio: 2.0,
        maxDimensionPx: 512,
      );
      try {
        expect(posterImage.width, 512);
        expect(posterImage.height, 256);
      } finally {
        posterImage.dispose();
      }

      // Verify fractional A4 edge maps to widthPx - 1 without right-edge stretch drift.
      final a4Page = EditorPageState(
        pageId: 'a4-edge',
        sizePt: PageSizePt.a4Portrait,
        template: PaperTemplate.blank,
        contentRevision: 1,
        content: PageContent(
          strokes: <Stroke>[
            Stroke(
              id: 'edge-stroke',
              toolType: ToolType.pen,
              penKind: PenKind.ballpoint,
              colorArgb: 0xFF000000,
              baseWidthPt: 4.0,
              points: const <StrokePoint>[
                StrokePoint(
                  x: 594.5,
                  y: 100.0,
                  pressure: 0.7,
                  tilt: 0.0,
                  orientation: 0.0,
                  timestampMs: 0,
                ),
                StrokePoint(
                  x: 594.5,
                  y: 200.0,
                  pressure: 0.7,
                  tilt: 0.0,
                  orientation: 0.0,
                  timestampMs: 16,
                ),
              ],
            ),
          ],
        ),
      );
      final a4Image = await CommittedPageRenderer.rasterize(
        a4Page,
        pixelRatio: 1.0,
      );
      try {
        expect(a4Image.width, 596);
        expect(a4Image.height, 842);
        final byteData =
            await a4Image.toByteData(format: ui.ImageByteFormat.rawRgba);
        expect(byteData, isNotNull);
        final offset = (150 * a4Image.width + (a4Image.width - 1)) * 4;
        expect(byteData!.getUint8(offset), lessThan(40));
        expect(byteData.getUint8(offset + 1), lessThan(40));
        expect(byteData.getUint8(offset + 2), lessThan(40));
      } finally {
        a4Image.dispose();
      }
    });

    test(
        '1,200-stroke dense page passes rasterize, active repaint, eraser, lasso, and JSON round-trip',
        () async {
      final denseContent = _buildDensePageContent();
      expect(denseContent.strokes.length, 1200);
      expect(denseContent.shapes.length, 20);
      expect(denseContent.textBoxes.length, 10);

      final densePage = EditorPageState(
        pageId: 'dense-1200',
        sizePt: PageSizePt.a4Portrait,
        template: PaperTemplate.ruled,
        content: denseContent,
        contentRevision: 1,
      );

      final rasterSw = Stopwatch()..start();
      final image = await CommittedPageRenderer.rasterize(
        densePage,
        pixelRatio: 1.0,
      );
      rasterSw.stop();
      try {
        expect(image.width, 596);
        expect(image.height, 842);
        expect(rasterSw.elapsedMilliseconds, lessThan(15000));
      } finally {
        image.dispose();
      }

      // 100 live repaints of a single 60-point fountain stroke on ActiveStrokePainter.
      final activeStroke = _buildStroke(
        id: 'live-fountain',
        index: 0,
        toolType: ToolType.pen,
        penKind: PenKind.fountain,
        pointCount: 60,
      );
      final activePainter = ActiveStrokePainter(
        activeStroke: activeStroke,
        scale: 1.5,
      );
      final activeSw = Stopwatch()..start();
      for (var i = 0; i < 100; i++) {
        final recorder = ui.PictureRecorder();
        final canvas = ui.Canvas(recorder);
        activePainter.paint(canvas, const ui.Size(596, 842));
        recorder.endRecording().dispose();
      }
      activeSw.stop();
      expect(activeSw.elapsedMilliseconds, lessThan(5000));

      // EraserEngine whole-stroke and partial vector-split passes.
      const eraser = EraserEngine();
      var nextSplitId = 0;
      final strokeErased = eraser.erase(
        content: denseContent,
        eraserPathPt: const <Offset>[Offset(20, 32), Offset(100, 32)],
        eraserRadiusPt: 6.0,
        mode: EraserMode.stroke,
        nextId: () => 's-${nextSplitId++}',
      );
      expect(strokeErased.didChange, isTrue);
      expect(
        strokeErased.updatedContent.strokes.length,
        lessThan(denseContent.strokes.length),
      );

      final partialErased = eraser.erase(
        content: denseContent,
        eraserPathPt: const <Offset>[Offset(31, 20), Offset(31, 80)],
        eraserRadiusPt: 2.5,
        mode: EraserMode.partial,
        nextId: () => 'p-${nextSplitId++}',
      );
      expect(partialErased.didChange, isTrue);
      expect(partialErased.updatedContent.strokes, isNotEmpty);

      // LassoEngine select + translate + scale + recolor.
      const lasso = LassoEngine();
      final selection = lasso.select(
        pageId: densePage.pageId,
        content: denseContent,
        polygonPt: const <Offset>[
          Offset(10, 10),
          Offset(260, 10),
          Offset(260, 260),
          Offset(10, 260),
        ],
      );
      expect(selection, isNotNull);
      expect(selection!.strokeIds, isNotEmpty);

      final (translated, translatedSel) = lasso.translate(
        denseContent,
        selection,
        const Offset(12, 8),
      );
      expect(translated.strokes.length, 1200);
      final (scaled, scaledSel) = lasso.scale(
        translated,
        translatedSel,
        anchorPt: translatedSel.boundsPt.center,
        scaleFactor: 1.25,
      );
      expect(scaled.strokes.length, 1200);
      final recolored = lasso.recolor(scaled, scaledSel, 0xFFC2410C);
      final targetId = scaledSel.strokeIds.first;
      final recoloredStroke =
          recolored.strokes.firstWhere((s) => s.id == targetId);
      expect(recoloredStroke.colorArgb & 0x00FFFFFF, 0xC2410C);

      // Full JSON round-trip.
      final encoded = jsonEncode(denseContent.toJson());
      final decoded = PageContent.fromJson(
        jsonDecode(encoded) as Map<String, dynamic>,
      );
      expect(decoded, equals(denseContent));
    });

    test('25-page mixed notebook backup/restore and flattened PDF export succeed',
        () async {
      final db = db_schema.AppDatabase.inMemory();
      final pageStore = PageContentStore(tempDir);
      final repo = LibraryRepository(
        db: db,
        pageStore: pageStore,
        assetStore: assetStore,
      );
      final backupService = BackupArchiveService(
        db: db,
        pageStore: pageStore,
        assetStore: assetStore,
        repository: repo,
      );
      final pdfService = _TrackingPdfService(totalPages: 1);
      final exporter = FlattenedPdfExporter(
        assetStore: assetStore,
        pdfService: pdfService,
      );
      addTearDown(db.close);

      final nb = await repo.createNotebook(
        title: 'M5 Stress Notebook',
        coverStyle: '#0D9488',
        defaultTemplate: PaperTemplate.ruled,
        defaultPageSize: PageSizePt.a4Portrait,
      );
      for (var i = 1; i < 25; i++) {
        await repo.insertPage(
          notebookId: nb.id,
          insertIndex: i,
          template: PaperTemplate.values[i % PaperTemplate.values.length],
        );
      }

      final docBefore = await repo.loadNotebookDocument(nb.id);
      expect(docBefore.pages.length, 25);

      for (var i = 0; i < docBefore.pages.length; i++) {
        final page = docBefore.pages[i];
        await repo.savePageContent(
          nb.id,
          page.pageId,
          PageContent(
            strokes: <Stroke>[
              _buildStroke(
                id: 's-$i-a',
                index: i,
                toolType: ToolType.pen,
                penKind: PenKind.fountain,
                pointCount: 16,
              ),
              _buildStroke(
                id: 's-$i-hl',
                index: i + 1,
                toolType: ToolType.highlighter,
                penKind: PenKind.ballpoint,
                pointCount: 10,
              ),
            ],
            shapes: <ShapeElement>[
              ShapeElement(
                id: 'sh-$i',
                kind: ShapeKind.rectangle,
                colorArgb: 0xFF0D9488,
                strokeWidthPt: 2.0,
                isHighlighter: false,
                start: const Offset(40, 40),
                end: const Offset(140, 120),
              ),
            ],
            textBoxes: <TextElement>[
              TextElement(
                id: 'tx-$i',
                text: 'หน้า ${i + 1} ทดสอบภาษาไทย น้ำก่ำ 📌',
                x: 40,
                y: 160,
                widthPt: 240,
                fontSizePt: 14,
                colorArgb: 0xFF1C2B29,
                isBold: false,
                isItalic: false,
                textAlign: 'left',
              ),
            ],
          ),
        );
      }

      final zipBytes = await backupService.exportNotebook(nb.id);
      final inspection = await backupService.inspectArchive(zipBytes);
      expect(inspection.notebookCount, 1);
      expect(inspection.pageCount, 25);

      final restored = await backupService.restoreArchive(
        zipBytes,
        conflictStrategy: BackupConflictStrategy.cloneWithNewIds,
      );
      expect(restored.notebooksRestored, 1);
      expect(restored.pagesRestored, 25);

      final docFull = await repo.loadNotebookDocument(nb.id);
      final exportedPdf = await exporter.exportNotebook(
        docFull,
        options: const FlattenedPdfExportOptions(
          textLayerDpi: 144.0,
          maxRasterDimensionPx: 1200,
        ),
      );
      final pdfHeader = utf8.decode(exportedPdf.sublist(0, 5));
      expect(pdfHeader, '%PDF-');
      expect(exportedPdf.length, greaterThan(2048));
    });
  });

  group('Milestone 5 hardening regression tests', () {
    late Directory tempDir;
    late db_schema.AppDatabase db;
    late PageContentStore pageStore;
    late AssetStore assetStore;
    late int clockMs;
    late LibraryRepository repo;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('noteeiei_m5_harden_');
      db = db_schema.AppDatabase.inMemory();
      pageStore = PageContentStore(tempDir);
      assetStore = AssetStore(tempDir);
      clockMs = 1700000000000;
      repo = LibraryRepository(
        db: db,
        pageStore: pageStore,
        assetStore: assetStore,
        nowMs: () => clockMs++,
      );
    });

    tearDown(() async {
      await db.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test(
        'importPdfNotebook rollback preserves original DB error despite corrupt unrelated page JSON',
        () async {
      final existing = await repo.createNotebook(
        title: 'Existing',
        coverStyle: '#0D9488',
        defaultTemplate: PaperTemplate.blank,
        defaultPageSize: PageSizePt.a4Portrait,
      );
      final existingPageId =
          (await repo.loadNotebookDocument(existing.id)).pages.single.pageId;
      final corruptFile = pageStore.pageFile(existing.id, existingPageId);
      await corruptFile.writeAsString('{not valid json');

      await db.customStatement('''
        CREATE TRIGGER fail_pdf_page_insert
        BEFORE INSERT ON pages
        WHEN NEW.background_type = 'pdf'
        BEGIN
          SELECT RAISE(ABORT, 'injected pdf insert failure');
        END;
      ''');

      final pdfService = _TrackingPdfService(totalPages: 2);
      await expectLater(
        repo.importPdfNotebook(
          pdfBytes: Uint8List.fromList(utf8.encode('%PDF-1.4\n%sample\n')),
          title: 'Broken Import',
          pdfService: pdfService,
        ),
        throwsA(
          predicate<Object>(
            (e) => e.toString().contains('injected pdf insert failure'),
          ),
        ),
      );
    });

    test('insertPage, reorderPages, and deletePage bump syncVersion and updatedAt',
        () async {
      final nb = await repo.createNotebook(
        title: 'Sync Version NB',
        coverStyle: '#0D9488',
        defaultTemplate: PaperTemplate.ruled,
        defaultPageSize: PageSizePt.a4Portrait,
      );
      final initialDoc = await repo.loadNotebookDocument(nb.id);
      final p0 = initialDoc.pageMetadata.single;

      // Insert at index 0 shifts p0 to sortOrder 1.
      final inserted = await repo.insertPage(
        notebookId: nb.id,
        insertIndex: 0,
        template: PaperTemplate.grid,
      );
      final afterInsert = await repo.loadNotebookDocument(nb.id);
      final p0AfterInsert =
          afterInsert.pageMetadata.firstWhere((m) => m.id == p0.id);
      expect(p0AfterInsert.sortOrder, 1);
      expect(p0AfterInsert.syncVersion, greaterThan(p0.syncVersion));
      expect(p0AfterInsert.updatedAt, greaterThan(p0.updatedAt));

      // Reorder swaps inserted and p0.
      await repo.reorderPages(
        notebookId: nb.id,
        orderedPageIds: <String>[p0.id, inserted.pageId],
      );
      final afterReorder = await repo.loadNotebookDocument(nb.id);
      final p0AfterReorder =
          afterReorder.pageMetadata.firstWhere((m) => m.id == p0.id);
      final insAfterReorder =
          afterReorder.pageMetadata.firstWhere((m) => m.id == inserted.pageId);
      expect(p0AfterReorder.sortOrder, 0);
      expect(p0AfterReorder.syncVersion, greaterThan(p0AfterInsert.syncVersion));
      expect(insAfterReorder.syncVersion, greaterThan(0));

      // Delete first page shifts second page from sortOrder 1 to 0.
      await repo.deletePage(notebookId: nb.id, pageId: p0.id);
      final afterDelete = await repo.loadNotebookDocument(nb.id);
      final remaining = afterDelete.pageMetadata.single;
      expect(remaining.id, inserted.pageId);
      expect(remaining.sortOrder, 0);
      expect(remaining.syncVersion, greaterThan(insAfterReorder.syncVersion));
    });

    test('PageContentStore rejects whitespace, trailing dot, reserved, and illegal IDs',
        () {
      const invalidIds = <String>[
        ' leading',
        'trailing ',
        'page.',
        'CON',
        'nul.json',
        'COM1',
        'lpt9.bak',
        'bad*name',
        'bad?name',
        'bad<name',
        'bad>name',
        'bad|name',
        'bad"name',
      ];
      for (final bad in invalidIds) {
        expect(
          () => pageStore.pageFile('valid-nb', bad),
          throwsA(isA<ArgumentError>()),
          reason: 'Expected "$bad" to be rejected',
        );
      }
      // Valid UUID continues to succeed.
      expect(
        pageStore.pageFile('nb-1', '550e8400-e29b-41d4-a716-446655440000').path,
        endsWith('550e8400-e29b-41d4-a716-446655440000.json'),
      );
    });

    testWidgets(
        'FolderDialog and ConfirmDeleteDialog do not overflow in tight 320x220 viewport',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 220));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(
            body: Center(
              child: FolderDialog(
                title: 'Rename Folder',
                confirmLabel: 'Save',
                helperText: 'Organize lecture notes cleanly.',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: const Scaffold(
            body: Center(
              child: ConfirmDeleteDialog(
                title: 'Delete Very Long Notebook Title Here?',
                message:
                    'This permanently deletes this notebook and all of its pages from this device.',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });
}
