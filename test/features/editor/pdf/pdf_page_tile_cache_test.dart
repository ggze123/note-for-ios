import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:noteeiei/core/geometry/page_coordinate_transform.dart';
import 'package:noteeiei/core/models/page_elements.dart';
import 'package:noteeiei/core/storage/asset_store.dart';
import 'package:noteeiei/features/editor/pdf/pdf_document_service.dart';
import 'package:noteeiei/features/editor/pdf/pdf_page_tile_cache.dart';

Future<ui.Image> _createSolidImage({int width = 8, int height = 8}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint()..color = const ui.Color(0xFFFFFFFF),
  );
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(width, height);
  } finally {
    picture.dispose();
  }
}

class _FakePdfHandle implements PdfDocumentHandle {
  _FakePdfHandle({
    required this.pageCountValue,
    this.onRender,
    this.onDispose,
  }) : pages = List<PdfPageMetrics>.generate(
          pageCountValue,
          (i) => PdfPageMetrics(
            pageNumber: i + 1,
            widthPt: 595.28,
            heightPt: 841.89,
          ),
        );

  final int pageCountValue;
  final Future<ui.Image?> Function(int pageNumber, int widthPx, int heightPx)?
      onRender;
  final ui.VoidCallback? onDispose;

  @override
  final List<PdfPageMetrics> pages;

  int disposeCalls = 0;
  int renderCalls = 0;

  @override
  int get pageCount => pageCountValue;

  @override
  Future<ui.Image?> renderPageImage({
    required int pageNumber,
    required int widthPx,
    required int heightPx,
    bool lowPriority = false,
  }) async {
    renderCalls++;
    if (onRender != null) {
      return onRender!(pageNumber, widthPx, heightPx);
    }
    return _createSolidImage(
      width: widthPx.clamp(1, 16),
      height: heightPx.clamp(1, 16),
    );
  }

  @override
  Future<PdfRenderedBitmap?> renderPageBitmap({
    required int pageNumber,
    required int widthPx,
    required int heightPx,
    bool lowPriority = false,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
    onDispose?.call();
  }
}

class _FakePdfService implements PdfDocumentService {
  _FakePdfService({this.handleFactory});

  final _FakePdfHandle Function(File file)? handleFactory;
  final List<_FakePdfHandle> openedHandles = <_FakePdfHandle>[];
  int openFileCalls = 0;

  @override
  Future<PdfDocumentHandle> openFile(File file) async {
    openFileCalls++;
    final handle = handleFactory != null
        ? handleFactory!(file)
        : _FakePdfHandle(pageCountValue: 120);
    openedHandles.add(handle);
    return handle;
  }

  @override
  Future<PdfDocumentHandle> openBytes(
    Uint8List bytes, {
    required String sourceName,
  }) {
    throw UnimplementedError();
  }
}

EditorPageState _pdfPage({
  required String pageId,
  required String assetId,
  required int pageIndex,
}) {
  return EditorPageState(
    pageId: pageId,
    sizePt: PageSizePt.a4Portrait,
    template: PaperTemplate.blank,
    content: PageContent.empty(),
    contentRevision: 0,
    backgroundType: PageBackgroundType.pdf,
    pdfAssetId: assetId,
    pdfPageIndex: pageIndex,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late AssetStore assetStore;
  late String assetId;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('noteeiei_tile_cache_test_');
    assetStore = AssetStore(tempDir);
    assetId = await assetStore.storePdfBytes(Uint8List.fromList(<int>[37, 80, 68, 70]));
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('computeRenderDimensions preserves aspect ratio and clamps 500% zoom on huge pages', () {
    final normal = PdfPageTileCache.computeRenderDimensions(
      PageSizePt.a4Portrait,
      2.0,
    );
    expect(normal.widthPx, (595.28 * 2.0).round());
    expect(normal.heightPx, (841.89 * 2.0).round());

    final huge = PdfPageTileCache.computeRenderDimensions(
      const PageSizePt(1200, 1800),
      5.0,
    );
    expect(huge.heightPx, PdfPageTileCache.defaultMaxTileDimensionPx);
    expect(huge.widthPx, (4096 * (1200 / 1800)).round());
  });

  test('lazily opens PdfDocumentHandle once and reuses across pages of the same asset', () async {
    final service = _FakePdfService();
    final cache = PdfPageTileCache(assetStore: assetStore, pdfService: service);

    final p1 = _pdfPage(pageId: 'p1', assetId: assetId, pageIndex: 1);
    final p2 = _pdfPage(pageId: 'p2', assetId: assetId, pageIndex: 2);

    await Future.wait(<Future<CachedPdfTile?>>[
      cache.ensureRendered(page: p1, pixelRatio: 1.0, isStillBuffered: () => true),
      cache.ensureRendered(page: p2, pixelRatio: 1.0, isStillBuffered: () => true),
    ]);

    expect(service.openFileCalls, 1);
    expect(cache.openDocumentCount, 1);
    expect(cache.tileCount, 2);

    await cache.disposeAll();
    expect(cache.tileCount, 0);
    expect(cache.openDocumentCount, 0);
    expect(service.openedHandles.single.disposeCalls, 1);
  });

  test('120-page simulated scroll sweep keeps tileCount <= 3 and disposes every evicted ui.Image once', () async {
    final service = _FakePdfService();
    var disposedTileCount = 0;
    final cache = PdfPageTileCache(
      assetStore: assetStore,
      pdfService: service,
      onTileDisposed: () => disposedTileCount++,
    );

    final pages = List<EditorPageState>.generate(
      120,
      (i) => _pdfPage(pageId: 'page_$i', assetId: assetId, pageIndex: i + 1),
    );

    for (var center = 0; center < pages.length; center++) {
      final keepIds = <String>{
        for (var i = (center - 1).clamp(0, pages.length - 1);
            i <= (center + 1).clamp(0, pages.length - 1);
            i++)
          pages[i].pageId,
      };
      cache.evictOutside(keepIds);
      for (final pageId in keepIds) {
        final idx = int.parse(pageId.split('_').last);
        final tile = await cache.ensureRendered(
          page: pages[idx],
          pixelRatio: 1.0,
          isStillBuffered: () => keepIds.contains(pageId),
        );
        expect(tile, isNotNull);
      }
      expect(cache.tileCount, lessThanOrEqualTo(3));
    }

    final expectedDisposedBeforeTeardown = 120 - cache.tileCount;
    expect(disposedTileCount, expectedDisposedBeforeTeardown);

    await cache.disposeAll();
    expect(cache.tileCount, 0);
    expect(disposedTileCount, 120);
    expect(service.openedHandles.single.disposeCalls, 1);
  });

  test('stale async render finishing after eviction or disposeAll disposes its ui.Image immediately', () async {
    final renderStarted = Completer<void>();
    final gate = Completer<void>();
    ui.Image? createdImage;
    final service = _FakePdfService(
      handleFactory: (_) => _FakePdfHandle(
        pageCountValue: 10,
        onRender: (_, _, _) async {
          if (!renderStarted.isCompleted) {
            renderStarted.complete();
          }
          await gate.future;
          createdImage = await _createSolidImage();
          return createdImage;
        },
      ),
    );
    final cache = PdfPageTileCache(assetStore: assetStore, pdfService: service);
    final page = _pdfPage(pageId: 'p0', assetId: assetId, pageIndex: 1);

    var stillBuffered = true;
    final future = cache.ensureRendered(
      page: page,
      pixelRatio: 1.0,
      isStillBuffered: () => stillBuffered,
    );

    await renderStarted.future;
    stillBuffered = false;
    cache.evictOutside(const <String>{});
    gate.complete();

    final result = await future;
    expect(result, isNull);
    expect(cache.tileCount, 0);
    expect(createdImage, isNotNull);
    expect(createdImage!.debugDisposed, isTrue);

    await cache.disposeAll();
  });

  test('getBestAvailable returns previous density tile while sharper tile renders and collects replaced tile', () async {
    final gate = Completer<void>();
    var callNum = 0;
    final service = _FakePdfService(
      handleFactory: (_) => _FakePdfHandle(
        pageCountValue: 2,
        onRender: (_, _, _) async {
          callNum++;
          if (callNum == 2) {
            await gate.future;
          }
          return _createSolidImage();
        },
      ),
    );
    final cache = PdfPageTileCache(assetStore: assetStore, pdfService: service);
    final page = _pdfPage(pageId: 'p1', assetId: assetId, pageIndex: 1);

    final lowRes = await cache.ensureRendered(
      page: page,
      pixelRatio: 1.0,
      isStillBuffered: () => true,
    );
    expect(lowRes, isNotNull);
    expect(lowRes!.pixelRatio, 1.0);

    final replacedSink = <CachedPdfTile>[];
    final highResFuture = cache.ensureRendered(
      page: page,
      pixelRatio: 2.0,
      isStillBuffered: () => true,
      replacedTilesSink: replacedSink,
    );

    expect(
      cache.getIfValid('p1', pdfAssetId: assetId, pdfPageIndex: 1, pixelRatio: 2.0),
      isNull,
    );
    expect(
      cache.getBestAvailable('p1', pdfAssetId: assetId, pdfPageIndex: 1),
      same(lowRes),
    );

    gate.complete();
    final highRes = await highResFuture;
    expect(highRes, isNotNull);
    expect(highRes!.pixelRatio, 2.0);
    expect(replacedSink, equals(<CachedPdfTile>[lowRes]));
    expect(lowRes.isDisposed, isFalse);

    for (final tile in replacedSink) {
      tile.dispose();
    }
    expect(lowRes.isDisposed, isTrue);

    await cache.disposeAll();
  });
}
