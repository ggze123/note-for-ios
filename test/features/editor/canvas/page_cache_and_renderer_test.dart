import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:noteeiei/core/geometry/page_coordinate_transform.dart';
import 'package:noteeiei/core/models/page_elements.dart';
import 'package:noteeiei/features/editor/canvas/active_stroke_painter.dart';
import 'package:noteeiei/features/editor/canvas/committed_page_cache.dart';
import 'package:noteeiei/features/editor/canvas/template_paper_painter.dart';

StrokePoint _pt(double x, double y, {double pressure = 0.7, int t = 0}) {
  return StrokePoint(
    x: x,
    y: y,
    pressure: pressure,
    tilt: 0.0,
    orientation: 0.0,
    timestampMs: t,
  );
}

class _Pixel {
  const _Pixel(this.r, this.g, this.b, this.a);

  final int r;
  final int g;
  final int b;
  final int a;

  double get luminance => 0.2126 * r + 0.7152 * g + 0.0722 * b;

  @override
  String toString() => 'RGBA($r, $g, $b, $a)';
}

Future<({int width, int height, ByteData bytes})> _readPixels(
  ui.Image image,
) async {
  final byteData = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  expect(byteData, isNotNull);
  return (width: image.width, height: image.height, bytes: byteData!);
}

_Pixel _pixelAt(ByteData bytes, int width, int x, int y) {
  final offset = (y * width + x) * 4;
  return _Pixel(
    bytes.getUint8(offset),
    bytes.getUint8(offset + 1),
    bytes.getUint8(offset + 2),
    bytes.getUint8(offset + 3),
  );
}

int _countDistinctColors(ByteData bytes, int width, int height) {
  final colors = <int>{};
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final o = (y * width + x) * 4;
      final packed = (bytes.getUint8(o) << 24) |
          (bytes.getUint8(o + 1) << 16) |
          (bytes.getUint8(o + 2) << 8) |
          bytes.getUint8(o + 3);
      colors.add(packed);
    }
  }
  return colors.length;
}

Future<ui.Image> _createDummyImage() async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawColor(const ui.Color(0xFFFFFEFA), ui.BlendMode.src);
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(1, 1);
  } finally {
    picture.dispose();
  }
}

void main() {
  group('TemplatePaperRenderer and CommittedPageRenderer', () {
    test('renders all v1 templates with expected A4 pixel dimensions',
        () async {
      const pixelRatio = 0.25;
      final expectedWidth = (PageSizePt.a4Portrait.width * pixelRatio).ceil();
      final expectedHeight = (PageSizePt.a4Portrait.height * pixelRatio).ceil();
      final distinctCounts = <PaperTemplate, int>{};

      for (final template in PaperTemplate.values) {
        final page = EditorPageState(
          pageId: 'page-${template.name}',
          sizePt: PageSizePt.a4Portrait,
          template: template,
          content: PageContent.empty(),
          contentRevision: 1,
        );

        final image = await CommittedPageRenderer.rasterize(
          page,
          pixelRatio: pixelRatio,
        );
        try {
          expect(image.width, expectedWidth);
          expect(image.height, expectedHeight);

          final data = await _readPixels(image);
          distinctCounts[template] =
              _countDistinctColors(data.bytes, data.width, data.height);

          if (template == PaperTemplate.blank) {
            expect(distinctCounts[template], 1);
            final corner = _pixelAt(data.bytes, data.width, 0, 0);
            expect(corner.r, 0xFF);
            expect(corner.g, 0xFE);
            expect(corner.b, 0xFA);
            expect(corner.a, 0xFF);
          } else {
            expect(
              distinctCounts[template]!,
              greaterThan(1),
              reason: '${template.name} should render non-uniform pixels',
            );
          }
        } finally {
          image.dispose();
        }
      }
    });

    test('renders distinct geometry for ruled, grid, and dotted templates',
        () async {
      const size = PageSizePt(120, 120);

      Future<({int width, int height, ByteData bytes})> renderTemplate(
        PaperTemplate template,
      ) async {
        final image = await CommittedPageRenderer.rasterize(
          EditorPageState(
            pageId: template.name,
            sizePt: size,
            template: template,
            content: PageContent.empty(),
            contentRevision: 1,
          ),
          pixelRatio: 1.0,
        );
        try {
          return await _readPixels(image);
        } finally {
          image.dispose();
        }
      }

      final ruled = await renderTemplate(PaperTemplate.ruled);
      final grid = await renderTemplate(PaperTemplate.grid);
      final dotted = await renderTemplate(PaperTemplate.dotted);

      // Ruled has left margin line at x=56 and horizontal line at y=48 (not y=20).
      expect(_pixelAt(ruled.bytes, ruled.width, 56, 80).luminance,
          lessThan(_pixelAt(ruled.bytes, ruled.width, 80, 80).luminance));
      expect(_pixelAt(ruled.bytes, ruled.width, 30, 48).luminance,
          lessThan(_pixelAt(ruled.bytes, ruled.width, 30, 60).luminance));

      // Grid has horizontal & vertical lines every 20 pt, so (20, 30) is darker than (30, 30).
      expect(_pixelAt(grid.bytes, grid.width, 20, 30).luminance,
          lessThan(_pixelAt(grid.bytes, grid.width, 30, 30).luminance));
      expect(_pixelAt(grid.bytes, grid.width, 30, 20).luminance,
          lessThan(_pixelAt(grid.bytes, grid.width, 30, 30).luminance));

      // Dotted marks (20, 20) while leaving (20, 30) and (30, 20) as paper base.
      expect(_pixelAt(dotted.bytes, dotted.width, 20, 20).luminance,
          lessThan(_pixelAt(dotted.bytes, dotted.width, 30, 30).luminance));
      expect(_pixelAt(dotted.bytes, dotted.width, 20, 30).r, 0xFF);
      expect(_pixelAt(dotted.bytes, dotted.width, 20, 30).b, 0xFA);
      expect(_pixelAt(dotted.bytes, dotted.width, 30, 20).r, 0xFF);
      expect(_pixelAt(dotted.bytes, dotted.width, 30, 20).b, 0xFA);
    });

    test('highlighter uses multiply layer beneath crisp opaque ink strokes',
        () async {
      final page = EditorPageState(
        pageId: 'multiply-test',
        sizePt: const PageSizePt(240, 240),
        template: PaperTemplate.ruled,
        contentRevision: 1,
        content: PageContent(
          strokes: <Stroke>[
            Stroke(
              id: 'pen-dark',
              toolType: ToolType.pen,
              penKind: PenKind.ballpoint,
              colorArgb: 0xFF0F172A,
              baseWidthPt: 6.0,
              points: <StrokePoint>[_pt(40, 108, t: 0), _pt(200, 108, t: 16)],
            ),
            Stroke(
              id: 'hl-yellow',
              toolType: ToolType.highlighter,
              colorArgb: 0x80FDE047,
              baseWidthPt: 20.0,
              points: <StrokePoint>[_pt(120, 60, t: 0), _pt(120, 180, t: 16)],
            ),
          ],
        ),
      );

      final image = await CommittedPageRenderer.rasterize(
        page,
        pixelRatio: 1.0,
      );
      try {
        final data = await _readPixels(image);
        final paper = _pixelAt(data.bytes, data.width, 20, 60);
        final hlOnPaper = _pixelAt(data.bytes, data.width, 120, 84);
        final hlOnRuledLine = _pixelAt(data.bytes, data.width, 120, 120);
        final penOverHl = _pixelAt(data.bytes, data.width, 120, 108);
        final penAlone = _pixelAt(data.bytes, data.width, 60, 108);

        // Highlighter tints white paper yellow.
        expect(hlOnPaper.r, greaterThan(240));
        expect(hlOnPaper.g, greaterThan(220));
        expect(hlOnPaper.b, lessThan(paper.b - 50));

        // Multiply over ruled line is darker than highlighter over plain paper.
        expect(hlOnRuledLine.luminance, lessThan(hlOnPaper.luminance));

        // Opaque pen ink stays sharp and untouched on top of highlighter.
        expect(penOverHl.r, closeTo(0x0F, 1));
        expect(penOverHl.g, closeTo(0x17, 1));
        expect(penOverHl.b, closeTo(0x2A, 1));
        expect(penOverHl.r, penAlone.r);
        expect(penOverHl.g, penAlone.g);
        expect(penOverHl.b, penAlone.b);
      } finally {
        image.dispose();
      }
    });

    test('opaque highlighter color is softened so ruled lines remain visible',
        () async {
      final page = EditorPageState(
        pageId: 'hl-opaque-alpha',
        sizePt: const PageSizePt(200, 200),
        template: PaperTemplate.ruled,
        contentRevision: 1,
        content: PageContent(
          strokes: <Stroke>[
            Stroke(
              id: 'hl-solid',
              toolType: ToolType.highlighter,
              colorArgb: 0xFFFDE047,
              baseWidthPt: 20.0,
              points: <StrokePoint>[_pt(100, 60), _pt(100, 160)],
            ),
          ],
        ),
      );

      final image = await CommittedPageRenderer.rasterize(
        page,
        pixelRatio: 1.0,
      );
      try {
        final data = await _readPixels(image);
        final hlOnPaper = _pixelAt(data.bytes, data.width, 100, 84);
        final hlOnRule = _pixelAt(data.bytes, data.width, 100, 120);
        // Should be semi-transparent (~0.45 opacity), not solid #FDE047 (b=71).
        expect(hlOnPaper.b, greaterThan(140));
        expect(hlOnPaper.b, lessThan(220));
        expect(hlOnRule.luminance, lessThan(hlOnPaper.luminance));
      } finally {
        image.dispose();
      }
    });

    test('renders upright isosceles triangle matching normalized start-end rect',
        () async {
      // Reversed drag (end < start) must still render apex at (center.dx, top).
      final page = EditorPageState(
        pageId: 'triangle-test',
        sizePt: const PageSizePt(120, 120),
        template: PaperTemplate.blank,
        contentRevision: 1,
        content: PageContent(
          shapes: const <ShapeElement>[
            ShapeElement(
              id: 'tri-1',
              kind: ShapeKind.triangle,
              colorArgb: 0xFF0F172A,
              strokeWidthPt: 4.0,
              isHighlighter: false,
              start: Offset(100, 100),
              end: Offset(20, 20),
            ),
          ],
        ),
      );

      final image = await CommittedPageRenderer.rasterize(
        page,
        pixelRatio: 1.0,
      );
      try {
        final data = await _readPixels(image);
        // Apex at (60, 20) and base corners (20, 100), (100, 100) are inked.
        expect(_pixelAt(data.bytes, data.width, 60, 20).r, lessThan(40));
        expect(_pixelAt(data.bytes, data.width, 20, 100).r, lessThan(40));
        expect(_pixelAt(data.bytes, data.width, 100, 100).r, lessThan(40));
        // Top-left & top-right corners of bounding rect are NOT inked (unlike a rect).
        expect(_pixelAt(data.bytes, data.width, 20, 20).r, 0xFF);
        expect(_pixelAt(data.bytes, data.width, 100, 20).r, 0xFF);
      } finally {
        image.dispose();
      }
    });

    test('renders fountain strokes and highlighter shapes in proper layers',
        () async {
      final page = EditorPageState(
        pageId: 'fountain-and-shape',
        sizePt: const PageSizePt(200, 200),
        template: PaperTemplate.blank,
        contentRevision: 1,
        content: PageContent(
          strokes: <Stroke>[
            Stroke(
              id: 'fountain-1',
              toolType: ToolType.pen,
              penKind: PenKind.fountain,
              colorArgb: 0xFF0F172A,
              baseWidthPt: 8.0,
              points: <StrokePoint>[
                _pt(30, 100, pressure: 0.4, t: 0),
                _pt(100, 100, pressure: 1.0, t: 16),
                _pt(170, 100, pressure: 0.4, t: 32),
              ],
            ),
          ],
          shapes: const <ShapeElement>[
            ShapeElement(
              id: 'hl-rect',
              kind: ShapeKind.rectangle,
              colorArgb: 0x80FDE047,
              strokeWidthPt: 16.0,
              isHighlighter: true,
              start: Offset(80, 60),
              end: Offset(120, 140),
            ),
          ],
        ),
      );

      final image = await CommittedPageRenderer.rasterize(
        page,
        pixelRatio: 1.0,
      );
      try {
        final data = await _readPixels(image);
        // Fountain stroke sits opaque on top where it crosses the highlighter rect edge.
        final overlap = _pixelAt(data.bytes, data.width, 80, 100);
        expect(overlap.r, closeTo(0x0F, 1));
        expect(overlap.g, closeTo(0x17, 1));
        expect(overlap.b, closeTo(0x2A, 1));
        // Highlighter rect edge above the stroke tints paper yellow.
        final hlOnly = _pixelAt(data.bytes, data.width, 100, 60);
        expect(hlOnly.b, lessThan(200));
      } finally {
        image.dispose();
      }
    });
  });

  group('PageCacheManager and CachedPageEntry', () {
    Future<({CachedPageEntry entry, int Function() disposeCount})> makeEntry({
      int contentRevision = 1,
      double pixelRatio = 1.0,
    }) async {
      var count = 0;
      final image = await _createDummyImage();
      final entry = CachedPageEntry(
        image: image,
        contentRevision: contentRevision,
        pixelRatio: pixelRatio,
        onDispose: () => count++,
      );
      return (entry: entry, disposeCount: () => count);
    }

    test('evictOutside disposes evicted entries and dispose is idempotent',
        () async {
      final cache = PageCacheManager();
      final records = <String, ({CachedPageEntry entry, int Function() disposeCount})>{};
      for (var i = 0; i < 5; i++) {
        final id = 'p$i';
        final rec = await makeEntry();
        records[id] = rec;
        cache.put(id, rec.entry);
      }
      expect(cache.entryCount, 5);

      cache.evictOutside(<String>{'p1', 'p2', 'p3'});
      expect(cache.entryCount, 3);

      expect(records['p0']!.entry.isDisposed, isTrue);
      expect(records['p0']!.disposeCount(), 1);
      expect(records['p4']!.entry.isDisposed, isTrue);
      expect(records['p4']!.disposeCount(), 1);
      expect(cache.getIfValid('p0', 1, 1.0), isNull);
      expect(cache.getIfValid('p4', 1, 1.0), isNull);

      expect(records['p1']!.entry.isDisposed, isFalse);
      expect(records['p2']!.entry.isDisposed, isFalse);
      expect(records['p3']!.entry.isDisposed, isFalse);
      expect(cache.getIfValid('p1', 1, 1.0), same(records['p1']!.entry));

      // Double dispose is idempotent.
      records['p0']!.entry.dispose();
      expect(records['p0']!.disposeCount(), 1);

      // Replacing p1 disposes old p1; putting identical instance does not.
      final p1Replacement = await makeEntry(contentRevision: 2);
      cache.put('p1', p1Replacement.entry);
      expect(records['p1']!.entry.isDisposed, isTrue);
      expect(records['p1']!.disposeCount(), 1);
      expect(p1Replacement.entry.isDisposed, isFalse);
      cache.put('p1', p1Replacement.entry);
      expect(p1Replacement.entry.isDisposed, isFalse);
      expect(p1Replacement.disposeCount(), 0);

      // invalidate disposes p2.
      cache.invalidate('p2');
      expect(records['p2']!.entry.isDisposed, isTrue);
      expect(records['p2']!.disposeCount(), 1);
      expect(cache.entryCount, 2);

      // disposeAll disposes all remaining entries and clears cache.
      cache.disposeAll();
      expect(cache.entryCount, 0);
      expect(p1Replacement.entry.isDisposed, isTrue);
      expect(p1Replacement.disposeCount(), 1);
      expect(records['p3']!.entry.isDisposed, isTrue);
      expect(records['p3']!.disposeCount(), 1);
    });

    test('getIfValid rejects disposed, revision mismatch, and scale drift',
        () async {
      final cache = PageCacheManager();
      final rec = await makeEntry(contentRevision: 3, pixelRatio: 2.0);
      cache.put('p1', rec.entry);

      expect(cache.getIfValid('missing', 3, 2.0), isNull);
      expect(cache.getIfValid('p1', 2, 2.0), isNull);
      expect(cache.getIfValid('p1', 3, 2.02), isNull);
      expect(cache.getIfValid('p1', 3, 2.005), same(rec.entry));

      rec.entry.dispose();
      expect(cache.getIfValid('p1', 3, 2.0), isNull);
    });

    test('put updates map before disposing previous entry on throw or re-entry',
        () async {
      // Throwing onDispose must not retain the disposed entry or leak the new one.
      final cacheA = PageCacheManager();
      final img1 = await _createDummyImage();
      final img2 = await _createDummyImage();
      final first = CachedPageEntry(
        image: img1,
        contentRevision: 1,
        pixelRatio: 1.0,
        onDispose: () => throw StateError('boom'),
      );
      final second = CachedPageEntry(
        image: img2,
        contentRevision: 2,
        pixelRatio: 1.0,
      );
      cacheA.put('p1', first);
      expect(() => cacheA.put('p1', second), throwsA(isA<StateError>()));
      expect(first.isDisposed, isTrue);
      expect(second.isDisposed, isFalse);
      expect(cacheA.getIfValid('p1', 2, 1.0), same(second));
      cacheA.disposeAll();
      expect(second.isDisposed, isTrue);

      // Re-entrant put inside onDispose must not be clobbered on unwind.
      final cacheB = PageCacheManager();
      final imgA = await _createDummyImage();
      final imgB = await _createDummyImage();
      final imgC = await _createDummyImage();
      final entryB = CachedPageEntry(
        image: imgB,
        contentRevision: 2,
        pixelRatio: 1.0,
      );
      final entryC = CachedPageEntry(
        image: imgC,
        contentRevision: 3,
        pixelRatio: 1.0,
      );
      final entryA = CachedPageEntry(
        image: imgA,
        contentRevision: 1,
        pixelRatio: 1.0,
        onDispose: () => cacheB.put('p1', entryC),
      );
      cacheB.put('p1', entryA);
      cacheB.put('p1', entryB);
      expect(entryA.isDisposed, isTrue);
      expect(entryB.isDisposed, isTrue);
      expect(entryC.isDisposed, isFalse);
      expect(cacheB.getIfValid('p1', 3, 1.0), same(entryC));
      cacheB.disposeAll();
      expect(entryC.isDisposed, isTrue);
    });

    test('takeOutside and takeAll detach entries without disposing them',
        () async {
      final cache = PageCacheManager();
      final p0 = await makeEntry();
      final p1 = await makeEntry();
      final p2 = await makeEntry();
      cache.put('p0', p0.entry);
      cache.put('p1', p1.entry);
      cache.put('p2', p2.entry);

      final evicted = cache.takeOutside(<String>{'p1'});
      expect(evicted, hasLength(2));
      expect(evicted, containsAll(<CachedPageEntry>[p0.entry, p2.entry]));
      expect(cache.entryCount, 1);
      expect(cache.getIfValid('p0', 1, 1.0), isNull);
      expect(cache.getIfValid('p2', 1, 1.0), isNull);
      expect(cache.getIfValid('p1', 1, 1.0), same(p1.entry));
      expect(p0.entry.isDisposed, isFalse);
      expect(p2.entry.isDisposed, isFalse);
      expect(p0.disposeCount(), 0);
      expect(p2.disposeCount(), 0);

      for (final entry in evicted) {
        entry.dispose();
      }
      expect(p0.entry.isDisposed, isTrue);
      expect(p2.entry.isDisposed, isTrue);

      final remaining = cache.takeAll();
      expect(remaining, <CachedPageEntry>[p1.entry]);
      expect(cache.entryCount, 0);
      expect(cache.getIfValid('p1', 1, 1.0), isNull);
      expect(p1.entry.isDisposed, isFalse);
      expect(p1.disposeCount(), 0);

      for (final entry in remaining) {
        entry.dispose();
      }
      expect(p1.entry.isDisposed, isTrue);
      expect(p1.disposeCount(), 1);
    });
  });

  group('ActiveStrokePainter', () {
    test('shouldRepaint responds strictly to activeStroke and scale changes',
        () {
      final strokeA = Stroke(
        id: 's1',
        toolType: ToolType.pen,
        penKind: PenKind.fountain,
        colorArgb: 0xFF0F172A,
        baseWidthPt: 2.5,
        points: <StrokePoint>[_pt(10, 10), _pt(40, 20)],
      );
      final strokeACopy = Stroke(
        id: 's1',
        toolType: ToolType.pen,
        penKind: PenKind.fountain,
        colorArgb: 0xFF0F172A,
        baseWidthPt: 2.5,
        points: <StrokePoint>[_pt(10, 10), _pt(40, 20)],
      );
      final strokeB = strokeA.copyWith(
        points: <StrokePoint>[_pt(10, 10), _pt(40, 20), _pt(70, 30)],
      );

      final base = ActiveStrokePainter(activeStroke: strokeA, scale: 1.5);
      expect(base.shouldRepaint(base), isFalse);
      expect(
        ActiveStrokePainter(activeStroke: strokeACopy, scale: 1.5)
            .shouldRepaint(base),
        isFalse,
      );
      expect(
        ActiveStrokePainter(activeStroke: strokeB, scale: 1.5)
            .shouldRepaint(base),
        isTrue,
      );
      expect(
        ActiveStrokePainter(activeStroke: strokeA, scale: 2.0)
            .shouldRepaint(base),
        isTrue,
      );
      expect(
        ActiveStrokePainter(activeStroke: null, scale: 1.5).shouldRepaint(base),
        isTrue,
      );
    });

    test('paints active highlighter stroke using multiply blending at scale',
        () async {
      final stroke = Stroke(
        id: 'active-hl',
        toolType: ToolType.highlighter,
        colorArgb: 0x80FDE047,
        baseWidthPt: 10.0,
        points: <StrokePoint>[_pt(10, 20), _pt(40, 20)],
      );
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      canvas.drawColor(const ui.Color(0xFFFFFEFA), ui.BlendMode.src);
      ActiveStrokePainter(activeStroke: stroke, scale: 2.0)
          .paint(canvas, const ui.Size(100, 100));
      final picture = recorder.endRecording();
      final image = await picture.toImage(100, 100);
      picture.dispose();
      try {
        final data = await _readPixels(image);
        // At scale 2.0, logical (25, 20) maps to pixel (50, 40).
        final hit = _pixelAt(data.bytes, data.width, 50, 40);
        expect(hit.r, greaterThan(240));
        expect(hit.b, lessThan(200));
        final miss = _pixelAt(data.bytes, data.width, 50, 80);
        expect(miss.r, 0xFF);
        expect(miss.b, 0xFA);
      } finally {
        image.dispose();
      }
    });

    test('clips active stroke to page size and guards non-finite bounds',
        () async {
      final overflowingStroke = Stroke(
        id: 'overflow-pen',
        toolType: ToolType.pen,
        penKind: PenKind.ballpoint,
        colorArgb: 0xFF0F172A,
        baseWidthPt: 6.0,
        points: <StrokePoint>[_pt(10, 25), _pt(90, 25)],
      );
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      canvas.drawColor(const ui.Color(0xFFFFFEFA), ui.BlendMode.src);
      ActiveStrokePainter(activeStroke: overflowingStroke, scale: 1.0)
          .paint(canvas, const ui.Size(50, 50));
      final picture = recorder.endRecording();
      final image = await picture.toImage(100, 100);
      picture.dispose();
      try {
        final data = await _readPixels(image);
        final inside = _pixelAt(data.bytes, data.width, 30, 25);
        expect(inside.r, closeTo(0x0F, 2));
        final outside = _pixelAt(data.bytes, data.width, 75, 25);
        expect(outside.r, 0xFF);
        expect(outside.g, 0xFE);
        expect(outside.b, 0xFA);
      } finally {
        image.dispose();
      }

      // Non-finite highlighter coordinates and empty/non-finite sizes must no-op cleanly.
      final badHighlighter = Stroke(
        id: 'bad-hl',
        toolType: ToolType.highlighter,
        colorArgb: 0x80FDE047,
        baseWidthPt: 10.0,
        points: <StrokePoint>[
          _pt(double.infinity, 20),
          _pt(double.nan, 30),
        ],
      );
      final badRecorder = ui.PictureRecorder();
      final badCanvas = ui.Canvas(badRecorder);
      expect(
        () => ActiveStrokePainter(activeStroke: badHighlighter, scale: 1.0)
            .paint(badCanvas, const ui.Size(100, 100)),
        returnsNormally,
      );
      expect(
        () => ActiveStrokePainter(activeStroke: overflowingStroke, scale: 1.0)
            .paint(badCanvas, ui.Size.zero),
        returnsNormally,
      );
      expect(
        () => ActiveStrokePainter(activeStroke: overflowingStroke, scale: 1.0)
            .paint(badCanvas, const ui.Size(double.infinity, 100)),
        returnsNormally,
      );
      badRecorder.endRecording().dispose();
    });
  });
}
