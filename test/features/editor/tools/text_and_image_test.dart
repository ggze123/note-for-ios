import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noteeiei/core/geometry/page_coordinate_transform.dart';
import 'package:noteeiei/core/models/page_elements.dart';
import 'package:noteeiei/core/storage/asset_store.dart';
import 'package:noteeiei/features/editor/pdf/flattened_pdf_exporter.dart';
import 'package:noteeiei/features/editor/pdf/pdf_document_service.dart';
import 'package:noteeiei/features/editor/state/editor_controller.dart';
import 'package:noteeiei/features/editor/tools/image_import_service.dart';
import 'package:noteeiei/features/editor/tools/text_box_renderer.dart';
import 'package:noteeiei/features/library/models/library_models.dart';

Future<Uint8List> _makeTestPng(int width, int height, Color color) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(
    Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    Paint()..color = color,
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  try {
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    return byteData!.buffer.asUint8List();
  } finally {
    image.dispose();
    picture.dispose();
  }
}

class _NoopPdfService implements PdfDocumentService {
  @override
  Future<PdfDocumentHandle> openBytes(
    Uint8List bytes, {
    required String sourceName,
  }) =>
      throw UnimplementedError();

  @override
  Future<PdfDocumentHandle> openFile(File file) => throw UnimplementedError();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('TextBoxRenderer & EditorController TextBox flow', () {
    test('measures and paints Thai tone marks and Emoji cleanly', () {
      const box = TextElement(
        id: 't1',
        text: 'ก๊ำ น้ำใจ ผู้ใหญ่ 📝✨',
        x: 40,
        y: 60,
        widthPt: 200,
        fontSizePt: 20,
        colorArgb: 0xFF1C2B29,
        isBold: true,
        isItalic: false,
        textAlign: 'center',
      );
      final bounds = TextBoxRenderer.measureBounds(box);
      expect(bounds.left, 40);
      expect(bounds.top, 60);
      expect(bounds.width, 200);
      expect(bounds.height, greaterThan(20));

      final recorder = ui.PictureRecorder();
      TextBoxRenderer.paint(ui.Canvas(recorder), box);
      recorder.endRecording().dispose();
    });

    test('create, discard blank, edit, style, commit, undo/redo, and delete', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final controller = container.read(editorControllerProvider.notifier);
      final pageId = container.read(editorControllerProvider).pages.first.pageId;

      // Blank new box is discarded without pushing Undo.
      controller.startOrCreateTextBox(
        pageId: pageId,
        pagePointPt: const Offset(50, 50),
      );
      controller.updateEditingTextBox(
        container.read(editorControllerProvider).editingTextBox!.copyWith(
              text: '   ',
            ),
      );
      controller.commitEditingTextBox();
      expect(
        container.read(editorControllerProvider).pages.first.content.textBoxes,
        isEmpty,
      );
      expect(container.read(editorControllerProvider).canUndo, isFalse);

      // Valid Thai/Emoji text box commits as 1 undo entry.
      controller.startOrCreateTextBox(
        pageId: pageId,
        pagePointPt: const Offset(80, 100),
      );
      final created = container.read(editorControllerProvider).editingTextBox!;
      controller.updateEditingTextBox(
        created.copyWith(
          text: 'เลคเชอร์บทที่ 4 📚',
          fontSizePt: 22.0,
          isBold: true,
          isItalic: true,
          textAlign: 'right',
        ),
      );
      controller.commitEditingTextBox();

      final boxes =
          container.read(editorControllerProvider).pages.first.content.textBoxes;
      expect(boxes, hasLength(1));
      expect(boxes.first.text, 'เลคเชอร์บทที่ 4 📚');
      expect(boxes.first.fontSizePt, 22.0);
      expect(boxes.first.isBold, isTrue);
      expect(boxes.first.isItalic, isTrue);
      expect(boxes.first.textAlign, 'right');

      controller.undo();
      expect(
        container.read(editorControllerProvider).pages.first.content.textBoxes,
        isEmpty,
      );
      controller.redo();
      expect(
        container.read(editorControllerProvider).pages.first.content.textBoxes,
        hasLength(1),
      );

      // Reopen existing box and delete it.
      controller.startOrCreateTextBox(
        pageId: pageId,
        pagePointPt: const Offset(100, 112),
      );
      expect(
        container.read(editorControllerProvider).editingTextBox?.id,
        boxes.first.id,
      );
      controller.deleteEditingTextBox();
      expect(
        container.read(editorControllerProvider).pages.first.content.textBoxes,
        isEmpty,
      );
    });
  });

  group('ImageImportService & FlattenedPdfExporter M4 elements', () {
    late Directory tempDir;
    late AssetStore assetStore;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('noteeiei_m4_img_');
      assetStore = AssetStore(tempDir);
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('imports valid PNG with SHA-256 deduplication and rejects corrupt bytes', () async {
      final pngBytes = await _makeTestPng(160, 80, const Color(0xFF0D9488));
      const service = ImageImportService();

      final first = await service.importImage(
        picked: PickedImageFile(bytes: pngBytes, fileName: 'diagram.png'),
        assetStore: assetStore,
      );
      final second = await service.importImage(
        picked: PickedImageFile(bytes: pngBytes, fileName: 'copy.png'),
        assetStore: assetStore,
      );
      expect(first.assetId, second.assetId);
      expect(first.widthPx, 160);
      expect(first.heightPx, 80);

      final placement = ImageImportService.computeInitialPlacement(
        pageSizePt: PageSizePt.a4Portrait.toSize,
        widthPx: first.widthPx,
        heightPx: first.heightPx,
      );
      expect(placement.width / placement.height, closeTo(2.0, 1e-4));
      expect(placement.width, lessThanOrEqualTo(PageSizePt.a4Portrait.width * 0.45 + 1e-4));

      await expectLater(
        () => service.importImage(
          picked: PickedImageFile(
            bytes: Uint8List.fromList(<int>[1, 2, 3, 4]),
            fileName: 'bad.png',
          ),
          assetStore: assetStore,
        ),
        throwsA(isA<InvalidImageException>()),
      );
    });

    test('exports page with shape, Thai/Emoji text box, and rotated image to PDF bytes', () async {
      final pngBytes = await _makeTestPng(64, 48, const Color(0xFFC2410C));
      final assetId = await assetStore.storeImageBytes(pngBytes, extension: 'png');

      final nowMs = DateTime.utc(2026, 12, 24).millisecondsSinceEpoch;
      final doc = NotebookDocument(
        notebook: NotebookSummary(
          id: 'nb-m4',
          title: 'M4 Export Test',
          coverStyle: '#0D9488',
          defaultPaperTemplate: PaperTemplate.ruled,
          defaultPageWidthPt: PageSizePt.a4Portrait.width,
          defaultPageHeightPt: PageSizePt.a4Portrait.height,
          pageCount: 1,
          hasPdfPages: false,
          createdAt: nowMs,
          updatedAt: nowMs,
          syncVersion: 0,
        ),
        pageMetadata: <PageMetadata>[
          PageMetadata(
            id: 'p1',
            notebookId: 'nb-m4',
            sortOrder: 0,
            sizePt: PageSizePt.a4Portrait,
            backgroundType: 'template',
            templateType: PaperTemplate.ruled,
            createdAt: nowMs,
            updatedAt: nowMs,
            syncVersion: 0,
          ),
        ],
        pages: <EditorPageState>[
          EditorPageState(
            pageId: 'p1',
            sizePt: PageSizePt.a4Portrait,
            template: PaperTemplate.ruled,
            contentRevision: 1,
            content: PageContent(
              shapes: const <ShapeElement>[
                ShapeElement(
                  id: 'sh1',
                  kind: ShapeKind.triangle,
                  colorArgb: 0xFF0D9488,
                  strokeWidthPt: 3.0,
                  isHighlighter: false,
                  start: Offset(40, 40),
                  end: Offset(180, 160),
                ),
              ],
              images: <ImageElement>[
                ImageElement(
                  id: 'img1',
                  assetId: assetId,
                  x: 200,
                  y: 200,
                  widthPt: 120,
                  heightPt: 90,
                  rotationRad: math.pi / 6,
                ),
              ],
              textBoxes: const <TextElement>[
                TextElement(
                  id: 'txt1',
                  text: 'ทดสอบภาษาไทย ก๊ำ ✨',
                  x: 80,
                  y: 360,
                  widthPt: 260,
                  fontSizePt: 20,
                  colorArgb: 0xFF1C2B29,
                  isBold: true,
                  isItalic: false,
                  textAlign: 'left',
                ),
              ],
            ),
          ),
        ],
      );

      final exporter = FlattenedPdfExporter(
        assetStore: assetStore,
        pdfService: _NoopPdfService(),
      );
      final pdfBytes = await exporter.exportNotebook(doc);
      expect(pdfBytes.length, greaterThan(200));
      expect(String.fromCharCodes(pdfBytes.take(4)), '%PDF');
    });
  });
}
