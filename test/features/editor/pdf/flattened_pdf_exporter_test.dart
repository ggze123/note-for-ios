import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noteeiei/core/geometry/page_coordinate_transform.dart';
import 'package:noteeiei/core/models/page_elements.dart';
import 'package:noteeiei/core/storage/asset_store.dart';
import 'package:noteeiei/features/editor/pdf/flattened_pdf_exporter.dart';
import 'package:noteeiei/features/editor/pdf/pdf_document_service.dart';
import 'package:noteeiei/features/library/models/library_models.dart';
import 'package:pdf/pdf.dart' as pdf;

Future<Uint8List> _createTopTealPdfBytes() async {
  // Creates a 2-page PDF:
  // Page 1 (Portrait 200x300): top half teal (#0D9488), bottom half white.
  // Page 2 (Landscape 320x180): solid blue-ish top strip (#1D4ED8).
  final doc = pdf.PdfDocument();

  final p1 = pdf.PdfPage(
    doc,
    pageFormat: const pdf.PdfPageFormat(200, 300, marginAll: 0),
  );
  final g1 = p1.getGraphics();
  g1.setFillColor(const pdf.PdfColor(1.0, 1.0, 1.0));
  g1.drawRect(0, 0, 200, 300);
  g1.fillPath();
  // In PDF bottom-up coords, y=150..300 is the TOP half!
  g1.setFillColor(const pdf.PdfColor(13 / 255, 148 / 255, 136 / 255));
  g1.drawRect(0, 150, 200, 150);
  g1.fillPath();

  final p2 = pdf.PdfPage(
    doc,
    pageFormat: const pdf.PdfPageFormat(320, 180, marginAll: 0),
  );
  final g2 = p2.getGraphics();
  g2.setFillColor(const pdf.PdfColor(1.0, 1.0, 1.0));
  g2.drawRect(0, 0, 320, 180);
  g2.fillPath();
  g2.setFillColor(const pdf.PdfColor(29 / 255, 78 / 255, 216 / 255));
  g2.drawRect(0, 120, 320, 60);
  g2.fillPath();

  return doc.save();
}

Future<Uint8List> _createTinyPngBytes() async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(
    const ui.Rect.fromLTWH(0, 0, 4, 4),
    ui.Paint()..color = const ui.Color(0xFFDC2626),
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(4, 4);
  try {
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    return byteData!.buffer.asUint8List();
  } finally {
    image.dispose();
    picture.dispose();
  }
}

NotebookDocument _docWithPages(List<EditorPageState> pages) {
  return NotebookDocument(
    notebook: const NotebookSummary(
      id: 'nb-1',
      title: 'Export Test',
      coverStyle: '#0D9488',
      defaultPaperTemplate: PaperTemplate.ruled,
      defaultPageWidthPt: 200,
      defaultPageHeightPt: 300,
      pageCount: 1,
      hasPdfPages: false,
      createdAt: 1,
      updatedAt: 1,
      syncVersion: 0,
    ),
    pages: pages,
    pageMetadata: const <PageMetadata>[],
  );
}

Stroke _ballpointLine(
  String id,
  double x1,
  double y1,
  double x2,
  double y2, {
  int colorArgb = 0xFFDC2626,
  double width = 8.0,
}) {
  return Stroke(
    id: id,
    toolType: ToolType.pen,
    penKind: PenKind.ballpoint,
    colorArgb: colorArgb,
    baseWidthPt: width,
    points: <StrokePoint>[
      StrokePoint(x: x1, y: y1, pressure: 0.7, tilt: 0, orientation: 0, timestampMs: 1),
      StrokePoint(x: x2, y: y2, pressure: 0.7, tilt: 0, orientation: 0, timestampMs: 20),
    ],
  );
}

class _CountingPdfHandle implements PdfDocumentHandle {
  _CountingPdfHandle(this._inner, {this.throwOnPage});

  final PdfDocumentHandle _inner;
  final int? throwOnPage;
  int disposeCalls = 0;

  @override
  int get pageCount => _inner.pageCount;

  @override
  List<PdfPageMetrics> get pages => _inner.pages;

  @override
  Future<PdfRenderedBitmap?> renderPageBitmap({
    required int pageNumber,
    required int widthPx,
    required int heightPx,
    bool lowPriority = false,
  }) async {
    if (throwOnPage == pageNumber) {
      throw StateError('Simulated render error on page $pageNumber');
    }
    return _inner.renderPageBitmap(
      pageNumber: pageNumber,
      widthPx: widthPx,
      heightPx: heightPx,
      lowPriority: lowPriority,
    );
  }

  @override
  Future<ui.Image?> renderPageImage({
    required int pageNumber,
    required int widthPx,
    required int heightPx,
    bool lowPriority = false,
  }) {
    return _inner.renderPageImage(
      pageNumber: pageNumber,
      widthPx: widthPx,
      heightPx: heightPx,
      lowPriority: lowPriority,
    );
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
    await _inner.dispose();
  }
}

class _CountingPdfService implements PdfDocumentService {
  _CountingPdfService(this._inner, {this.throwOnPage});

  final PdfDocumentService _inner;
  final int? throwOnPage;
  final List<_CountingPdfHandle> handles = <_CountingPdfHandle>[];

  @override
  Future<PdfDocumentHandle> openFile(File file) async {
    final handle = _CountingPdfHandle(
      await _inner.openFile(file),
      throwOnPage: throwOnPage,
    );
    handles.add(handle);
    return handle;
  }

  @override
  Future<PdfDocumentHandle> openBytes(
    Uint8List bytes, {
    required String sourceName,
  }) =>
      _inner.openBytes(bytes, sourceName: sourceName);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late AssetStore assetStore;
  late PdfrxDocumentService pdfrxService;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('noteeiei_export_test_');
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getTemporaryDirectory' ||
          call.method == 'getApplicationDocumentsDirectory' ||
          call.method == 'getApplicationSupportDirectory') {
        return tempDir.path;
      }
      return null;
    });
    assetStore = AssetStore(tempDir);
    pdfrxService = PdfrxDocumentService();
  });

  tearDownAll(() async {
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('exports mixed [PDF Portrait, Ruled Note, PDF Landscape] preserving MediaBox, orientation, Y-flip, and /Multiply blend mode', () async {
    final srcPdfBytes = await _createTopTealPdfBytes();
    final pdfAssetId = await assetStore.storePdfBytes(srcPdfBytes);
    final pngBytes = await _createTinyPngBytes();
    final imgAssetId = await assetStore.storeImageBytes(pngBytes, extension: 'png');

    final countingService = _CountingPdfService(pdfrxService);
    final exporter = FlattenedPdfExporter(
      assetStore: assetStore,
      pdfService: countingService,
    );

    final pages = <EditorPageState>[
      EditorPageState(
        pageId: 'p-pdf-1',
        sizePt: const PageSizePt(200, 300),
        template: PaperTemplate.blank,
        backgroundType: PageBackgroundType.pdf,
        pdfAssetId: pdfAssetId,
        pdfPageIndex: 1,
        contentRevision: 1,
        content: PageContent(
          strokes: <Stroke>[
            // Red stroke near TOP of page (Flutter y = 20pt).
            _ballpointLine('top-ink', 20, 20, 180, 20, colorArgb: 0xFFDC2626, width: 12),
            Stroke(
              id: 'hl-1',
              toolType: ToolType.highlighter,
              colorArgb: 0x80FACC15,
              baseWidthPt: 18,
              points: const <StrokePoint>[
                StrokePoint(x: 20, y: 200, pressure: 0.5, tilt: 0, orientation: 0, timestampMs: 1),
                StrokePoint(x: 100, y: 210, pressure: 0.5, tilt: 0, orientation: 0, timestampMs: 10),
                StrokePoint(x: 180, y: 200, pressure: 0.5, tilt: 0, orientation: 0, timestampMs: 20),
              ],
            ),
          ],
          shapes: const <ShapeElement>[
            ShapeElement(
              id: 'sh-rect',
              kind: ShapeKind.rectangle,
              colorArgb: 0xFF000000,
              strokeWidthPt: 2.0,
              isHighlighter: false,
              start: Offset(20, 240),
              end: Offset(80, 280),
            ),
            ShapeElement(
              id: 'sh-tri',
              kind: ShapeKind.triangle,
              colorArgb: 0x802DD4BF,
              strokeWidthPt: 6.0,
              isHighlighter: true,
              start: Offset(100, 240),
              end: Offset(160, 280),
            ),
          ],
          images: <ImageElement>[
            ImageElement(
              id: 'img-1',
              assetId: imgAssetId,
              x: 120,
              y: 100,
              widthPt: 40,
              heightPt: 40,
              rotationRad: 0.25,
            ),
            // Missing asset must be skipped gracefully without crashing.
            const ImageElement(
              id: 'img-missing',
              assetId: '00000000-0000-0000-0000-000000000000',
              x: 10,
              y: 10,
              widthPt: 20,
              heightPt: 20,
              rotationRad: 0.0,
            ),
          ],
        ),
      ),
      EditorPageState(
        pageId: 'p-note',
        sizePt: const PageSizePt(200, 300),
        template: PaperTemplate.ruled,
        contentRevision: 1,
        content: PageContent(
          strokes: <Stroke>[
            Stroke(
              id: 'fountain-1',
              toolType: ToolType.pen,
              penKind: PenKind.fountain,
              colorArgb: 0xFF1D4ED8,
              baseWidthPt: 5.0,
              points: const <StrokePoint>[
                StrokePoint(x: 20, y: 60, pressure: 0.3, tilt: 0, orientation: 0, timestampMs: 1),
                StrokePoint(x: 100, y: 80, pressure: 0.9, tilt: 0, orientation: 0, timestampMs: 20),
                StrokePoint(x: 180, y: 60, pressure: 0.4, tilt: 0, orientation: 0, timestampMs: 40),
              ],
            ),
            Stroke(
              id: 'fountain-dot',
              toolType: ToolType.pen,
              penKind: PenKind.fountain,
              colorArgb: 0xFF1C2B29,
              baseWidthPt: 6.0,
              points: const <StrokePoint>[
                StrokePoint(x: 50, y: 120, pressure: 0.8, tilt: 0, orientation: 0, timestampMs: 1),
              ],
            ),
          ],
          shapes: const <ShapeElement>[
            ShapeElement(
              id: 'sh-line',
              kind: ShapeKind.line,
              colorArgb: 0xFF1C2B29,
              strokeWidthPt: 2.0,
              isHighlighter: false,
              start: Offset(20, 160),
              end: Offset(180, 160),
            ),
            ShapeElement(
              id: 'sh-ellipse',
              kind: ShapeKind.ellipse,
              colorArgb: 0xFF1C2B29,
              strokeWidthPt: 2.0,
              isHighlighter: false,
              start: Offset(40, 180),
              end: Offset(140, 240),
            ),
          ],
        ),
      ),
      EditorPageState(
        pageId: 'p-pdf-2',
        sizePt: const PageSizePt(320, 180),
        template: PaperTemplate.blank,
        backgroundType: PageBackgroundType.pdf,
        pdfAssetId: pdfAssetId,
        pdfPageIndex: 2,
        contentRevision: 1,
        content: PageContent.empty(),
      ),
    ];

    final outBytes = await exporter.exportNotebook(
      _docWithPages(pages),
      options: const FlattenedPdfExportOptions(pdfBackgroundDpi: 144.0),
    );
    expect(ascii.decode(outBytes.sublist(0, 5)), '%PDF-');
    expect(latin1.decode(outBytes), contains('/BM/Multiply'));
    expect(countingService.handles.single.disposeCalls, 1);

    // Re-open with real PDFium and verify page count, MediaBox dimensions, and Y-flip orientation.
    final reOpened = await pdfrxService.openBytes(outBytes, sourceName: 'out.pdf');
    try {
      expect(reOpened.pageCount, 3);
      expect(reOpened.pages[0].widthPt, closeTo(200, 0.5));
      expect(reOpened.pages[0].heightPt, closeTo(300, 0.5));
      expect(reOpened.pages[1].widthPt, closeTo(200, 0.5));
      expect(reOpened.pages[1].heightPt, closeTo(300, 0.5));
      expect(reOpened.pages[2].widthPt, closeTo(320, 0.5));
      expect(reOpened.pages[2].heightPt, closeTo(180, 0.5));

      final rendered = await reOpened.renderPageBitmap(
        pageNumber: 1,
        widthPx: 200,
        heightPx: 300,
      );
      expect(rendered, isNotNull);

      int channel(int x, int y, int c) =>
          rendered!.rgbaBytes[(y * rendered.widthPx + x) * 4 + c];

      // Top red ink at Flutter y=20 (x=100) must appear near the TOP of rendered bitmap.
      expect(channel(100, 20, 0), greaterThan(180));
      expect(channel(100, 20, 1), lessThan(80));
      expect(channel(100, 20, 2), lessThan(80));

      // Top-half PDF background at (20, 80) must be teal (G & B >> R), not white!
      expect(channel(20, 80, 1), greaterThan(channel(20, 80, 0) + 60));
      expect(channel(20, 80, 2), greaterThan(channel(20, 80, 0) + 50));

      // Bottom-half PDF background at (180, 280) must stay near white.
      expect(channel(180, 280, 0), greaterThan(235));
      expect(channel(180, 280, 1), greaterThan(235));
      expect(channel(180, 280, 2), greaterThan(235));
    } finally {
      await reOpened.dispose();
    }
  });

  test('exports all 4 vector paper templates cleanly', () async {
    final exporter = FlattenedPdfExporter(
      assetStore: assetStore,
      pdfService: pdfrxService,
    );
    final pages = PaperTemplate.values
        .map(
          (t) => EditorPageState(
            pageId: 't-${t.name}',
            sizePt: PageSizePt.a5Portrait,
            template: t,
            content: PageContent.empty(),
            contentRevision: 0,
          ),
        )
        .toList(growable: false);

    final outBytes = await exporter.exportNotebook(_docWithPages(pages));
    final reOpened = await pdfrxService.openBytes(outBytes, sourceName: 'templates.pdf');
    try {
      expect(reOpened.pageCount, 4);
      for (final p in reOpened.pages) {
        expect(p.widthPt, closeTo(PageSizePt.a5Portrait.width, 0.5));
        expect(p.heightPt, closeTo(PageSizePt.a5Portrait.height, 0.5));
      }
    } finally {
      await reOpened.dispose();
    }
  });

  test('disposes PdfDocumentHandle in finally even when rendering throws', () async {
    final srcPdfBytes = await _createTopTealPdfBytes();
    final pdfAssetId = await assetStore.storePdfBytes(srcPdfBytes);
    final countingService = _CountingPdfService(pdfrxService, throwOnPage: 2);
    final exporter = FlattenedPdfExporter(
      assetStore: assetStore,
      pdfService: countingService,
    );

    final pages = <EditorPageState>[
      EditorPageState(
        pageId: 'p1',
        sizePt: const PageSizePt(200, 300),
        template: PaperTemplate.blank,
        backgroundType: PageBackgroundType.pdf,
        pdfAssetId: pdfAssetId,
        pdfPageIndex: 1,
        content: PageContent.empty(),
        contentRevision: 0,
      ),
      EditorPageState(
        pageId: 'p2',
        sizePt: const PageSizePt(320, 180),
        template: PaperTemplate.blank,
        backgroundType: PageBackgroundType.pdf,
        pdfAssetId: pdfAssetId,
        pdfPageIndex: 2,
        content: PageContent.empty(),
        contentRevision: 0,
      ),
    ];

    await expectLater(
      () => exporter.exportNotebook(_docWithPages(pages)),
      throwsA(isA<StateError>()),
    );
    expect(countingService.handles.single.disposeCalls, 1);
  });

  test('skips TextLayerRasterizer when textBoxes empty and invokes at 300 DPI for Thai+Emoji text', () async {
    var callCount = 0;
    double? capturedDpi;
    final exporter = FlattenedPdfExporter(
      assetStore: assetStore,
      pdfService: pdfrxService,
      textLayerRasterizer: ({
        required ui.Size pageSizePt,
        required List<TextElement> textBoxes,
        required double dpi,
      }) async {
        callCount++;
        capturedDpi = dpi;
        return defaultFlutterTextLayerRasterizer(
          pageSizePt: pageSizePt,
          textBoxes: textBoxes,
          dpi: dpi,
        );
      },
    );

    await exporter.exportNotebook(
      _docWithPages(<EditorPageState>[
        EditorPageState(
          pageId: 'empty-text',
          sizePt: const PageSizePt(200, 100),
          template: PaperTemplate.blank,
          content: PageContent.empty(),
          contentRevision: 0,
        ),
      ]),
    );
    expect(callCount, 0);

    final outWithText = await exporter.exportNotebook(
      _docWithPages(<EditorPageState>[
        EditorPageState(
          pageId: 'thai-text',
          sizePt: const PageSizePt(200, 100),
          template: PaperTemplate.blank,
          contentRevision: 0,
          content: PageContent(
            textBoxes: const <TextElement>[
              TextElement(
                id: 'tx-1',
                text: 'สวัสดีครับ ภาษาไทย 📚',
                x: 12,
                y: 12,
                widthPt: 176,
                fontSizePt: 14,
                colorArgb: 0xFF1C2B29,
                isBold: true,
                isItalic: false,
                textAlign: 'left',
              ),
            ],
          ),
        ),
      ]),
    );
    expect(callCount, 1);
    expect(capturedDpi, 300.0);
    expect(ascii.decode(outWithText.sublist(0, 5)), '%PDF-');
  });

  test('defaultFlutterTextLayerRasterizer outputs straight (unpremultiplied) RGBA', () async {
    final bitmap = await defaultFlutterTextLayerRasterizer(
      pageSizePt: const ui.Size(120, 60),
      textBoxes: const <TextElement>[
        TextElement(
          id: 'tx-alpha',
          text: 'สวัสดี A',
          x: 8,
          y: 8,
          widthPt: 104,
          fontSizePt: 24,
          colorArgb: 0x80FF0000,
          isBold: true,
          isItalic: false,
          textAlign: 'left',
        ),
      ],
      dpi: 144.0,
    );

    expect(bitmap, isNotNull);
    final bytes = bitmap!.rgbaBytes;
    var foundTranslucent = false;
    for (var i = 0; i + 3 < bytes.length; i += 4) {
      final a = bytes[i + 3];
      if (a > 0 && a < 200) {
        final r = bytes[i];
        foundTranslucent = true;
        expect(
          r,
          greaterThan(a),
          reason: 'Expected straight RGBA (r > a) for translucent pure red text, got r=$r a=$a.',
        );
        expect(r, greaterThanOrEqualTo(240));
      }
    }
    expect(foundTranslucent, isTrue);
  });

  test('throws InvalidPdfException when source PDF asset file is missing', () async {
    final exporter = FlattenedPdfExporter(
      assetStore: assetStore,
      pdfService: pdfrxService,
    );
    const missingAssetId =
        '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';

    await expectLater(
      () => exporter.exportNotebook(
        _docWithPages(<EditorPageState>[
          EditorPageState(
            pageId: 'pdf-missing',
            sizePt: const PageSizePt(200, 300),
            template: PaperTemplate.blank,
            backgroundType: PageBackgroundType.pdf,
            pdfAssetId: missingAssetId,
            pdfPageIndex: 1,
            content: PageContent.empty(),
            contentRevision: 0,
          ),
        ]),
      ),
      throwsA(isA<InvalidPdfException>()),
    );
  });
}
