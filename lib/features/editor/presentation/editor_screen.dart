import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;
import 'dart:ui' as ui show Image;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/geometry/page_coordinate_transform.dart';
import '../../../core/models/page_elements.dart';
import '../../../core/storage/asset_store.dart';
import '../../../core/storage/storage_providers.dart';
import '../../../core/theme/app_theme.dart';
import '../canvas/active_stroke_painter.dart';
import '../canvas/committed_page_cache.dart';
import '../canvas/input_policy.dart';
import '../canvas/page_image_cache.dart';
import '../canvas/template_paper_painter.dart';
import '../canvas/viewport_controller.dart';
import '../pages/page_overview_modal.dart';
import '../pdf/pdf_document_service.dart';
import '../pdf/pdf_page_tile_cache.dart';
import '../state/editor_controller.dart';
import '../tools/image_import_service.dart';
import 'editor_toolbar.dart';
import 'm4_tool_overlays.dart';

const double _kCanvasTopInsetPx = 128.0;
const double _kMinTouchTarget = 44.0;
const Duration _kAnimDuration = Duration(milliseconds: 150);
const Duration _kPdfZoomDebounceDuration = Duration(milliseconds: 120);

/// Main distraction-free writing canvas with virtualized page caching,
/// palm-rejecting input routing, dockable Floating Pill Toolbar, and Focus Mode.
class EditorScreen extends ConsumerStatefulWidget {
  const EditorScreen({
    super.key,
    this.notebookId,
    this.onBackToLibrary,
    this.onExportNotebook,
    this.onExportPdf,
    this.onPickImage,
  });

  final String? notebookId;
  final VoidCallback? onBackToLibrary;
  final Future<void> Function(String notebookId)? onExportNotebook;
  final Future<void> Function(String notebookId)? onExportPdf;
  final Future<PickedImageFile?> Function()? onPickImage;

  @override
  ConsumerState<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends ConsumerState<EditorScreen> {
  final CanvasViewportController _viewport = CanvasViewportController();
  final PageCacheManager _pageCache = PageCacheManager();
  final PageImageCache _imageCache = PageImageCache();
  final ImageImportService _imageImportService = const ImageImportService();
  final FocusNode _focusNode = FocusNode();

  final Set<int> _activeTouchPointers = <int>{};
  final Map<int, Offset> _touchPositions = <int, Offset>{};
  final Map<String, String> _pendingRasterKeys = <String, String>{};
  final List<CachedPageEntry> _pendingDisposals = <CachedPageEntry>[];
  final List<CachedPdfTile> _pendingTileDisposals = <CachedPdfTile>[];
  final List<CachedDecodedImage> _pendingImageDisposals =
      <CachedDecodedImage>[];
  final Set<String> _pendingPdfRenderKeys = <String>{};
  final Set<String> _failedPdfRenderKeys = <String>{};
  final Set<String> _pendingImageLoads = <String>{};
  final Map<String, _DebouncedPdfRequest> _debouncedPdfRenders =
      <String, _DebouncedPdfRequest>{};
  Set<String> _latestBufferedPageIds = <String>{};
  Set<String> _latestImageAssetIds = <String>{};

  LassoDragPreview? _lassoPreview;
  ImageElement? _imagePreview;

  PdfPageTileCache? _pdfTileCache;
  AssetStore? _pdfCacheAssetStore;
  PdfDocumentService? _pdfCacheService;
  Timer? _pdfZoomDebounceTimer;

  bool _spaceKeyPressed = false;
  bool _isEraserPopoverOpen = false;
  bool _disposed = false;
  bool _disposalFlushScheduled = false;

  int? _drawingPointerId;
  PointerDeviceKind? _drawingPointerKind;
  String? _drawingPageId;
  int? _panningPointerId;
  Offset? _lastPanPosition;

  double? _lastPinchDistance;
  Offset? _lastPinchFocal;

  late final AppLifecycleListener _lifecycleListener;
  int? _lastThemeSignature;
  Offset _lastAnchorPx = Offset.zero;

  @override
  void initState() {
    super.initState();
    _viewport.addListener(_onViewportChanged);
    _lifecycleListener = AppLifecycleListener(
      onPause: _flushFromLifecycle,
      onInactive: _flushFromLifecycle,
      onDetach: _flushFromLifecycle,
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _pdfZoomDebounceTimer?.cancel();
    _pdfZoomDebounceTimer = null;
    _debouncedPdfRenders.clear();
    _pendingPdfRenderKeys.clear();
    _failedPdfRenderKeys.clear();
    _pendingImageLoads.clear();
    _lifecycleListener.dispose();
    _viewport.removeListener(_onViewportChanged);
    _viewport.dispose();
    _flushPendingDisposals();
    _pageCache.disposeAll();
    _imageCache.disposeAll();
    final pdfCache = _pdfTileCache;
    _pdfTileCache = null;
    _pdfCacheAssetStore = null;
    _pdfCacheService = null;
    if (pdfCache != null) {
      unawaited(pdfCache.disposeAll());
    }
    _focusNode.dispose();
    super.dispose();
  }

  void _flushFromLifecycle() {
    if (_disposed) return;
    final controller = ref.read(editorControllerProvider.notifier);
    controller.commitEditingTextBox();
    unawaited(controller.flushPendingSaves());
  }

  Future<PickedImageFile?> _defaultPickImageFile() async {
    final result = await FilePicker.platform.pickFiles(
      dialogTitle: 'Insert Image',
      type: FileType.image,
      withData: true,
    );
    if (result == null || result.files.isEmpty) {
      return null;
    }
    final picked = result.files.first;
    Uint8List? bytes = picked.bytes;
    if (bytes == null) {
      final path = picked.path;
      if (path != null && path.isNotEmpty) {
        bytes = await File(path).readAsBytes();
      }
    }
    if (bytes == null) return null;
    return PickedImageFile(
      bytes: bytes,
      fileName: picked.name,
      extension: picked.extension,
    );
  }

  Future<void> _handleInsertImage(int currentPageIndex) async {
    final state = ref.read(editorControllerProvider);
    if (state.pages.isEmpty) return;
    final targetIndex = currentPageIndex.clamp(0, state.pages.length - 1);
    final targetPageId = state.pages[targetIndex].pageId;

    try {
      final picker = widget.onPickImage ?? _defaultPickImageFile;
      final picked = await picker();
      if (picked == null || !mounted) return;
      final assetStore = await ref.read(assetStoreProvider.future);
      if (!mounted) return;
      final imported = await _imageImportService.importImage(
        picked: picked,
        assetStore: assetStore,
      );
      if (!mounted) return;
      final latestPages = ref.read(editorControllerProvider).pages;
      final stillExists = latestPages.any((p) => p.pageId == targetPageId);
      final resolvedPageId =
          stillExists ? targetPageId : latestPages.first.pageId;
      ref.read(editorControllerProvider.notifier).insertImage(
            pageId: resolvedPageId,
            assetId: imported.assetId,
            widthPx: imported.widthPx,
            heightPx: imported.heightPx,
          );
    } on InvalidImageException catch (error) {
      if (!mounted) return;
      _showErrorSnackBar(context, error.message);
    } catch (_) {
      if (!mounted) return;
      _showErrorSnackBar(
        context,
        'Could not insert image. Please try another file.',
      );
    }
  }

  void _showErrorSnackBar(BuildContext context, String message) {
    final theme = Theme.of(context);
    final colors = theme.extension<NoteEieiColors>()!;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          backgroundColor: colors.destructive,
          content: Text(
            message,
            style: theme.textTheme.bodyMedium?.copyWith(color: colors.onPrimary),
          ),
        ),
      );
  }

  void _showSaveErrorSnackBar(BuildContext context) {
    _showErrorSnackBar(
      context,
      'Could not save latest changes. Please try again.',
    );
  }

  Future<void> _handleAddPage() async {
    final controller = ref.read(editorControllerProvider.notifier);
    final state = ref.read(editorControllerProvider);
    if (!controller.isNotebookPersisted) {
      controller.addBlankPage(template: state.defaultPaperTemplate);
      return;
    }
    try {
      await controller.insertPageAfter(
        afterIndex: state.pages.length - 1,
        template: state.defaultPaperTemplate,
      );
    } catch (_) {
      if (!mounted) return;
      _showErrorSnackBar(context, 'Could not add page. Please try again.');
    }
  }

  Future<void> _handleBackToLibrary() async {
    final callback = widget.onBackToLibrary;
    if (callback == null) return;
    final controller = ref.read(editorControllerProvider.notifier);
    final flushed = await controller.flushPendingSaves();
    if (!mounted) return;
    if (!flushed) {
      _showSaveErrorSnackBar(context);
      return;
    }
    callback();
  }

  Future<void> _handleExportBackup() async {
    final callback = widget.onExportNotebook;
    if (callback == null) return;
    final controller = ref.read(editorControllerProvider.notifier);
    final notebookId =
        widget.notebookId ?? ref.read(editorControllerProvider).notebookId;
    if (notebookId == null) return;
    final flushed = await controller.flushPendingSaves();
    if (!mounted) return;
    if (!flushed) {
      _showSaveErrorSnackBar(context);
      return;
    }
    await callback(notebookId);
  }

  Future<void> _handleExportPdf() async {
    final callback = widget.onExportPdf;
    if (callback == null) return;
    final controller = ref.read(editorControllerProvider.notifier);
    final notebookId =
        widget.notebookId ?? ref.read(editorControllerProvider).notebookId;
    if (notebookId == null) return;
    final flushed = await controller.flushPendingSaves();
    if (!mounted) return;
    if (!flushed) {
      _showSaveErrorSnackBar(context);
      return;
    }
    await callback(notebookId);
  }

  double _pageCursorYPt(List<EditorPageState> pages, int targetIndex) {
    var cursorYPt = 0.0;
    final gapPt = CanvasViewportController.pageGapPt;
    for (var i = 0; i < targetIndex && i < pages.length; i++) {
      cursorYPt += pages[i].sizePt.height + gapPt;
    }
    return cursorYPt;
  }

  void _jumpToPage(int targetIndex, List<EditorPageState> pages) {
    if (pages.isEmpty) return;
    final clampedIndex = targetIndex.clamp(0, pages.length - 1);
    final targetPanY = -_pageCursorYPt(pages, clampedIndex) * _viewport.scale;
    _viewport.panBy(Offset(0.0, targetPanY - _viewport.panOffset.dy));
  }

  Future<void> _handleOpenPageOverview(int currentPageIndex) async {
    final controller = ref.read(editorControllerProvider.notifier);
    controller.cancelStroke();
    controller.commitEditingTextBox();
    final selectedIndex = await PageOverviewModal.show(
      context,
      currentPageIndex: currentPageIndex,
    );
    if (!mounted) return;
    final latestPages = ref.read(editorControllerProvider).pages;
    if (latestPages.isEmpty) return;
    if (selectedIndex != null &&
        selectedIndex >= 0 &&
        selectedIndex < latestPages.length) {
      _jumpToPage(selectedIndex, latestPages);
      return;
    }
    final maxIndex = latestPages.length - 1;
    final lastTopPx = _pageCursorYPt(latestPages, maxIndex) * _viewport.scale;
    if (-_viewport.panOffset.dy > lastTopPx) {
      _jumpToPage(maxIndex, latestPages);
    }
  }

  void _scheduleDisposal(List<CachedPageEntry> entries) {
    if (entries.isEmpty) return;
    _pendingDisposals.addAll(entries);
    _scheduleDisposalFlush();
  }

  void _scheduleTileDisposal(List<CachedPdfTile> tiles) {
    if (tiles.isEmpty) return;
    _pendingTileDisposals.addAll(tiles);
    _scheduleDisposalFlush();
  }

  void _scheduleImageDisposal(List<CachedDecodedImage> images) {
    if (images.isEmpty) return;
    _pendingImageDisposals.addAll(images);
    _scheduleDisposalFlush();
  }

  void _scheduleDisposalFlush() {
    if (_disposalFlushScheduled) return;
    _disposalFlushScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _disposalFlushScheduled = false;
      _flushPendingDisposals();
    });
  }

  void _flushPendingDisposals() {
    if (_pendingDisposals.isNotEmpty) {
      final entries = List<CachedPageEntry>.of(_pendingDisposals);
      _pendingDisposals.clear();
      for (final entry in entries) {
        entry.dispose();
      }
    }
    if (_pendingTileDisposals.isNotEmpty) {
      final tiles = List<CachedPdfTile>.of(_pendingTileDisposals);
      _pendingTileDisposals.clear();
      for (final tile in tiles) {
        tile.dispose();
      }
    }
    if (_pendingImageDisposals.isNotEmpty) {
      final images = List<CachedDecodedImage>.of(_pendingImageDisposals);
      _pendingImageDisposals.clear();
      for (final image in images) {
        image.dispose();
      }
    }
  }

  void _requestImageDecode({
    required String assetId,
    required AssetStore assetStore,
  }) {
    if (_imageCache.getIfAvailable(assetId) != null ||
        _pendingImageLoads.contains(assetId)) {
      return;
    }
    _pendingImageLoads.add(assetId);
    _imageCache
        .ensureLoaded(
      assetId: assetId,
      assetStore: assetStore,
      isStillNeeded: () => !_disposed && _latestImageAssetIds.contains(assetId),
    )
        .then((entry) {
      _pendingImageLoads.remove(assetId);
      if (_disposed || entry == null || !_latestImageAssetIds.contains(assetId)) {
        return;
      }
      _pendingRasterKeys.clear();
      if (mounted) {
        setState(() {});
      }
    });
  }

  void _disposePdfTileCache() {
    _pdfZoomDebounceTimer?.cancel();
    _pdfZoomDebounceTimer = null;
    _debouncedPdfRenders.clear();
    _pendingPdfRenderKeys.clear();
    _failedPdfRenderKeys.clear();
    final cache = _pdfTileCache;
    _pdfTileCache = null;
    _pdfCacheAssetStore = null;
    _pdfCacheService = null;
    if (cache != null) {
      _scheduleTileDisposal(cache.takeAll());
      unawaited(cache.disposeAll());
    }
  }

  String _pdfRenderKey(EditorPageState page, double pixelRatio) {
    return '${page.pageId}:${page.pdfAssetId}:${page.pdfPageIndex}:'
        '${pixelRatio.toStringAsFixed(3)}';
  }

  void _queueDebouncedPdfRender({
    required PdfPageTileCache cache,
    required EditorPageState page,
    required double pixelRatio,
  }) {
    final key = _pdfRenderKey(page, pixelRatio);
    if (_pendingPdfRenderKeys.contains(key) ||
        _failedPdfRenderKeys.contains(key)) {
      return;
    }
    final existing = _debouncedPdfRenders[page.pageId];
    if (existing != null &&
        existing.key == key &&
        identical(existing.cache, cache) &&
        (_pdfZoomDebounceTimer?.isActive ?? false)) {
      return;
    }
    _debouncedPdfRenders[page.pageId] = _DebouncedPdfRequest(
      key: key,
      cache: cache,
      page: page,
      pixelRatio: pixelRatio,
    );
    _pdfZoomDebounceTimer?.cancel();
    _pdfZoomDebounceTimer = Timer(_kPdfZoomDebounceDuration, () {
      _pdfZoomDebounceTimer = null;
      if (_disposed || !mounted) return;
      final queued = _debouncedPdfRenders.values.toList(growable: false);
      _debouncedPdfRenders.clear();
      for (final request in queued) {
        if (!identical(_pdfTileCache, request.cache)) continue;
        if (!_latestBufferedPageIds.contains(request.page.pageId)) continue;
        _requestPdfTileRender(
          cache: request.cache,
          page: request.page,
          pixelRatio: request.pixelRatio,
        );
      }
    });
  }

  void _requestPdfTileRender({
    required PdfPageTileCache cache,
    required EditorPageState page,
    required double pixelRatio,
  }) {
    final key = _pdfRenderKey(page, pixelRatio);
    if (_pendingPdfRenderKeys.contains(key) ||
        _failedPdfRenderKeys.contains(key)) {
      return;
    }
    _pendingPdfRenderKeys.add(key);
    _debouncedPdfRenders.remove(page.pageId);

    final pageId = page.pageId;
    final replacedTiles = <CachedPdfTile>[];
    cache
        .ensureRendered(
      page: page,
      pixelRatio: pixelRatio,
      isStillBuffered: () =>
          !_disposed &&
          identical(_pdfTileCache, cache) &&
          _latestBufferedPageIds.contains(pageId),
      replacedTilesSink: replacedTiles,
    )
        .then((tile) {
      if (replacedTiles.isNotEmpty) {
        if (_disposed) {
          for (final replaced in replacedTiles) {
            replaced.dispose();
          }
        } else {
          _scheduleTileDisposal(replacedTiles);
        }
      }
      final wasPending = _pendingPdfRenderKeys.remove(key);
      if (_disposed || !identical(_pdfTileCache, cache)) {
        return;
      }
      if (tile == null) {
        if (wasPending && _latestBufferedPageIds.contains(pageId)) {
          _failedPdfRenderKeys.add(key);
        }
        return;
      }
      _failedPdfRenderKeys.remove(key);
      if (!_latestBufferedPageIds.contains(pageId)) {
        return;
      }
      final staleComposite = _pageCache.take(pageId);
      if (staleComposite != null) {
        _scheduleDisposal(<CachedPageEntry>[staleComposite]);
      }
      _pendingRasterKeys.remove(pageId);
      if (mounted) {
        setState(() {});
      }
    });
  }

  void _onViewportChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event.logicalKey == LogicalKeyboardKey.space) {
      if (event is KeyDownEvent) {
        _spaceKeyPressed = true;
        return KeyEventResult.handled;
      }
      if (event is KeyUpEvent) {
        _spaceKeyPressed = false;
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  bool get _isSpacePressed =>
      _spaceKeyPressed ||
      HardwareKeyboard.instance.logicalKeysPressed
          .contains(LogicalKeyboardKey.space);

  List<_PageLayout> _computePageLayouts(
    List<EditorPageState> pages,
    Size viewportSize,
  ) {
    if (pages.isEmpty) {
      _lastAnchorPx = Offset(viewportSize.width * 0.5, _kCanvasTopInsetPx);
      return const <_PageLayout>[];
    }

    var maxPageWidthPt = 0.0;
    for (final page in pages) {
      if (page.sizePt.width > maxPageWidthPt) {
        maxPageWidthPt = page.sizePt.width;
      }
    }

    final anchorPx = Offset(
      (viewportSize.width - maxPageWidthPt) * 0.5,
      _kCanvasTopInsetPx,
    );
    _lastAnchorPx = anchorPx;

    final scale = _viewport.scale;
    final pan = _viewport.panOffset;
    final gapPt = CanvasViewportController.pageGapPt;

    final layouts = <_PageLayout>[];
    var cursorYPt = 0.0;
    for (var i = 0; i < pages.length; i++) {
      final page = pages[i];
      final leftOffsetPt = (maxPageWidthPt - page.sizePt.width) * 0.5;
      final originPx = Offset(
        anchorPx.dx + leftOffsetPt * scale + pan.dx,
        anchorPx.dy + cursorYPt * scale + pan.dy,
      );
      layouts.add(
        _PageLayout(
          index: i,
          page: page,
          transform: PageCoordinateTransform(
            pageSize: page.sizePt,
            scale: scale,
            pageOriginPx: originPx,
          ),
        ),
      );
      cursorYPt += page.sizePt.height + gapPt;
    }
    return layouts;
  }

  int _computeCurrentPageNumber(
    List<_PageLayout> layouts,
    Size viewportSize,
  ) {
    if (layouts.isEmpty) return 1;
    final viewportCenterY = viewportSize.height * 0.5;
    var bestIndex = 0;
    var bestDistance = double.infinity;

    for (final layout in layouts) {
      final top = layout.transform.pageOriginPx.dy;
      final bottom = top + layout.page.sizePt.height * layout.transform.scale;
      if (viewportCenterY >= top && viewportCenterY <= bottom) {
        return layout.index + 1;
      }
      final center = (top + bottom) * 0.5;
      final distance = (viewportCenterY - center).abs();
      if (distance < bestDistance) {
        bestDistance = distance;
        bestIndex = layout.index;
      }
    }
    return bestIndex + 1;
  }

  double _quantizedPixelRatio(double devicePixelRatio) {
    final raw = (devicePixelRatio * _viewport.scale).clamp(1.0, 4.0);
    return (raw * 2.0).round() / 2.0;
  }

  void _ensureRasterized({
    required EditorPageState page,
    required double pixelRatio,
    required Color paperColor,
    required Color ruleColor,
    required int themeSignature,
    ui.Image? pdfBackgroundImage,
    required Map<String, ui.Image> decodedImages,
    required int imageSignature,
  }) {
    final bgKey = pdfBackgroundImage == null
        ? 'no_pdf'
        : identityHashCode(pdfBackgroundImage).toString();
    final key =
        '${page.contentRevision}:$pixelRatio:$themeSignature:$bgKey:$imageSignature';
    if (_pendingRasterKeys[page.pageId] == key) return;
    _pendingRasterKeys[page.pageId] = key;

    final pageId = page.pageId;
    final revision = page.contentRevision;

    CommittedPageRenderer.rasterize(
      page,
      pixelRatio: pixelRatio,
      paperColor: paperColor,
      ruleColor: ruleColor,
      pdfBackgroundImage: pdfBackgroundImage,
      decodedImages: decodedImages,
    ).then((image) {
      if (_disposed || _lastThemeSignature != themeSignature) {
        image.dispose();
        return;
      }
      if (_pendingRasterKeys[pageId] != key) {
        image.dispose();
        return;
      }
      if (!_latestBufferedPageIds.contains(pageId)) {
        _pendingRasterKeys.remove(pageId);
        image.dispose();
        return;
      }

      final currentPages = ref.read(editorControllerProvider).pages;
      final pageIndex = currentPages.indexWhere((p) => p.pageId == pageId);
      if (pageIndex == -1 ||
          currentPages[pageIndex].contentRevision != revision) {
        _pendingRasterKeys.remove(pageId);
        image.dispose();
        return;
      }

      _pendingRasterKeys.remove(pageId);
      _pageCache.put(
        pageId,
        CachedPageEntry(
          image: image,
          contentRevision: revision,
          pixelRatio: pixelRatio,
        ),
      );
      if (mounted) {
        setState(() {});
      }
    }).catchError((Object _) {
      if (_pendingRasterKeys[pageId] == key) {
        _pendingRasterKeys.remove(pageId);
      }
    });
  }

  void _handlePointerDown(
    PointerDownEvent event,
    EditorSessionState state,
    EditorController controller,
    List<_PageLayout> layouts,
  ) {
    if (!_focusNode.hasFocus) {
      _focusNode.requestFocus();
    }
    if (_isEraserPopoverOpen) {
      setState(() => _isEraserPopoverOpen = false);
    }

    final hasActiveNonTouchDraw = _drawingPointerId != null &&
        _drawingPointerKind != PointerDeviceKind.touch;

    if (event.kind == PointerDeviceKind.touch) {
      _activeTouchPointers.add(event.pointer);
      _touchPositions[event.pointer] = event.localPosition;
      if (hasActiveNonTouchDraw) {
        return;
      }
      if (_activeTouchPointers.length >= 2) {
        if (_drawingPointerId != null &&
            _drawingPointerKind == PointerDeviceKind.touch) {
          _drawingPointerId = null;
          _drawingPointerKind = null;
          _drawingPageId = null;
          controller.cancelStroke();
        }
        _panningPointerId = null;
        _lastPanPosition = null;
        final pair = _currentPinchMetrics();
        _lastPinchDistance = pair?.$1;
        _lastPinchFocal = pair?.$2;
        return;
      }
    }

    final action = InputPolicy.classifyPointer(
      kind: event.kind,
      buttons: event.buttons,
      stylusOnlyMode: state.stylusOnlyMode,
      spaceKeyPressed: _isSpacePressed,
    );

    if (action == PointerAction.pan) {
      if (hasActiveNonTouchDraw) return;
      _panningPointerId = event.pointer;
      _lastPanPosition = event.localPosition;
      return;
    }

    if (action == PointerAction.draw) {
      if (_drawingPointerId != null) return;
      for (final layout in layouts) {
        final pagePt = layout.transform.screenToPage(event.localPosition);
        if (layout.transform.isInsidePage(pagePt)) {
          if (event.kind != PointerDeviceKind.touch) {
            _panningPointerId = null;
            _lastPanPosition = null;
            _lastPinchDistance = null;
            _lastPinchFocal = null;
          }
          if (state.activeTool == ToolType.textBox) {
            controller.startOrCreateTextBox(
              pageId: layout.page.pageId,
              pagePointPt: pagePt,
            );
            return;
          }
          if (state.activeTool == ToolType.image) {
            controller.selectImageAt(
              pageId: layout.page.pageId,
              pagePointPt: pagePt,
            );
            return;
          }
          _drawingPointerId = event.pointer;
          _drawingPointerKind = event.kind;
          _drawingPageId = layout.page.pageId;
          if (state.activeTool == ToolType.lasso) {
            controller.beginLassoPath(layout.page.pageId, pagePt);
            return;
          }
          controller.beginPointerStroke(
            pageId: layout.page.pageId,
            pagePointPt: pagePt,
            kind: event.kind,
            pressure: event.pressure,
            pressureMin: event.pressureMin,
            pressureMax: event.pressureMax,
            tilt: event.tilt,
            orientation: event.orientation,
            timestampMs: event.timeStamp.inMilliseconds,
          );
          return;
        }
      }
      // Tapping desk outside any page commits active text box / clears selection.
      if (state.editingTextBox != null) {
        controller.commitEditingTextBox();
      }
      if (state.lassoSelection != null) {
        controller.clearLassoSelection();
      }
      if (state.selectedImageId != null) {
        controller.clearImageSelection();
      }
    }
  }

  void _handlePointerMove(
    PointerMoveEvent event,
    EditorController controller,
    List<_PageLayout> layouts,
  ) {
    final hasActiveNonTouchDraw = _drawingPointerId != null &&
        _drawingPointerKind != PointerDeviceKind.touch;

    if (event.kind == PointerDeviceKind.touch &&
        _touchPositions.containsKey(event.pointer)) {
      _touchPositions[event.pointer] = event.localPosition;
      if (hasActiveNonTouchDraw) {
        return;
      }
      if (_activeTouchPointers.length >= 2) {
        final pair = _currentPinchMetrics();
        if (pair != null &&
            _lastPinchDistance != null &&
            _lastPinchFocal != null &&
            _lastPinchDistance! > 1.0 &&
            pair.$1 > 1.0) {
          final deltaFocal = pair.$2 - _lastPinchFocal!;
          _viewport.panBy(deltaFocal);
          _viewport.setScale(
            _viewport.scale * (pair.$1 / _lastPinchDistance!),
            focalPointPx: pair.$2 - _lastAnchorPx,
          );
        }
        _lastPinchDistance = pair?.$1;
        _lastPinchFocal = pair?.$2;
        return;
      }
    }

    if (event.pointer == _panningPointerId && _lastPanPosition != null) {
      if (hasActiveNonTouchDraw) return;
      _viewport.panBy(event.localPosition - _lastPanPosition!);
      _lastPanPosition = event.localPosition;
      return;
    }

    if (event.pointer == _drawingPointerId && _drawingPageId != null) {
      for (final layout in layouts) {
        if (layout.page.pageId == _drawingPageId) {
          final pagePt = layout.transform.screenToPage(event.localPosition);
          if (ref.read(editorControllerProvider).activeTool == ToolType.lasso) {
            controller.updateLassoPath(pagePt);
          } else {
            controller.updatePointerStroke(
              pagePointPt: pagePt,
              kind: event.kind,
              pressure: event.pressure,
              pressureMin: event.pressureMin,
              pressureMax: event.pressureMax,
              tilt: event.tilt,
              orientation: event.orientation,
              timestampMs: event.timeStamp.inMilliseconds,
            );
          }
          break;
        }
      }
    }
  }

  void _handlePointerUp(
    PointerUpEvent event,
    EditorController controller,
  ) {
    _clearTouchPointer(event.pointer);
    if (event.pointer == _panningPointerId) {
      _panningPointerId = null;
      _lastPanPosition = null;
    }
    if (event.pointer == _drawingPointerId) {
      _drawingPointerId = null;
      _drawingPointerKind = null;
      _drawingPageId = null;
      if (ref.read(editorControllerProvider).activeTool == ToolType.lasso) {
        controller.endLassoPath();
      } else {
        controller.endPointerStroke();
      }
    }
  }

  void _handlePointerCancel(
    PointerCancelEvent event,
    EditorController controller,
  ) {
    _clearTouchPointer(event.pointer);
    if (event.pointer == _panningPointerId) {
      _panningPointerId = null;
      _lastPanPosition = null;
    }
    if (event.pointer == _drawingPointerId) {
      _drawingPointerId = null;
      _drawingPointerKind = null;
      _drawingPageId = null;
      controller.cancelStroke();
    }
  }

  void _handlePointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    final ctrlPressed = HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed;
    if (ctrlPressed) {
      final zoomFactor = math.exp(-event.scrollDelta.dy * 0.0018);
      _viewport.setScale(
        _viewport.scale * zoomFactor,
        focalPointPx: event.localPosition - _lastAnchorPx,
      );
      return;
    }
    _viewport.scrollVertical(event.scrollDelta.dy);
    if (event.scrollDelta.dx != 0.0) {
      _viewport.panBy(Offset(-event.scrollDelta.dx, 0.0));
    }
  }

  void _clearTouchPointer(int pointer) {
    if (_activeTouchPointers.remove(pointer)) {
      _touchPositions.remove(pointer);
      _lastPinchDistance = null;
      _lastPinchFocal = null;
    }
  }

  (double, Offset)? _currentPinchMetrics() {
    if (_activeTouchPointers.length < 2) return null;
    final iterator = _activeTouchPointers.iterator;
    iterator.moveNext();
    final p1 = _touchPositions[iterator.current];
    iterator.moveNext();
    final p2 = _touchPositions[iterator.current];
    if (p1 == null || p2 == null) return null;
    return ((p2 - p1).distance, (p1 + p2) * 0.5);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(editorControllerProvider);
    final controller = ref.read(editorControllerProvider.notifier);
    final hasAnyPdfPage = state.pages.any((page) => page.isPdfPage);
    final hasAnyImage =
        state.pages.any((page) => page.content.images.isNotEmpty);
    AssetStore? sharedAssetStore;
    PdfDocumentService? pdfService;
    if (hasAnyPdfPage || hasAnyImage) {
      sharedAssetStore = ref.watch(assetStoreProvider).valueOrNull;
    }
    if (hasAnyPdfPage) {
      pdfService = ref.watch(pdfDocumentServiceProvider);
    }

    PdfPageTileCache? activePdfCache;
    if (hasAnyPdfPage) {
      if (sharedAssetStore != null && pdfService != null) {
        if (_pdfTileCache == null ||
            !identical(_pdfCacheAssetStore, sharedAssetStore) ||
            !identical(_pdfCacheService, pdfService)) {
          _disposePdfTileCache();
          _pdfCacheAssetStore = sharedAssetStore;
          _pdfCacheService = pdfService;
          _pdfTileCache = PdfPageTileCache(
            assetStore: sharedAssetStore,
            pdfService: pdfService,
          );
        }
        activePdfCache = _pdfTileCache;
      }
    } else if (_pdfTileCache != null) {
      _disposePdfTileCache();
    }

    final theme = Theme.of(context);
    final colors = theme.extension<NoteEieiColors>()!;
    final shadowColor = theme.shadowColor;
    final devicePixelRatio = MediaQuery.devicePixelRatioOf(context);
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final animDuration = disableAnimations ? Duration.zero : _kAnimDuration;

    final themeSignature = Object.hash(
      colors.paperBase.toARGB32(),
      colors.paperRuleLine.toARGB32(),
    );
    if (_lastThemeSignature != null && _lastThemeSignature != themeSignature) {
      _pendingRasterKeys.clear();
      _scheduleDisposal(_pageCache.takeAll());
    }
    _lastThemeSignature = themeSignature;

    return Scaffold(
      backgroundColor: colors.desk,
      body: LayoutBuilder(
        builder: (context, constraints) {
          final viewportSize = constraints.biggest;
          final layouts = _computePageLayouts(state.pages, viewportSize);
          final scrollOffsetPx = -(_lastAnchorPx.dy + _viewport.panOffset.dy);
          final bufferedIndices = _viewport.computeBufferedPageIndices(
            pageSizesPt:
                state.pages.map((p) => p.sizePt.toSize).toList(growable: false),
            viewportHeightPx: viewportSize.height,
            scrollOffsetPx: scrollOffsetPx,
          );

          final keepPageIds = <String>{
            for (final index in bufferedIndices) state.pages[index].pageId,
          };
          _latestBufferedPageIds = keepPageIds;
          final keepImageAssetIds = <String>{
            for (final index in bufferedIndices)
              for (final image in state.pages[index].content.images)
                image.assetId,
          };
          _latestImageAssetIds = keepImageAssetIds;
          _scheduleDisposal(_pageCache.takeOutside(keepPageIds));
          _scheduleImageDisposal(_imageCache.takeOutside(keepImageAssetIds));
          _pendingRasterKeys.removeWhere((id, _) => !keepPageIds.contains(id));

          if (sharedAssetStore != null) {
            for (final assetId in keepImageAssetIds) {
              if (_imageCache.getIfAvailable(assetId) == null) {
                _requestImageDecode(
                  assetId: assetId,
                  assetStore: sharedAssetStore,
                );
              }
            }
          }
          final decodedImages = _imageCache.snapshotImages();

          if (activePdfCache != null) {
            _scheduleTileDisposal(activePdfCache.takeOutside(keepPageIds));
            _debouncedPdfRenders
                .removeWhere((id, _) => !keepPageIds.contains(id));
            _failedPdfRenderKeys.removeWhere(
              (key) => !keepPageIds.contains(key.split(':').first),
            );
          }

          final pixelRatio = _quantizedPixelRatio(devicePixelRatio);
          final currentPageNumber =
              _computeCurrentPageNumber(layouts, viewportSize);
          final layoutById = <String, _PageLayout>{
            for (final layout in layouts) layout.page.pageId: layout,
          };

          final pageWidgets = <Widget>[];
          for (final index in bufferedIndices) {
            final layout = layouts[index];
            final page = layout.page;

            final hiddenStrokeIds = <String>{};
            final hiddenShapeIds = <String>{};
            final hiddenTextBoxIds = <String>{};
            final hiddenImageIds = <String>{};

            if (state.lassoSelection?.pageId == page.pageId &&
                (_lassoPreview?.isActive ?? false)) {
              hiddenStrokeIds.addAll(state.lassoSelection!.strokeIds);
              hiddenShapeIds.addAll(state.lassoSelection!.shapeIds);
              hiddenTextBoxIds.addAll(state.lassoSelection!.textBoxIds);
              hiddenImageIds.addAll(state.lassoSelection!.imageIds);
            }
            if (state.editingTextBoxPageId == page.pageId &&
                state.editingTextBox != null) {
              hiddenTextBoxIds.add(state.editingTextBox!.id);
            }
            if (state.selectedImagePageId == page.pageId &&
                _imagePreview != null &&
                state.selectedImageId == _imagePreview!.id) {
              hiddenImageIds.add(_imagePreview!.id);
            }
            final hasHiddenElements = hiddenStrokeIds.isNotEmpty ||
                hiddenShapeIds.isNotEmpty ||
                hiddenTextBoxIds.isNotEmpty ||
                hiddenImageIds.isNotEmpty;

            CachedPdfTile? exactPdfTile;
            CachedPdfTile? fallbackPdfTile;
            if (page.isPdfPage && activePdfCache != null) {
              exactPdfTile = activePdfCache.getIfValid(
                page.pageId,
                pdfAssetId: page.pdfAssetId!,
                pdfPageIndex: page.pdfPageIndex!,
                pixelRatio: pixelRatio,
              );
              fallbackPdfTile = exactPdfTile ??
                  activePdfCache.getBestAvailable(
                    page.pageId,
                    pdfAssetId: page.pdfAssetId!,
                    pdfPageIndex: page.pdfPageIndex!,
                  );
              if (exactPdfTile == null) {
                if (fallbackPdfTile == null) {
                  _requestPdfTileRender(
                    cache: activePdfCache,
                    page: page,
                    pixelRatio: pixelRatio,
                  );
                } else {
                  _queueDebouncedPdfRender(
                    cache: activePdfCache,
                    page: page,
                    pixelRatio: pixelRatio,
                  );
                }
              }
            }

            final pageImageSignature = Object.hashAll(
              page.content.images.map(
                (item) => identityHashCode(decodedImages[item.assetId]),
              ),
            );
            final cached = hasHiddenElements
                ? null
                : _pageCache.getIfValid(
                    page.pageId,
                    page.contentRevision,
                    pixelRatio,
                  );
            if (!hasHiddenElements && cached == null) {
              if (!page.isPdfPage) {
                _ensureRasterized(
                  page: page,
                  pixelRatio: pixelRatio,
                  paperColor: colors.paperBase,
                  ruleColor: colors.paperRuleLine,
                  themeSignature: themeSignature,
                  decodedImages: decodedImages,
                  imageSignature: pageImageSignature,
                );
              } else if (exactPdfTile != null && !exactPdfTile.isDisposed) {
                _ensureRasterized(
                  page: page,
                  pixelRatio: pixelRatio,
                  paperColor: colors.paperBase,
                  ruleColor: colors.paperRuleLine,
                  themeSignature: themeSignature,
                  pdfBackgroundImage: exactPdfTile.image,
                  decodedImages: decodedImages,
                  imageSignature: pageImageSignature,
                );
              }
            }

            final activeStrokeForPage = state.activeStrokePageId == page.pageId
                ? state.activeStroke
                : null;
            final activeShapeForPage = state.activeStrokePageId == page.pageId
                ? state.activeShapePreview
                : null;
            final activeLassoPathForPage =
                state.activeLassoPageId == page.pageId
                    ? state.activeLassoPathPt
                    : const <Offset>[];
            final lassoSelectionForPage =
                state.lassoSelection?.pageId == page.pageId
                    ? state.lassoSelection
                    : null;
            final fallbackPdfImage =
                (fallbackPdfTile != null && !fallbackPdfTile.isDisposed)
                    ? fallbackPdfTile.image
                    : null;

            pageWidgets.add(
              Positioned(
                left: layout.transform.pageOriginPx.dx,
                top: layout.transform.pageOriginPx.dy,
                width: page.sizePt.width * layout.transform.scale,
                height: page.sizePt.height * layout.transform.scale,
                // Keep the drop shadow outside RepaintBoundary so live stylus
                // repaints never re-blur the A4 shadow, while keeping the
                // committed layer and active stroke inside one boundary so
                // ActiveStrokePainter's BlendMode.multiply composites onto
                // real paper/ink pixels.
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    boxShadow: <BoxShadow>[
                      BoxShadow(
                        color: shadowColor.withValues(alpha: 0.14),
                        blurRadius: 16,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: RepaintBoundary(
                    key: ValueKey<String>('page_boundary_${page.pageId}'),
                    child: Stack(
                      fit: StackFit.expand,
                      children: <Widget>[
                        if (cached != null)
                          RawImage(
                            image: cached.image,
                            fit: BoxFit.fill,
                            filterQuality: FilterQuality.medium,
                          )
                        else
                          CustomPaint(
                            painter: _FallbackCommittedPagePainter(
                              page: page,
                              paperColor: colors.paperBase,
                              ruleColor: colors.paperRuleLine,
                              scale: layout.transform.scale,
                              pdfBackgroundImage: fallbackPdfImage,
                              decodedImages: decodedImages,
                              hiddenStrokeIds: hiddenStrokeIds,
                              hiddenShapeIds: hiddenShapeIds,
                              hiddenTextBoxIds: hiddenTextBoxIds,
                              hiddenImageIds: hiddenImageIds,
                            ),
                          ),
                        if (activeStrokeForPage != null ||
                            activeShapeForPage != null)
                          CustomPaint(
                            painter: ActiveStrokePainter(
                              activeStroke: activeStrokeForPage,
                              activeShape: activeShapeForPage,
                              scale: layout.transform.scale,
                            ),
                          ),
                        if (activeLassoPathForPage.isNotEmpty ||
                            lassoSelectionForPage != null)
                          CustomPaint(
                            painter: LassoOverlayPainter(
                              pageContent: page.content,
                              activePathPt: activeLassoPathForPage,
                              selection: lassoSelectionForPage,
                              preview: lassoSelectionForPage != null
                                  ? _lassoPreview
                                  : null,
                              scale: layout.transform.scale,
                              accentColor: colors.primary,
                              fillColor:
                                  colors.primarySoft.withValues(alpha: 0.35),
                              decodedImages: decodedImages,
                              placeholderBorderColor: colors.paperRuleLine,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          }

          final lassoLayout = state.lassoSelection == null
              ? null
              : layoutById[state.lassoSelection!.pageId];
          final textBoxLayout = state.editingTextBoxPageId == null
              ? null
              : layoutById[state.editingTextBoxPageId!];
          final selectedImageLayout = state.selectedImagePageId == null
              ? null
              : layoutById[state.selectedImagePageId!];
          ImageElement? selectedImageElement;
          if (selectedImageLayout != null && state.selectedImageId != null) {
            for (final item in selectedImageLayout.page.content.images) {
              if (item.id == state.selectedImageId) {
                selectedImageElement = item;
                break;
              }
            }
          }

          return Stack(
            fit: StackFit.expand,
            children: <Widget>[
              Focus(
                focusNode: _focusNode,
                autofocus: true,
                onFocusChange: (hasFocus) {
                  if (!hasFocus && _spaceKeyPressed) {
                    _spaceKeyPressed = false;
                  }
                },
                onKeyEvent: _handleKeyEvent,
                child: Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: (event) =>
                      _handlePointerDown(event, state, controller, layouts),
                  onPointerMove: (event) =>
                      _handlePointerMove(event, controller, layouts),
                  onPointerUp: (event) => _handlePointerUp(event, controller),
                  onPointerCancel: (event) =>
                      _handlePointerCancel(event, controller),
                  onPointerSignal: _handlePointerSignal,
                  child: ColoredBox(
                    color: colors.desk,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: pageWidgets,
                    ),
                  ),
                ),
              ),
              if (lassoLayout != null && state.lassoSelection != null)
                Positioned.fill(
                  child: LassoSelectionOverlay(
                    selection: state.lassoSelection!,
                    pageOriginPx: lassoLayout.transform.pageOriginPx,
                    scale: lassoLayout.transform.scale,
                    onPreviewChanged: (preview) {
                      setState(() => _lassoPreview = preview);
                    },
                    onMoveCommit: controller.moveLassoSelection,
                    onScaleCommit: (anchor, factor) =>
                        controller.scaleLassoSelection(
                      anchorPt: anchor,
                      scaleFactor: factor,
                    ),
                    onRecolor: controller.recolorLassoSelection,
                    onDuplicate: controller.duplicateLassoSelection,
                    onDelete: controller.deleteLassoSelection,
                    onClear: controller.clearLassoSelection,
                  ),
                ),
              if (textBoxLayout != null && state.editingTextBox != null)
                Positioned.fill(
                  child: TextBoxEditOverlay(
                    textBox: state.editingTextBox!,
                    pageSizePt: textBoxLayout.page.sizePt.toSize,
                    pageOriginPx: textBoxLayout.transform.pageOriginPx,
                    scale: textBoxLayout.transform.scale,
                    onChanged: controller.updateEditingTextBox,
                    onCommit: controller.commitEditingTextBox,
                    onDelete: controller.deleteEditingTextBox,
                  ),
                ),
              if (selectedImageLayout != null && selectedImageElement != null)
                Positioned.fill(
                  child: ImageTransformOverlay(
                    imageElement: selectedImageElement,
                    decodedImage: decodedImages[selectedImageElement.assetId],
                    pageOriginPx: selectedImageLayout.transform.pageOriginPx,
                    scale: selectedImageLayout.transform.scale,
                    onPreviewChanged: (preview) {
                      setState(() => _imagePreview = preview);
                    },
                    onCommit: (updated) => controller.commitImageTransform(
                      pageId: selectedImageLayout.page.pageId,
                      updated: updated,
                    ),
                    onDuplicate: controller.duplicateSelectedImage,
                    onDelete: controller.deleteSelectedImage,
                    onClear: controller.clearImageSelection,
                  ),
                ),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: AnimatedSwitcher(
                  duration: animDuration,
                  layoutBuilder: (currentChild, previousChildren) {
                    return Stack(
                      alignment: Alignment.topCenter,
                      children: <Widget>[
                        ...previousChildren,
                        ?currentChild,
                      ],
                    );
                  },
                  child: state.focusMode
                      ? const SizedBox.shrink()
                      : EditorTopNavBar(
                          key: const ValueKey<String>('editor_top_nav'),
                          title: state.notebookTitle,
                          hasPdfPages: state.hasPdfPages,
                          isSaving: state.isSaving,
                          stylusOnlyMode: state.stylusOnlyMode,
                          themeMode: state.themeMode,
                          focusMode: state.focusMode,
                          onBackToLibrary: widget.onBackToLibrary == null
                              ? null
                              : () => unawaited(_handleBackToLibrary()),
                          onOpenPageOverview: () => unawaited(
                            _handleOpenPageOverview(currentPageNumber - 1),
                          ),
                          onExportBackup: (widget.onExportNotebook != null &&
                                  (widget.notebookId ?? state.notebookId) !=
                                      null)
                              ? () => unawaited(_handleExportBackup())
                              : null,
                          onExportPdf: (widget.onExportPdf != null &&
                                  (widget.notebookId ?? state.notebookId) !=
                                      null)
                              ? () => unawaited(_handleExportPdf())
                              : null,
                          onToggleStylusOnly: controller.toggleStylusOnlyMode,
                          onCycleThemeMode: controller.cycleThemeMode,
                          onToggleFocusMode: () {
                            setState(() => _isEraserPopoverOpen = false);
                            controller.toggleFocusMode();
                          },
                        ),
                ),
              ),
              Positioned.fill(
                child: SafeArea(
                  child: AnimatedSwitcher(
                    duration: animDuration,
                    layoutBuilder: (currentChild, previousChildren) {
                      return Stack(
                        fit: StackFit.expand,
                        children: <Widget>[
                          ...previousChildren,
                          ?currentChild,
                        ],
                      );
                    },
                    child: state.focusMode
                        ? Align(
                            key: const ValueKey<String>('focus_restore_pill'),
                            alignment: Alignment.topRight,
                            child: Padding(
                              padding: const EdgeInsets.only(top: 12, right: 16),
                              child: _FocusRestorePill(
                                colors: colors,
                                onTap: controller.toggleFocusMode,
                              ),
                            ),
                          )
                        : Padding(
                            key: ValueKey<String>(
                              'floating_pill_${state.toolbarDock.name}',
                            ),
                            padding: const EdgeInsets.fromLTRB(16, 64, 16, 72),
                            child: Align(
                              alignment: switch (state.toolbarDock) {
                                ToolbarDock.top => Alignment.topCenter,
                                ToolbarDock.left => Alignment.centerLeft,
                                ToolbarDock.right => Alignment.centerRight,
                              },
                              child: FloatingPillToolbar(
                                state: state,
                                controller: controller,
                                isEraserPopoverOpen: _isEraserPopoverOpen,
                                onEraserPopoverChanged: (isOpen) {
                                  if (_isEraserPopoverOpen != isOpen) {
                                    setState(() => _isEraserPopoverOpen = isOpen);
                                  }
                                },
                                onInsertImage: () => unawaited(
                                  _handleInsertImage(currentPageNumber - 1),
                                ),
                              ),
                            ),
                          ),
                  ),
                ),
              ),
              Positioned(
                right: 16,
                bottom: 16,
                child: SafeArea(
                  top: false,
                  left: false,
                  child: _ZoomAndPagePill(
                    zoomPercent: (_viewport.scale * 100).round(),
                    currentPage: currentPageNumber,
                    totalPages: state.pages.length,
                    colors: colors,
                    onResetZoom: _viewport.resetView,
                    onAddPage: () => unawaited(_handleAddPage()),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _PageLayout {
  const _PageLayout({
    required this.index,
    required this.page,
    required this.transform,
  });

  final int index;
  final EditorPageState page;
  final PageCoordinateTransform transform;
}

class _DebouncedPdfRequest {
  const _DebouncedPdfRequest({
    required this.key,
    required this.cache,
    required this.page,
    required this.pixelRatio,
  });

  final String key;
  final PdfPageTileCache cache;
  final EditorPageState page;
  final double pixelRatio;
}

class _FallbackCommittedPagePainter extends CustomPainter {
  const _FallbackCommittedPagePainter({
    required this.page,
    required this.paperColor,
    required this.ruleColor,
    required this.scale,
    this.pdfBackgroundImage,
    this.decodedImages = const <String, ui.Image>{},
    this.hiddenStrokeIds = const <String>{},
    this.hiddenShapeIds = const <String>{},
    this.hiddenTextBoxIds = const <String>{},
    this.hiddenImageIds = const <String>{},
  });

  final EditorPageState page;
  final Color paperColor;
  final Color ruleColor;
  final double scale;
  final ui.Image? pdfBackgroundImage;
  final Map<String, ui.Image> decodedImages;
  final Set<String> hiddenStrokeIds;
  final Set<String> hiddenShapeIds;
  final Set<String> hiddenTextBoxIds;
  final Set<String> hiddenImageIds;

  @override
  void paint(Canvas canvas, Size size) {
    if (!scale.isFinite || scale <= 0) return;
    canvas.save();
    canvas.scale(scale, scale);
    CommittedPageRenderer.paintToCanvas(
      canvas,
      page,
      paperColor: paperColor,
      ruleColor: ruleColor,
      pdfBackgroundImage: pdfBackgroundImage,
      decodedImages: decodedImages,
      hiddenStrokeIds: hiddenStrokeIds,
      hiddenShapeIds: hiddenShapeIds,
      hiddenTextBoxIds: hiddenTextBoxIds,
      hiddenImageIds: hiddenImageIds,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _FallbackCommittedPagePainter oldDelegate) {
    return oldDelegate.page != page ||
        oldDelegate.paperColor != paperColor ||
        oldDelegate.ruleColor != ruleColor ||
        oldDelegate.scale != scale ||
        !identical(oldDelegate.pdfBackgroundImage, pdfBackgroundImage) ||
        oldDelegate.hiddenStrokeIds.length != hiddenStrokeIds.length ||
        oldDelegate.hiddenShapeIds.length != hiddenShapeIds.length ||
        oldDelegate.hiddenTextBoxIds.length != hiddenTextBoxIds.length ||
        oldDelegate.hiddenImageIds.length != hiddenImageIds.length ||
        !identical(oldDelegate.decodedImages, decodedImages);
  }
}

class _FocusRestorePill extends StatelessWidget {
  const _FocusRestorePill({
    required this.colors,
    required this.onTap,
  });

  final NoteEieiColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
        child: Tooltip(
          message: 'Exit Focus Mode',
          child: Semantics(
            button: true,
            label: 'Exit Focus Mode',
            child: Material(
              color: colors.pillBackground,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
                side: BorderSide(color: colors.border, width: 1),
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(18),
                onTap: onTap,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minWidth: _kMinTouchTarget,
                    minHeight: _kMinTouchTarget,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(
                          Icons.fullscreen_exit_rounded,
                          size: 20,
                          color: colors.primary,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'Exit Focus',
                          style: textTheme.labelMedium?.copyWith(
                            color: colors.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ZoomAndPagePill extends StatelessWidget {
  const _ZoomAndPagePill({
    required this.zoomPercent,
    required this.currentPage,
    required this.totalPages,
    required this.colors,
    required this.onResetZoom,
    required this.onAddPage,
  });

  final int zoomPercent;
  final int currentPage;
  final int totalPages;
  final NoteEieiColors colors;
  final VoidCallback onResetZoom;
  final VoidCallback onAddPage;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final textTheme = theme.textTheme;
    final shadowColor = theme.shadowColor;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: shadowColor.withValues(alpha: 0.10),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: colors.pillBackground,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: colors.border, width: 1),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Tooltip(
                  message: 'Reset Zoom',
                  child: Semantics(
                    button: true,
                    label: 'Reset zoom, currently $zoomPercent percent',
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        borderRadius: const BorderRadius.horizontal(
                          left: Radius.circular(18),
                        ),
                        onTap: onResetZoom,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(
                            minWidth: _kMinTouchTarget,
                            minHeight: _kMinTouchTarget,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: Center(
                              widthFactor: 1.0,
                              heightFactor: 1.0,
                              child: Text(
                                '$zoomPercent%',
                                style: textTheme.labelMedium?.copyWith(
                                  color: colors.textPrimary,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Container(width: 1, height: 22, color: colors.border),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Semantics(
                    label: 'Page $currentPage of $totalPages',
                    child: Text(
                      '$currentPage / $totalPages',
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.textMuted,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                Container(width: 1, height: 22, color: colors.border),
                Tooltip(
                  message: 'Add Page',
                  child: Semantics(
                    button: true,
                    label: 'Add Page',
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        borderRadius: const BorderRadius.horizontal(
                          right: Radius.circular(18),
                        ),
                        onTap: onAddPage,
                        child: SizedBox(
                          width: _kMinTouchTarget,
                          height: _kMinTouchTarget,
                          child: Center(
                            child: Icon(
                              Icons.note_add_outlined,
                              size: 20,
                              color: colors.primary,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
