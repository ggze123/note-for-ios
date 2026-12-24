import 'dart:convert';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:noteeiei/core/geometry/page_coordinate_transform.dart';
import 'package:noteeiei/core/models/page_elements.dart';

void main() {
  group('PageSizePt & PageCoordinateTransform', () {
    test('defines standard PDF-point page sizes and value equality', () {
      expect(PageSizePt.a4Portrait.width, 595.28);
      expect(PageSizePt.a4Portrait.height, 841.89);
      expect(PageSizePt.a4Landscape.width, 841.89);
      expect(PageSizePt.a4Landscape.height, 595.28);
      expect(PageSizePt.letterPortrait.width, 612.0);
      expect(PageSizePt.letterPortrait.height, 792.0);

      expect(PageSizePt.a4Portrait.toSize, const Size(595.28, 841.89));
      expect(
        const PageSizePt(595.28, 841.89),
        equals(PageSizePt.a4Portrait),
      );
      expect(
        const PageSizePt(595.28, 841.89).hashCode,
        equals(PageSizePt.a4Portrait.hashCode),
      );
      expect(
        PageSizePt.a4Portrait,
        isNot(equals(PageSizePt.a4Landscape)),
      );
    });

    test('screenToPage and pageToScreen round-trip at multiple scales', () {
      const origin = Offset(124.75, 68.5);
      const testPoints = <Offset>[
        Offset(0, 0),
        Offset(145.3, 312.85),
        Offset(595.28, 841.89),
      ];

      for (final scale in <double>[0.5, 1.0, 5.0]) {
        final transform = PageCoordinateTransform(
          pageSize: PageSizePt.a4Portrait,
          scale: scale,
          pageOriginPx: origin,
        );

        for (final pagePt in testPoints) {
          final screenPt = transform.pageToScreen(pagePt);
          expect(screenPt.dx, closeTo(origin.dx + pagePt.dx * scale, 1e-6));
          expect(screenPt.dy, closeTo(origin.dy + pagePt.dy * scale, 1e-6));

          final roundTripped = transform.screenToPage(screenPt);
          expect(roundTripped.dx, closeTo(pagePt.dx, 1e-6));
          expect(roundTripped.dy, closeTo(pagePt.dy, 1e-6));
        }
      }
    });

    test('pageRectToScreen transforms origin and dimensions accurately', () {
      const transform = PageCoordinateTransform(
        pageSize: PageSizePt.a4Portrait,
        scale: 2.5,
        pageOriginPx: Offset(40.0, 20.0),
      );

      final screenRect = transform.pageRectToScreen(
        const Rect.fromLTWH(10.0, 15.0, 100.0, 50.0),
      );

      expect(screenRect.left, closeTo(65.0, 1e-6));
      expect(screenRect.top, closeTo(57.5, 1e-6));
      expect(screenRect.width, closeTo(250.0, 1e-6));
      expect(screenRect.height, closeTo(125.0, 1e-6));
    });

    test('isInsidePage checks inclusive page bounds', () {
      const transform = PageCoordinateTransform(
        pageSize: PageSizePt.a4Portrait,
        scale: 1.0,
      );

      expect(transform.isInsidePage(const Offset(0, 0)), isTrue);
      expect(transform.isInsidePage(const Offset(595.28, 841.89)), isTrue);
      expect(transform.isInsidePage(const Offset(-0.1, 10)), isFalse);
      expect(transform.isInsidePage(const Offset(595.3, 10)), isFalse);
      expect(transform.isInsidePage(const Offset(10, -0.1)), isFalse);
      expect(transform.isInsidePage(const Offset(10, 841.9)), isFalse);
    });
  });

  group('Page element models & PageContent', () {
    test('Stroke.boundingBox returns Rect.zero for empty and padded min/max otherwise', () {
      final emptyStroke = Stroke(
        id: 's-empty',
        toolType: ToolType.pen,
        penKind: PenKind.fountain,
        colorArgb: 0xFF112233,
        baseWidthPt: 4.0,
        points: const [],
      );
      expect(emptyStroke.boundingBox, Rect.zero);

      final multiPointStroke = Stroke(
        id: 's-1',
        toolType: ToolType.pen,
        penKind: PenKind.ballpoint,
        colorArgb: 0xFF000000,
        baseWidthPt: 4.0,
        points: const [
          StrokePoint(
            x: 100.0,
            y: 200.0,
            pressure: 0.5,
            tilt: 0.2,
            orientation: 1.1,
            timestampMs: 1000,
          ),
          StrokePoint(
            x: 50.0,
            y: 260.0,
            pressure: 0.8,
            tilt: 0.3,
            orientation: 1.2,
            timestampMs: 1016,
          ),
          StrokePoint(
            x: 140.0,
            y: 180.0,
            pressure: 0.6,
            tilt: 0.1,
            orientation: 1.0,
            timestampMs: 1032,
          ),
        ],
      );

      expect(
        multiPointStroke.boundingBox,
        const Rect.fromLTRB(48.0, 178.0, 142.0, 262.0),
      );
    });

    test('ShapeElement.boundingBox handles inverted coordinates and pads by half stroke', () {
      const shape = ShapeElement(
        id: 'shape-inv',
        kind: ShapeKind.rectangle,
        colorArgb: 0xFF336699,
        strokeWidthPt: 6.0,
        isHighlighter: false,
        start: Offset(200.0, 300.0),
        end: Offset(100.0, 150.0),
      );

      expect(
        shape.boundingBox,
        const Rect.fromLTRB(97.0, 147.0, 203.0, 303.0),
      );
    });

    test('PageContent emits schemaVersion 1 and round-trips all elements via JSON', () {
      const point1 = StrokePoint(
        x: 12.5,
        y: 34.25,
        pressure: 0.72,
        tilt: 0.41,
        orientation: -1.57,
        timestampMs: 1700000000123,
      );
      const point2 = StrokePoint(
        x: 48.0,
        y: 96.5,
        pressure: 0.91,
        tilt: 0.18,
        orientation: 0.78,
        timestampMs: 1700000000140,
      );
      expect(point1.offset, const Offset(12.5, 34.25));

      final stroke = Stroke(
        id: 'stroke-1',
        toolType: ToolType.pen,
        penKind: PenKind.fountain,
        colorArgb: 0xFF1A2B3C,
        baseWidthPt: 2.5,
        points: const [point1, point2],
      );
      final highlighterStroke = Stroke(
        id: 'stroke-2',
        toolType: ToolType.highlighter,
        penKind: null,
        colorArgb: 0x66FFEE00,
        baseWidthPt: 14.0,
        points: const [point1],
      );
      const shape = ShapeElement(
        id: 'shape-1',
        kind: ShapeKind.ellipse,
        colorArgb: 0xFFD93025,
        strokeWidthPt: 3.0,
        isHighlighter: true,
        start: Offset(80.0, 120.0),
        end: Offset(240.0, 260.0),
      );
      const textElement = TextElement(
        id: 'text-1',
        text: 'สวัสดีครับ ข้อความทดสอบ',
        x: 72.0,
        y: 144.0,
        widthPt: 320.0,
        fontSizePt: 16.0,
        colorArgb: 0xFF202124,
        isBold: true,
        isItalic: false,
        textAlign: 'left',
      );
      const imageElement = ImageElement(
        id: 'img-1',
        assetId: 'asset-uuid-123',
        x: 150.0,
        y: 400.0,
        widthPt: 240.0,
        heightPt: 180.0,
        rotationRad: 0.25,
      );

      final content = PageContent(
        strokes: [stroke, highlighterStroke],
        shapes: const [shape],
        textBoxes: const [textElement],
        images: const [imageElement],
      );

      final rawJson = content.toJson();
      expect(rawJson['schemaVersion'], 1);

      final decodedJson =
          jsonDecode(jsonEncode(rawJson)) as Map<String, dynamic>;
      final decoded = PageContent.fromJson(decodedJson);

      expect(decoded.schemaVersion, PageContent.currentSchemaVersion);
      expect(decoded, equals(content));

      // Verify exact field equality on round-tripped elements.
      expect(decoded.strokes.length, 2);
      expect(decoded.strokes[0].id, stroke.id);
      expect(decoded.strokes[0].toolType, stroke.toolType);
      expect(decoded.strokes[0].penKind, stroke.penKind);
      expect(decoded.strokes[0].colorArgb, stroke.colorArgb);
      expect(decoded.strokes[0].baseWidthPt, stroke.baseWidthPt);
      expect(decoded.strokes[0].points, equals(stroke.points));
      expect(decoded.strokes[0].points[0].pressure, point1.pressure);
      expect(decoded.strokes[0].points[0].tilt, point1.tilt);
      expect(decoded.strokes[0].points[0].orientation, point1.orientation);
      expect(decoded.strokes[0].points[0].timestampMs, point1.timestampMs);
      expect(decoded.strokes[1].penKind, isNull);

      expect(decoded.shapes.single, equals(shape));
      expect(decoded.textBoxes.single, equals(textElement));
      expect(decoded.textBoxes.single.text, 'สวัสดีครับ ข้อความทดสอบ');
      expect(decoded.images.single, equals(imageElement));
    });

    test('PageContent and Stroke expose unmodifiable lists', () {
      final stroke = Stroke(
        id: 's-unmod',
        toolType: ToolType.pen,
        penKind: PenKind.ballpoint,
        colorArgb: 0xFF000000,
        baseWidthPt: 1.5,
        points: const [
          StrokePoint(
            x: 1,
            y: 2,
            pressure: 0.5,
            tilt: 0,
            orientation: 0,
            timestampMs: 1,
          ),
        ],
      );
      final content = PageContent.empty().copyWith(strokes: [stroke]);

      expect(
        () => stroke.points.add(
          const StrokePoint(
            x: 3,
            y: 4,
            pressure: 0.5,
            tilt: 0,
            orientation: 0,
            timestampMs: 2,
          ),
        ),
        throwsUnsupportedError,
      );
      expect(() => content.strokes.add(stroke), throwsUnsupportedError);
      expect(
        () => content.shapes.add(
          const ShapeElement(
            id: 'sh',
            kind: ShapeKind.line,
            colorArgb: 0xFF000000,
            strokeWidthPt: 1.0,
            isHighlighter: false,
            start: Offset.zero,
            end: Offset(10, 10),
          ),
        ),
        throwsUnsupportedError,
      );
      expect(
        () => content.textBoxes.add(
          const TextElement(
            id: 'tx',
            text: 'hi',
            x: 0,
            y: 0,
            widthPt: 50,
            fontSizePt: 12,
            colorArgb: 0xFF000000,
            isBold: false,
            isItalic: false,
            textAlign: 'left',
          ),
        ),
        throwsUnsupportedError,
      );
      expect(
        () => content.images.add(
          const ImageElement(
            id: 'im',
            assetId: 'as',
            x: 0,
            y: 0,
            widthPt: 10,
            heightPt: 10,
            rotationRad: 0,
          ),
        ),
        throwsUnsupportedError,
      );
    });

    test('copyWith works on Stroke, PageContent, and EditorPageState', () {
      final stroke = Stroke(
        id: 's-1',
        toolType: ToolType.pen,
        penKind: PenKind.fountain,
        colorArgb: 0xFF000000,
        baseWidthPt: 2.0,
        points: const [],
      );
      final updatedStroke = stroke.copyWith(
        toolType: ToolType.highlighter,
        penKind: null,
        baseWidthPt: 12.0,
      );
      expect(updatedStroke.toolType, ToolType.highlighter);
      expect(updatedStroke.penKind, isNull);
      expect(updatedStroke.baseWidthPt, 12.0);
      expect(updatedStroke.id, 's-1');

      final pageState = EditorPageState(
        pageId: 'page-1',
        sizePt: PageSizePt.a4Portrait,
        template: PaperTemplate.ruled,
        content: PageContent.empty(),
        contentRevision: 0,
      );
      final nextState = pageState.copyWith(
        template: PaperTemplate.dotted,
        contentRevision: 1,
      );
      expect(nextState.pageId, 'page-1');
      expect(nextState.sizePt, PageSizePt.a4Portrait);
      expect(nextState.template, PaperTemplate.dotted);
      expect(nextState.contentRevision, 1);
      expect(nextState.backgroundType, PageBackgroundType.template);
      expect(nextState.pdfAssetId, isNull);
      expect(nextState.pdfPageIndex, isNull);
      expect(nextState.isPdfPage, isFalse);
    });

    test('EditorPageState supports PDF metadata, isPdfPage guard, equality, and clearing', () {
      final pdfPage = EditorPageState(
        pageId: 'pdf-page-1',
        sizePt: PageSizePt.a4Landscape,
        template: PaperTemplate.blank,
        content: PageContent.empty(),
        contentRevision: 2,
        backgroundType: PageBackgroundType.pdf,
        pdfAssetId: 'a' * 64,
        pdfPageIndex: 1,
      );
      expect(pdfPage.isPdfPage, isTrue);

      final samePdfPage = EditorPageState(
        pageId: 'pdf-page-1',
        sizePt: PageSizePt.a4Landscape,
        template: PaperTemplate.blank,
        content: PageContent.empty(),
        contentRevision: 2,
        backgroundType: PageBackgroundType.pdf,
        pdfAssetId: 'a' * 64,
        pdfPageIndex: 1,
      );
      expect(pdfPage, equals(samePdfPage));
      expect(pdfPage.hashCode, equals(samePdfPage.hashCode));

      final invalidIndexPage = pdfPage.copyWith(pdfPageIndex: 0);
      expect(invalidIndexPage.isPdfPage, isFalse);
      expect(invalidIndexPage, isNot(equals(pdfPage)));

      final clearedToTemplate = pdfPage.copyWith(
        backgroundType: PageBackgroundType.template,
        pdfAssetId: null,
        pdfPageIndex: null,
      );
      expect(clearedToTemplate.isPdfPage, isFalse);
      expect(clearedToTemplate.pdfAssetId, isNull);
      expect(clearedToTemplate.pdfPageIndex, isNull);
    });
  });
}
