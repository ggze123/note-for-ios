import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noteeiei/core/geometry/page_coordinate_transform.dart';
import 'package:noteeiei/core/models/page_elements.dart';
import 'package:noteeiei/core/storage/app_database.dart';
import 'package:noteeiei/core/storage/asset_store.dart';
import 'package:noteeiei/core/storage/page_content_store.dart';
import 'package:noteeiei/core/storage/storage_providers.dart';
import 'package:noteeiei/core/theme/app_theme.dart';
import 'package:noteeiei/features/editor/canvas/template_paper_painter.dart';
import 'package:noteeiei/features/editor/pdf/pdf_document_service.dart';
import 'package:noteeiei/features/editor/presentation/editor_screen.dart';
import 'package:noteeiei/features/editor/presentation/editor_toolbar.dart';
import 'package:noteeiei/features/editor/state/auto_save_coordinator.dart';
import 'package:noteeiei/features/editor/state/editor_controller.dart';
import 'package:noteeiei/features/library/data/library_repository.dart';

Future<ui.Image> _createColoredImage(
  Color color, {
  int width = 16,
  int height = 24,
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint()..color = color,
  );
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(width, height);
  } finally {
    picture.dispose();
  }
}

class _RenderedRecord {
  _RenderedRecord({
    required this.pageNumber,
    required this.widthPx,
    required this.heightPx,
    required this.lowPriority,
    required this.image,
  });

  final int pageNumber;
  final int widthPx;
  final int heightPx;
  final bool lowPriority;
  final ui.Image image;
}

class _TrackingPdfHandle implements PdfDocumentHandle {
  _TrackingPdfHandle({
    required this.pages,
    this.colorForPage,
  });

  @override
  final List<PdfPageMetrics> pages;
  final Color Function(int pageNumber)? colorForPage;

  final List<_RenderedRecord> renders = <_RenderedRecord>[];
  int disposeCalls = 0;

  int get renderCalls => renders.length;

  int get liveImageCount =>
      renders.where((record) => !record.image.debugDisposed).length;

  bool get allImagesDisposed =>
      renders.every((record) => record.image.debugDisposed);

  @override
  int get pageCount => pages.length;

  @override
  Future<ui.Image?> renderPageImage({
    required int pageNumber,
    required int widthPx,
    required int heightPx,
    bool lowPriority = false,
  }) async {
    final color = colorForPage?.call(pageNumber) ?? const Color(0xFF0D9488);
    final image = await _createColoredImage(
      color,
      width: widthPx.clamp(1, 32),
      height: heightPx.clamp(1, 32),
    );
    renders.add(
      _RenderedRecord(
        pageNumber: pageNumber,
        widthPx: widthPx,
        heightPx: heightPx,
        lowPriority: lowPriority,
        image: image,
      ),
    );
    return image;
  }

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

class _TrackingPdfService implements PdfDocumentService {
  _TrackingPdfService({
    required this.pages,
    this.colorForPage,
  });

  final List<PdfPageMetrics> pages;
  final Color Function(int pageNumber)? colorForPage;
  final List<_TrackingPdfHandle> openedHandles = <_TrackingPdfHandle>[];

  @override
  Future<PdfDocumentHandle> openBytes(
    Uint8List bytes, {
    required String sourceName,
  }) async {
    final handle = _TrackingPdfHandle(pages: pages, colorForPage: colorForPage);
    openedHandles.add(handle);
    return handle;
  }

  @override
  Future<PdfDocumentHandle> openFile(File file) async {
    final handle = _TrackingPdfHandle(pages: pages, colorForPage: colorForPage);
    openedHandles.add(handle);
    return handle;
  }
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  int maxTurns = 80,
}) async {
  for (var i = 0; i < maxTurns; i++) {
    await tester.pump();
    if (condition()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  await tester.pump();
}

void _commitStroke(EditorController controller, String pageId) {
  controller.beginPointerStroke(
    pageId: pageId,
    pagePointPt: const Offset(40, 40),
    kind: PointerDeviceKind.stylus,
    pressure: 0.5,
    pressureMin: 0.0,
    pressureMax: 1.0,
    tilt: 0.0,
    orientation: 0.0,
    timestampMs: 1,
  );
  controller.updatePointerStroke(
    pagePointPt: const Offset(120, 80),
    kind: PointerDeviceKind.stylus,
    pressure: 0.6,
    pressureMin: 0.0,
    pressureMax: 1.0,
    tilt: 0.0,
    orientation: 0.0,
    timestampMs: 16,
  );
  controller.endPointerStroke();
}

bool _containsEmoji(String value) {
  final emojiPattern = RegExp(
    r'[\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}]',
    unicode: true,
  );
  return emojiPattern.hasMatch(value);
}

void main() {
  late Directory tempDir;
  late AppDatabase db;
  late PageContentStore pageStore;
  late AssetStore assetStore;
  late LibraryRepository repo;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('noteeiei_editor_pdf_');
    db = AppDatabase.inMemory();
    pageStore = PageContentStore(tempDir);
    assetStore = AssetStore(tempDir);
  });

  tearDown(() async {
    await db.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test(
    'CommittedPageRenderer renders PDF background without ruled lines and layers ink on top',
    () async {
      final bgImage = await _createColoredImage(
        const Color(0xFF0D9488),
        width: 100,
        height: 100,
      );
      addTearDown(bgImage.dispose);

      final page = EditorPageState(
        pageId: 'pdf-1',
        sizePt: const PageSizePt(100, 100),
        template: PaperTemplate.ruled,
        backgroundType: PageBackgroundType.pdf,
        pdfAssetId: 'a' * 64,
        pdfPageIndex: 1,
        content: PageContent(
          strokes: <Stroke>[
            Stroke(
              id: 's1',
              toolType: ToolType.pen,
              penKind: PenKind.ballpoint,
              colorArgb: 0xFFDC2626,
              baseWidthPt: 6.0,
              points: const <StrokePoint>[
                StrokePoint(
                  x: 10,
                  y: 50,
                  pressure: 0.5,
                  tilt: 0,
                  orientation: 0,
                  timestampMs: 1,
                ),
                StrokePoint(
                  x: 90,
                  y: 50,
                  pressure: 0.5,
                  tilt: 0,
                  orientation: 0,
                  timestampMs: 10,
                ),
              ],
            ),
          ],
        ),
        contentRevision: 1,
      );

      final rendered = await CommittedPageRenderer.rasterize(
        page,
        pixelRatio: 1.0,
        paperColor: const Color(0xFFFFFEFA),
        ruleColor: const Color(0xFFD9E1DC),
        pdfBackgroundImage: bgImage,
      );
      addTearDown(rendered.dispose);

      final bytes = (await rendered.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      int redAt(int x, int y) => bytes.getUint8((y * 100 + x) * 4);
      int greenAt(int x, int y) => bytes.getUint8((y * 100 + x) * 4 + 1);
      int blueAt(int x, int y) => bytes.getUint8((y * 100 + x) * 4 + 2);

      // Background pixel at ruled line coordinate (x=56, y=24) must stay PDF teal, not rule line.
      expect(redAt(56, 24), lessThan(40));
      expect(greenAt(56, 24), greaterThan(120));
      expect(blueAt(56, 24), greaterThan(110));

      // Opaque red stroke center pixel at (50, 50) must be bright red on top of PDF teal.
      expect(redAt(50, 50), greaterThan(180));
      expect(greenAt(50, 50), lessThan(80));
    },
  );

  testWidgets(
    'EditorScreen caches PDF tile across stroke commits and debounces zoom re-renders',
    (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const metrics = <PdfPageMetrics>[
        PdfPageMetrics(pageNumber: 1, widthPt: 400, heightPt: 500),
      ];
      final pdfService = _TrackingPdfService(pages: metrics);
      repo = LibraryRepository(
        db: db,
        pageStore: pageStore,
        assetStore: assetStore,
      );

      final summary = (await tester.runAsync(
        () => repo.importPdfNotebook(
          title: 'Calculus PDF',
          pdfBytes: Uint8List.fromList(const <int>[0x25, 0x50, 0x44, 0x46]),
          pdfService: pdfService,
        ),
      ))!;
      pdfService.openedHandles.clear();
      final doc = (await tester.runAsync(
        () => repo.loadNotebookDocument(summary.id),
      ))!;
      final autoSave = AutoSaveCoordinator(
        onSave: (nbId, pageId, content) =>
            repo.savePageContent(nbId, pageId, content),
        debounceDuration: const Duration(milliseconds: 20),
      );
      addTearDown(autoSave.dispose);

      final container = ProviderContainer(
        overrides: [
          assetStoreProvider.overrideWith((ref) async => assetStore),
          pdfDocumentServiceProvider.overrideWithValue(pdfService),
        ],
      );
      addTearDown(container.dispose);

      await tester.runAsync(() => container.read(assetStoreProvider.future));
      final controller = container.read(editorControllerProvider.notifier);
      controller.loadNotebook(doc, autoSave: autoSave, repository: repo);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: EditorScreen(notebookId: doc.notebook.id),
          ),
        ),
      );

      await _pumpUntil(
        tester,
        () =>
            pdfService.openedHandles.isNotEmpty &&
            pdfService.openedHandles.first.renderCalls >= 1,
      );
      expect(find.text('PDF'), findsOneWidget);
      final handle = pdfService.openedHandles.first;
      final rendersAfterLoad = handle.renderCalls;

      // Committing ink at the same zoom reuses cached PDF tile without re-rendering PDFium.
      _commitStroke(controller, doc.pages.first.pageId);
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump();
      expect(handle.renderCalls, rendersAfterLoad);

      // Ctrl+wheel zoom changes pixelRatio from 1.0 -> higher; fallback tile prevents immediate re-render.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      final mouse = TestPointer(1, PointerDeviceKind.mouse);
      await tester.sendEventToBinding(
        mouse.hover(const Offset(512, 384)),
      );
      await tester.sendEventToBinding(mouse.scroll(const Offset(0, -450)));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();

      expect(handle.renderCalls, rendersAfterLoad);

      // After 120ms debounce settles, PDF tile re-renders at the higher pixel ratio.
      await tester.pump(const Duration(milliseconds: 140));
      await _pumpUntil(tester, () => handle.renderCalls > rendersAfterLoad);
      final rendersAfterZoom = handle.renderCalls;
      expect(handle.renders.last.widthPx, greaterThan(400));

      // Stroke commit at zoomed ratio also reuses cached PDF tile.
      _commitStroke(controller, doc.pages.first.pageId);
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump();
      expect(handle.renderCalls, rendersAfterZoom);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(handle.disposeCalls, greaterThanOrEqualTo(1));
      expect(handle.allImagesDisposed, isTrue);
    },
  );

  testWidgets(
    'scrolling a 12-page PDF keeps at most 3 live tiles and disposes on exit',
    (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final metrics = List<PdfPageMetrics>.generate(
        12,
        (i) => PdfPageMetrics(pageNumber: i + 1, widthPt: 595, heightPt: 842),
      );
      final pdfService = _TrackingPdfService(pages: metrics);
      repo = LibraryRepository(
        db: db,
        pageStore: pageStore,
        assetStore: assetStore,
      );

      final summary = (await tester.runAsync(
        () => repo.importPdfNotebook(
          title: 'Twelve Pages',
          pdfBytes: Uint8List.fromList(const <int>[0x25, 0x50, 0x44, 0x46, 1]),
          pdfService: pdfService,
        ),
      ))!;
      pdfService.openedHandles.clear();
      final doc = (await tester.runAsync(
        () => repo.loadNotebookDocument(summary.id),
      ))!;
      final autoSave = AutoSaveCoordinator(
        onSave: (nbId, pageId, content) =>
            repo.savePageContent(nbId, pageId, content),
        debounceDuration: const Duration(milliseconds: 20),
      );
      addTearDown(autoSave.dispose);

      final container = ProviderContainer(
        overrides: [
          assetStoreProvider.overrideWith((ref) async => assetStore),
          pdfDocumentServiceProvider.overrideWithValue(pdfService),
        ],
      );
      addTearDown(container.dispose);

      await tester.runAsync(() => container.read(assetStoreProvider.future));
      final controller = container.read(editorControllerProvider.notifier);
      controller.loadNotebook(doc, autoSave: autoSave, repository: repo);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: EditorScreen(notebookId: doc.notebook.id),
          ),
        ),
      );

      await _pumpUntil(
        tester,
        () =>
            pdfService.openedHandles.isNotEmpty &&
            pdfService.openedHandles.first.renderCalls >= 1,
      );
      final handle = pdfService.openedHandles.first;

      final mouse = TestPointer(2, PointerDeviceKind.mouse);
      await tester.sendEventToBinding(mouse.hover(const Offset(512, 384)));

      // Align top of page 0 with viewTop = 0 (_kCanvasTopInsetPx = 128.0).
      await tester.sendEventToBinding(mouse.scroll(const Offset(0, 128)));
      await tester.pump();
      await tester.pump();

      for (var step = 0; step < 11; step++) {
        // Page height (842pt) + CanvasViewportController.pageGapPt (16pt) = 858px at 100%.
        await tester.sendEventToBinding(mouse.scroll(const Offset(0, 858)));
        await tester.pump();
        await _pumpUntil(
          tester,
          () => handle.renders.any((r) => r.pageNumber == step + 2),
        );
        // Post-frame disposal drains evicted tiles.
        await tester.pump();
        expect(
          handle.liveImageCount,
          lessThanOrEqualTo(3),
          reason: 'Exceeded [visible ± 1] live tile cap at step $step',
        );
      }

      expect(handle.renders.last.pageNumber, greaterThanOrEqualTo(11));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(handle.disposeCalls, greaterThanOrEqualTo(1));
      expect(handle.allImagesDisposed, isTrue);
    },
  );

  testWidgets(
    'PageOverviewModal shows PDF badges, renders low-priority thumbnails, inserts Ruled note between PDF pages, and disposes on close',
    (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const metrics = <PdfPageMetrics>[
        PdfPageMetrics(pageNumber: 1, widthPt: 400, heightPt: 560),
        PdfPageMetrics(pageNumber: 2, widthPt: 400, heightPt: 560),
      ];
      final pdfService = _TrackingPdfService(pages: metrics);
      repo = LibraryRepository(
        db: db,
        pageStore: pageStore,
        assetStore: assetStore,
      );

      final summary = (await tester.runAsync(
        () => repo.importPdfNotebook(
          title: 'Mixed Deck',
          pdfBytes: Uint8List.fromList(const <int>[0x25, 0x50, 0x44, 0x46, 2]),
          pdfService: pdfService,
        ),
      ))!;
      pdfService.openedHandles.clear();
      final doc = (await tester.runAsync(
        () => repo.loadNotebookDocument(summary.id),
      ))!;
      final autoSave = AutoSaveCoordinator(
        onSave: (nbId, pageId, content) =>
            repo.savePageContent(nbId, pageId, content),
        debounceDuration: const Duration(milliseconds: 20),
      );
      addTearDown(autoSave.dispose);

      final container = ProviderContainer(
        overrides: [
          assetStoreProvider.overrideWith((ref) async => assetStore),
          pdfDocumentServiceProvider.overrideWithValue(pdfService),
        ],
      );
      addTearDown(container.dispose);

      await tester.runAsync(() => container.read(assetStoreProvider.future));
      final controller = container.read(editorControllerProvider.notifier);
      controller.loadNotebook(doc, autoSave: autoSave, repository: repo);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: EditorScreen(notebookId: doc.notebook.id),
          ),
        ),
      );
      await _pumpUntil(
        tester,
        () =>
            pdfService.openedHandles.isNotEmpty &&
            pdfService.openedHandles.first.renderCalls >= 1,
      );

      await tester.tap(find.byTooltip('Page Overview'));
      await tester.pumpAndSettle();

      await _pumpUntil(tester, () => pdfService.openedHandles.length >= 2);
      final modalHandle = pdfService.openedHandles[1];
      await _pumpUntil(tester, () => modalHandle.renderCalls >= 2);

      // Modal renders thumbnails with lowPriority: true.
      expect(
        modalHandle.renders.every((record) => record.lowPriority),
        isTrue,
      );

      // 1 badge in EditorTopNavBar + 2 badges on PDF thumbnails.
      expect(find.text('PDF'), findsNWidgets(3));

      // Insert a Ruled note page after PDF page 1 -> [PDF p1, Ruled Note, PDF p2].
      await tester.tap(find.byTooltip('Insert After (Page 1)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ruled'));
      await _pumpUntil(
        tester,
        () => container.read(editorControllerProvider).pages.length == 3,
      );
      await tester.pumpAndSettle();

      final pages = container.read(editorControllerProvider).pages;
      expect(pages[0].isPdfPage, isTrue);
      expect(pages[1].isPdfPage, isFalse);
      expect(pages[1].template, PaperTemplate.ruled);
      expect(pages[2].isPdfPage, isTrue);
      // Still only 3 PDF badges (Ruled note has no PDF badge).
      expect(find.text('PDF'), findsNWidgets(3));

      await tester.tap(find.byTooltip('Close Page Overview'));
      await tester.pumpAndSettle();
      expect(modalHandle.disposeCalls, greaterThanOrEqualTo(1));
      expect(modalHandle.allImagesDisposed, isTrue);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    'EditorTopNavBar Export & Backup menu flushes saves before onExportPdf and blocks on flush failure',
    (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      repo = LibraryRepository(
        db: db,
        pageStore: pageStore,
        assetStore: assetStore,
      );
      final summary = (await tester.runAsync(
        () => repo.createNotebook(
          title: 'Lecture',
          coverStyle: 'teal',
          defaultTemplate: PaperTemplate.ruled,
          defaultPageSize: PageSizePt.a4Portrait,
        ),
      ))!;
      final doc = (await tester.runAsync(
        () => repo.loadNotebookDocument(summary.id),
      ))!;
      final pageId = doc.pages.first.pageId;
      var failSave = false;
      final events = <String>[];
      final autoSave = AutoSaveCoordinator(
        debounceDuration: const Duration(seconds: 10),
        onSave: (nbId, pId, content) async {
          events.add('flush');
          if (failSave) {
            throw const FileSystemException('Disk full');
          }
          await repo.savePageContent(nbId, pId, content);
        },
      );
      addTearDown(autoSave.dispose);

      final container = ProviderContainer();
      addTearDown(container.dispose);
      final controller = container.read(editorControllerProvider.notifier);
      controller.loadNotebook(doc, autoSave: autoSave, repository: repo);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: EditorScreen(
              notebookId: doc.notebook.id,
              onExportNotebook: (_) async => events.add('backup'),
              onExportPdf: (_) async => events.add('pdf'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final menuButton = find.byTooltip('Export & Backup');
      expect(menuButton, findsOneWidget);
      final size = tester.getSize(menuButton);
      expect(size.width, greaterThanOrEqualTo(44.0));
      expect(size.height, greaterThanOrEqualTo(44.0));

      // Verify zero emojis in top nav bar text.
      for (final textWidget in tester.widgetList<Text>(
        find.descendant(
          of: find.byType(EditorTopNavBar),
          matching: find.byType(Text),
        ),
      )) {
        expect(_containsEmoji(textWidget.data ?? ''), isFalse);
      }

      // 1) Successful flush precedes onExportPdf callback.
      _commitStroke(controller, pageId);
      await tester.tap(menuButton);
      await tester.pumpAndSettle();
      expect(find.text('Export Flattened PDF (.pdf)'), findsOneWidget);
      expect(find.text('Export Backup (.noteeiei.zip)'), findsOneWidget);
      await tester.tap(find.text('Export Flattened PDF (.pdf)'));
      await _pumpUntil(tester, () => events.contains('pdf'));
      expect(events, equals(<String>['flush', 'pdf']));

      // 2) Failed flush blocks onExportPdf and shows error SnackBar.
      events.clear();
      failSave = true;
      _commitStroke(controller, pageId);
      await tester.tap(menuButton);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Export Flattened PDF (.pdf)'));
      await _pumpUntil(
        tester,
        () => find
            .text('Could not save latest changes. Please try again.')
            .evaluate()
            .isNotEmpty,
      );
      expect(events, equals(<String>['flush']));
      expect(events.contains('pdf'), isFalse);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );
}
