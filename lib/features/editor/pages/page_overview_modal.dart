import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/page_elements.dart';
import '../../../core/storage/asset_store.dart';
import '../../../core/storage/storage_providers.dart';
import '../../../core/theme/app_theme.dart';
import '../canvas/template_paper_painter.dart';
import '../pdf/pdf_document_service.dart';
import '../pdf/pdf_page_tile_cache.dart';
import '../state/editor_controller.dart';

const double _kMinTouchTarget = 44.0;
const double _kModalMaxWidth = 960.0;
const double _kModalMaxHeightFactor = 0.88;
const double _kGridPadding = 16.0;
const double _kGridSpacing = 12.0;
const double _kCardPadding = 8.0;
const double _kSingleRowThreshold = 236.0;
const int _kMaxThumbnailDimensionPx = 320;
const int _kMaxOverviewCachedThumbnails = 24;
const double _kThumbnailPixelRatio = 0.5;
const Duration _kDialogAnimDuration = Duration(milliseconds: 180);
const Duration _kHoverAnimDuration = Duration(milliseconds: 120);

const List<PaperTemplate> _kLightToneTemplates = <PaperTemplate>[
  PaperTemplate.blank,
  PaperTemplate.ruled,
  PaperTemplate.grid,
  PaperTemplate.dotted,
];

/// Responsive modal showing live page thumbnails with insert, duplicate,
/// delete (guarded against removing the sole remaining page), and reorder controls.
class PageOverviewModal extends StatefulWidget {
  const PageOverviewModal({
    super.key,
    required this.pages,
    required this.currentPageIndex,
    required this.onSelectPage,
    required this.onInsertAfter,
    required this.onDuplicate,
    required this.onDelete,
    required this.onReorder,
    this.onClose,
    this.pdfBackgroundImages = const <String, ui.Image>{},
    this.onRequestPdfThumbnail,
  });

  final List<EditorPageState> pages;
  final int currentPageIndex;
  final ValueChanged<int> onSelectPage;
  final Future<void> Function(int afterIndex, PaperTemplate template)
      onInsertAfter;
  final Future<void> Function(String pageId) onDuplicate;
  final Future<void> Function(String pageId) onDelete;
  final Future<void> Function(List<String> orderedPageIds) onReorder;
  final VoidCallback? onClose;
  final Map<String, ui.Image> pdfBackgroundImages;
  final void Function(EditorPageState page)? onRequestPdfThumbnail;

  @override
  State<PageOverviewModal> createState() => _PageOverviewModalState();

  /// Opens a live-connected [PageOverviewModal] backed by [editorControllerProvider].
  ///
  /// Returns the selected 0-based page index if the user taps a thumbnail,
  /// or `null` if dismissed.
  static Future<int?> show(
    BuildContext context, {
    int currentPageIndex = 0,
  }) {
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final barrierColor = Theme.of(context).shadowColor.withValues(alpha: 0.45);
    return showGeneralDialog<int>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss Page Overview',
      barrierColor: barrierColor,
      transitionDuration:
          disableAnimations ? Duration.zero : _kDialogAnimDuration,
      pageBuilder: (dialogContext, _, _) {
        final viewportHeight = MediaQuery.sizeOf(dialogContext).height;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: _kModalMaxWidth,
                  maxHeight: viewportHeight * _kModalMaxHeightFactor,
                ),
                child: _ConnectedPageOverviewModal(
                  initialPageIndex: currentPageIndex,
                ),
              ),
            ),
          ),
        );
      },
      transitionBuilder: (dialogContext, animation, _, child) {
        if (MediaQuery.disableAnimationsOf(dialogContext)) {
          return child;
        }
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.97, end: 1.0).animate(curved),
            child: child,
          ),
        );
      },
    );
  }

}

class _PageOverviewModalState extends State<PageOverviewModal> {
  String? _errorMessage;

  Future<void> _runPageMutation(
    Future<void> Function() action, {
    required String errorMessage,
  }) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final theme = Theme.of(context);
    final colors = theme.extension<NoteEieiColors>()!;
    final textStyle = theme.textTheme.bodyMedium?.copyWith(
      color: colors.onPrimary,
    );
    try {
      await action();
      if (mounted && _errorMessage != null) {
        setState(() => _errorMessage = null);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _errorMessage = errorMessage);
        return;
      }
      if (messenger == null || !messenger.mounted) return;
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            backgroundColor: colors.destructive,
            content: Text(errorMessage, style: textStyle),
          ),
        );
    }
  }

  Future<void> _handleInsertAfter(int index) async {
    final chosen = await _showAppDialog<PaperTemplate>(
      context: context,
      builder: (_) => _TemplatePickerDialog(pageNumber: index + 1),
    );
    if (chosen == null || !mounted) return;
    await _runPageMutation(
      () => widget.onInsertAfter(index, chosen),
      errorMessage: 'Could not insert page. Please try again.',
    );
  }

  Future<void> _handleDuplicate(String pageId) async {
    await _runPageMutation(
      () => widget.onDuplicate(pageId),
      errorMessage: 'Could not duplicate page. Please try again.',
    );
  }

  Future<void> _handleDelete(EditorPageState page, int index) async {
    if (widget.pages.length <= 1) return;
    final confirmed = await _showAppDialog<bool>(
      context: context,
      builder: (_) => _DeletePageConfirmDialog(pageNumber: index + 1),
    );
    if (confirmed != true || !mounted) return;
    await _runPageMutation(
      () => widget.onDelete(page.pageId),
      errorMessage: 'Could not delete page. Please try again.',
    );
  }

  Future<void> _handleReorder(List<String> orderedPageIds) async {
    await _runPageMutation(
      () => widget.onReorder(orderedPageIds),
      errorMessage: 'Could not reorder pages. Please try again.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final pages = widget.pages;
    final theme = Theme.of(context);
    final colors = theme.extension<NoteEieiColors>()!;
    final textTheme = theme.textTheme;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final hoverDuration =
        disableAnimations ? Duration.zero : _kHoverAnimDuration;
    final pageCountLabel =
        pages.length == 1 ? '1 page' : '${pages.length} pages';
    final safeCurrentIndex =
        pages.isEmpty ? -1 : widget.currentPageIndex.clamp(0, pages.length - 1);
    final errorMessage = _errorMessage;

    return Material(
      color: colors.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: colors.border, width: 1),
      ),
      child: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 10, 10),
            child: Row(
              children: <Widget>[
                Icon(
                  Icons.grid_view_rounded,
                  size: 20,
                  color: colors.primary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Row(
                    children: <Widget>[
                      Flexible(
                        child: Text(
                          'Page Overview',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.titleMedium?.copyWith(
                            color: colors.textPrimary,
                            fontSize: 17,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        pageCountLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodySmall?.copyWith(
                          color: colors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Close Page Overview',
                  onPressed:
                      widget.onClose ?? () => Navigator.of(context).maybePop(),
                  constraints: const BoxConstraints.tightFor(
                    width: _kMinTouchTarget,
                    height: _kMinTouchTarget,
                  ),
                  style: IconButton.styleFrom(
                    minimumSize: const Size(_kMinTouchTarget, _kMinTouchTarget),
                    padding: EdgeInsets.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    foregroundColor: colors.textPrimary,
                  ),
                  icon: const Icon(Icons.close_rounded, size: 22),
                ),
              ],
            ),
          ),
          Divider(height: 1, thickness: 1, color: colors.border),
          if (errorMessage != null)
            _InlineErrorBanner(
              message: errorMessage,
              colors: colors,
              onDismiss: () => setState(() => _errorMessage = null),
            ),
          Expanded(
            child: pages.isEmpty
                ? Center(
                    child: Text(
                      'No pages available',
                      style: textTheme.bodyMedium?.copyWith(
                        color: colors.textMuted,
                      ),
                    ),
                  )
                : LayoutBuilder(
                    builder: (context, constraints) {
                      final availableWidth = math.max(
                        0.0,
                        constraints.maxWidth - _kGridPadding * 2,
                      );
                      final crossAxisCount = availableWidth >= 820
                          ? 3
                          : availableWidth >= 380
                              ? 2
                              : 1;
                      final cardWidth = (availableWidth -
                              (crossAxisCount - 1) * _kGridSpacing) /
                          crossAxisCount;
                      final useSingleActionRow =
                          (cardWidth - _kCardPadding * 2) >=
                              _kSingleRowThreshold;
                      final thumbHeight = useSingleActionRow ? 184.0 : 152.0;
                      final actionHeight = useSingleActionRow
                          ? _kMinTouchTarget
                          : _kMinTouchTarget * 2 + 4.0;
                      final mainAxisExtent =
                          _kCardPadding * 2 + 8.0 + thumbHeight + actionHeight + 6.0;

                      return GridView.builder(
                        padding: const EdgeInsets.all(_kGridPadding),
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: crossAxisCount,
                          crossAxisSpacing: _kGridSpacing,
                          mainAxisSpacing: _kGridSpacing,
                          mainAxisExtent: mainAxisExtent,
                        ),
                        itemCount: pages.length,
                        itemBuilder: (context, index) {
                          final page = pages[index];
                          final isCurrent = index == safeCurrentIndex;
                          final canMoveEarlier = index > 0;
                          final canMoveLater = index < pages.length - 1;
                          final canDelete = pages.length > 1;
                          final pdfImage = page.isPdfPage
                              ? widget.pdfBackgroundImages[page.pageId]
                              : null;
                          if (page.isPdfPage && pdfImage == null) {
                            widget.onRequestPdfThumbnail?.call(page);
                          }

                          return _PageThumbnailCard(
                            key: ValueKey<String>('page_card_${page.pageId}'),
                            page: page,
                            pdfBackgroundImage: pdfImage,
                            index: index,
                            totalPages: pages.length,
                            isCurrent: isCurrent,
                            canMoveEarlier: canMoveEarlier,
                            canMoveLater: canMoveLater,
                            canDelete: canDelete,
                            useSingleActionRow: useSingleActionRow,
                            hoverDuration: hoverDuration,
                            colors: colors,
                            shadowColor: theme.shadowColor,
                            onSelect: () => widget.onSelectPage(index),
                            onInsertAfter: () =>
                                unawaited(_handleInsertAfter(index)),
                            onDuplicate: () => unawaited(
                              _handleDuplicate(page.pageId),
                            ),
                            onDelete: () => unawaited(
                              _handleDelete(page, index),
                            ),
                            onMoveEarlier: () => unawaited(
                              _handleReorder(
                                _swapOrder(pages, index, index - 1),
                              ),
                            ),
                            onMoveLater: () => unawaited(
                              _handleReorder(
                                _swapOrder(pages, index, index + 1),
                              ),
                            ),
                            onAcceptDrop: (fromIndex) => unawaited(
                              _handleReorder(
                                _moveOrder(pages, fromIndex, index),
                              ),
                            ),
                          );
                        },
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _InlineErrorBanner extends StatelessWidget {
  const _InlineErrorBanner({
    required this.message,
    required this.colors,
    required this.onDismiss,
  });

  final String message;
  final NoteEieiColors colors;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Semantics(
      liveRegion: true,
      child: Container(
        key: const ValueKey<String>('page_overview_error_banner'),
        width: double.infinity,
        color: colors.destructive,
        padding: const EdgeInsets.fromLTRB(16, 4, 6, 4),
        child: Row(
          children: <Widget>[
            Icon(
              Icons.error_outline_rounded,
              size: 20,
              color: colors.onPrimary,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                style: textTheme.bodyMedium?.copyWith(
                  color: colors.onPrimary,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            const SizedBox(width: 6),
            IconButton(
              tooltip: 'Dismiss error',
              onPressed: onDismiss,
              constraints: const BoxConstraints.tightFor(
                width: _kMinTouchTarget,
                height: _kMinTouchTarget,
              ),
              style: IconButton.styleFrom(
                minimumSize: const Size(_kMinTouchTarget, _kMinTouchTarget),
                padding: EdgeInsets.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                foregroundColor: colors.onPrimary,
              ),
              icon: const Icon(Icons.close_rounded, size: 20),
            ),
          ],
        ),
      ),
    );
  }
}

class _ConnectedPageOverviewModal extends ConsumerStatefulWidget {
  const _ConnectedPageOverviewModal({required this.initialPageIndex});

  final int initialPageIndex;

  @override
  ConsumerState<_ConnectedPageOverviewModal> createState() =>
      _ConnectedPageOverviewModalState();
}

class _ConnectedPageOverviewModalState
    extends ConsumerState<_ConnectedPageOverviewModal> {
  String? _activePageId;
  PdfPageTileCache? _pdfTileCache;
  AssetStore? _pdfCacheAssetStore;
  PdfDocumentService? _pdfCacheService;
  final List<CachedPdfTile> _pendingTileDisposals = <CachedPdfTile>[];
  final Set<String> _pendingThumbnailKeys = <String>{};
  final Set<String> _failedThumbnailKeys = <String>{};
  Set<String> _currentPageIds = <String>{};
  bool _disposed = false;
  bool _disposalFlushScheduled = false;

  @override
  void initState() {
    super.initState();
    final pages = ref.read(editorControllerProvider).pages;
    if (pages.isNotEmpty) {
      final clamped = widget.initialPageIndex.clamp(0, pages.length - 1);
      _activePageId = pages[clamped].pageId;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _pendingThumbnailKeys.clear();
    _failedThumbnailKeys.clear();
    _flushPendingTileDisposals();
    final cache = _pdfTileCache;
    _pdfTileCache = null;
    _pdfCacheAssetStore = null;
    _pdfCacheService = null;
    if (cache != null) {
      unawaited(cache.disposeAll());
    }
    super.dispose();
  }

  void _scheduleTileDisposal(List<CachedPdfTile> tiles) {
    if (tiles.isEmpty) return;
    _pendingTileDisposals.addAll(tiles);
    if (_disposalFlushScheduled) return;
    _disposalFlushScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _disposalFlushScheduled = false;
      _flushPendingTileDisposals();
    });
  }

  void _flushPendingTileDisposals() {
    if (_pendingTileDisposals.isEmpty) return;
    final tiles = List<CachedPdfTile>.of(_pendingTileDisposals);
    _pendingTileDisposals.clear();
    for (final tile in tiles) {
      tile.dispose();
    }
  }

  void _disposePdfTileCache() {
    _pendingThumbnailKeys.clear();
    _failedThumbnailKeys.clear();
    final cache = _pdfTileCache;
    _pdfTileCache = null;
    _pdfCacheAssetStore = null;
    _pdfCacheService = null;
    if (cache != null) {
      _scheduleTileDisposal(cache.takeAll());
      unawaited(cache.disposeAll());
    }
  }

  String _thumbnailKey(EditorPageState page) =>
      '${page.pageId}:${page.pdfAssetId}:${page.pdfPageIndex}';

  void _requestThumbnail(PdfPageTileCache cache, EditorPageState page) {
    final key = _thumbnailKey(page);
    if (_pendingThumbnailKeys.contains(key) ||
        _failedThumbnailKeys.contains(key)) {
      return;
    }
    _pendingThumbnailKeys.add(key);

    final pageId = page.pageId;
    final replacedTiles = <CachedPdfTile>[];
    cache
        .ensureRendered(
      page: page,
      pixelRatio: _kThumbnailPixelRatio,
      lowPriority: true,
      isStillBuffered: () =>
          !_disposed &&
          identical(_pdfTileCache, cache) &&
          _currentPageIds.contains(pageId),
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
      final wasPending = _pendingThumbnailKeys.remove(key);
      if (_disposed || !identical(_pdfTileCache, cache)) {
        return;
      }
      if (tile == null) {
        if (wasPending && _currentPageIds.contains(pageId)) {
          _failedThumbnailKeys.add(key);
        }
        return;
      }
      _failedThumbnailKeys.remove(key);
      if (mounted && _currentPageIds.contains(pageId)) {
        setState(() {});
      }
    });
  }

  int _resolveCurrentIndex(List<EditorPageState> pages) {
    if (pages.isEmpty) return 0;
    final activeId = _activePageId;
    if (activeId != null) {
      final liveIndex = pages.indexWhere((page) => page.pageId == activeId);
      if (liveIndex != -1) return liveIndex;
    }
    return widget.initialPageIndex.clamp(0, pages.length - 1);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(editorControllerProvider);
    final controller = ref.read(editorControllerProvider.notifier);
    final hasAnyPdfPage = state.pages.any((page) => page.isPdfPage);
    _currentPageIds = <String>{for (final page in state.pages) page.pageId};

    PdfPageTileCache? activeCache;
    if (hasAnyPdfPage) {
      final assetStore = ref.watch(assetStoreProvider).valueOrNull;
      final pdfService = ref.watch(pdfDocumentServiceProvider);
      if (assetStore != null) {
        if (_pdfTileCache == null ||
            !identical(_pdfCacheAssetStore, assetStore) ||
            !identical(_pdfCacheService, pdfService)) {
          _disposePdfTileCache();
          _pdfCacheAssetStore = assetStore;
          _pdfCacheService = pdfService;
          _pdfTileCache = PdfPageTileCache(
            assetStore: assetStore,
            pdfService: pdfService,
            maxTileDimensionPx: _kMaxThumbnailDimensionPx,
            maxCachedTiles: _kMaxOverviewCachedThumbnails,
          );
        }
        activeCache = _pdfTileCache;
      }
    } else if (_pdfTileCache != null) {
      _disposePdfTileCache();
    }

    final pdfBackgroundImages = <String, ui.Image>{};
    if (activeCache != null) {
      _scheduleTileDisposal(activeCache.takeOutside(_currentPageIds));
      _pendingThumbnailKeys.removeWhere(
        (key) => !_currentPageIds.contains(key.split(':').first),
      );
      _failedThumbnailKeys.removeWhere(
        (key) => !_currentPageIds.contains(key.split(':').first),
      );
      for (final page in state.pages) {
        if (!page.isPdfPage) continue;
        final tile = activeCache.getBestAvailable(
          page.pageId,
          pdfAssetId: page.pdfAssetId!,
          pdfPageIndex: page.pdfPageIndex!,
        );
        if (tile != null && !tile.isDisposed) {
          pdfBackgroundImages[page.pageId] = tile.image;
        }
      }
    }

    return PageOverviewModal(
      pages: state.pages,
      currentPageIndex: _resolveCurrentIndex(state.pages),
      pdfBackgroundImages: pdfBackgroundImages,
      onRequestPdfThumbnail: activeCache == null
          ? null
          : (page) => _requestThumbnail(activeCache!, page),
      onSelectPage: (index) => Navigator.of(context).pop(index),
      onClose: () => Navigator.of(context).pop(),
      onInsertAfter: (afterIndex, template) => controller.insertPageAfter(
        afterIndex: afterIndex,
        template: template,
      ),
      onDuplicate: controller.duplicatePage,
      onDelete: controller.deletePage,
      onReorder: controller.reorderPages,
    );
  }
}

class _PageThumbnailCard extends StatelessWidget {
  const _PageThumbnailCard({
    super.key,
    required this.page,
    this.pdfBackgroundImage,
    required this.index,
    required this.totalPages,
    required this.isCurrent,
    required this.canMoveEarlier,
    required this.canMoveLater,
    required this.canDelete,
    required this.useSingleActionRow,
    required this.hoverDuration,
    required this.colors,
    required this.shadowColor,
    required this.onSelect,
    required this.onInsertAfter,
    required this.onDuplicate,
    required this.onDelete,
    required this.onMoveEarlier,
    required this.onMoveLater,
    required this.onAcceptDrop,
  });

  final EditorPageState page;
  final ui.Image? pdfBackgroundImage;
  final int index;
  final int totalPages;
  final bool isCurrent;
  final bool canMoveEarlier;
  final bool canMoveLater;
  final bool canDelete;
  final bool useSingleActionRow;
  final Duration hoverDuration;
  final NoteEieiColors colors;
  final Color shadowColor;
  final VoidCallback onSelect;
  final VoidCallback onInsertAfter;
  final VoidCallback onDuplicate;
  final VoidCallback onDelete;
  final VoidCallback onMoveEarlier;
  final VoidCallback onMoveLater;
  final ValueChanged<int> onAcceptDrop;

  @override
  Widget build(BuildContext context) {
    final pageNumber = index + 1;
    final aspectRatio = page.sizePt.height > 0
        ? page.sizePt.width / page.sizePt.height
        : 1.0;

    return DragTarget<int>(
      onWillAcceptWithDetails: (details) =>
          details.data != index &&
          details.data >= 0 &&
          details.data < totalPages,
      onAcceptWithDetails: (details) => onAcceptDrop(details.data),
      builder: (context, candidateData, _) {
        final isDragTarget = candidateData.isNotEmpty;
        final cardBorderColor = isDragTarget
            ? colors.accent
            : isCurrent
                ? colors.primary
                : colors.border;
        final cardColor = isDragTarget
            ? colors.primarySoft
            : colors.surfaceAlt;

        final previewBox = _PagePreviewSurface(
          thumbKey: ValueKey<String>('page_thumb_${page.pageId}'),
          page: page,
          pdfBackgroundImage: pdfBackgroundImage,
          pageNumber: pageNumber,
          isCurrent: isCurrent,
          colors: colors,
          shadowColor: shadowColor,
        );

        final draggablePreview = LongPressDraggable<int>(
          data: index,
          feedback: Material(
            type: MaterialType.transparency,
            child: SizedBox(
              width: 120,
              height: 120 / aspectRatio.clamp(0.5, 2.0),
              child: _PagePreviewSurface(
                page: page,
                pdfBackgroundImage: pdfBackgroundImage,
                pageNumber: pageNumber,
                isCurrent: true,
                colors: colors,
                shadowColor: shadowColor,
              ),
            ),
          ),
          childWhenDragging: Opacity(
            opacity: 0.35,
            child: previewBox,
          ),
          child: Semantics(
            button: true,
            selected: isCurrent,
            label:
                'Page $pageNumber of $totalPages${isCurrent ? ', current page' : ''}. Long press and drag to reorder.',
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: onSelect,
                child: previewBox,
              ),
            ),
          ),
        );

        return AnimatedContainer(
          duration: hoverDuration,
          padding: const EdgeInsets.all(_kCardPadding),
          decoration: BoxDecoration(
            color: cardColor,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: cardBorderColor,
              width: isDragTarget || isCurrent ? 2.0 : 1.0,
            ),
          ),
          child: Column(
            children: <Widget>[
              Expanded(
                child: Center(
                  child: AspectRatio(
                    aspectRatio: aspectRatio,
                    child: draggablePreview,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              _buildActionBar(pageNumber),
            ],
          ),
        );
      },
    );
  }

  Widget _buildActionBar(int pageNumber) {
    final moveEarlierButton = _ActionIconButton(
      tooltip: 'Move Earlier (Page $pageNumber)',
      icon: Icons.arrow_back_rounded,
      color: colors.textPrimary,
      disabledColor: colors.textMuted.withValues(alpha: 0.4),
      onPressed: canMoveEarlier ? onMoveEarlier : null,
    );
    final moveLaterButton = _ActionIconButton(
      tooltip: 'Move Later (Page $pageNumber)',
      icon: Icons.arrow_forward_rounded,
      color: colors.textPrimary,
      disabledColor: colors.textMuted.withValues(alpha: 0.4),
      onPressed: canMoveLater ? onMoveLater : null,
    );
    final insertAfterButton = _ActionIconButton(
      tooltip: 'Insert After (Page $pageNumber)',
      icon: Icons.add_rounded,
      color: colors.primary,
      disabledColor: colors.textMuted.withValues(alpha: 0.4),
      onPressed: onInsertAfter,
    );
    final duplicateButton = _ActionIconButton(
      tooltip: 'Duplicate (Page $pageNumber)',
      icon: Icons.copy_rounded,
      color: colors.textPrimary,
      disabledColor: colors.textMuted.withValues(alpha: 0.4),
      onPressed: onDuplicate,
    );
    final deleteButton = _ActionIconButton(
      tooltip: 'Delete (Page $pageNumber)',
      icon: Icons.delete_outline_rounded,
      color: colors.destructive,
      disabledColor: colors.textMuted.withValues(alpha: 0.4),
      onPressed: canDelete ? onDelete : null,
    );

    if (useSingleActionRow) {
      return SizedBox(
        height: _kMinTouchTarget,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            moveEarlierButton,
            moveLaterButton,
            insertAfterButton,
            duplicateButton,
            deleteButton,
          ],
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            moveEarlierButton,
            moveLaterButton,
          ],
        ),
        const SizedBox(height: 4),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            insertAfterButton,
            duplicateButton,
            deleteButton,
          ],
        ),
      ],
    );
  }
}

class _PagePreviewSurface extends StatelessWidget {
  const _PagePreviewSurface({
    this.thumbKey,
    required this.page,
    this.pdfBackgroundImage,
    required this.pageNumber,
    required this.isCurrent,
    required this.colors,
    required this.shadowColor,
  });

  final Key? thumbKey;
  final EditorPageState page;
  final ui.Image? pdfBackgroundImage;
  final int pageNumber;
  final bool isCurrent;
  final NoteEieiColors colors;
  final Color shadowColor;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Container(
      key: thumbKey,
      decoration: BoxDecoration(
        color: colors.paperBase,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isCurrent ? colors.primary : colors.border,
          width: isCurrent ? 2.0 : 1.0,
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: shadowColor.withValues(alpha: 0.10),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            CustomPaint(
              painter: _PageThumbnailPainter(
                page: page,
                paperColor: colors.paperBase,
                ruleColor: colors.paperRuleLine,
                pdfBackgroundImage: pdfBackgroundImage,
              ),
            ),
            Positioned(
              left: 6,
              top: 6,
              child: IgnorePointer(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: isCurrent ? colors.primary : colors.surface,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: isCurrent ? colors.primary : colors.border,
                      width: 1,
                    ),
                  ),
                  child: Text(
                    '$pageNumber',
                    style: textTheme.labelSmall?.copyWith(
                      color: isCurrent ? colors.onPrimary : colors.textPrimary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ),
            if (page.isPdfPage)
              Positioned(
                right: 6,
                top: 6,
                child: IgnorePointer(
                  child: Semantics(
                    label: 'PDF page',
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        // Alpha-blend onto surface so the badge remains opaque
                        // and high-contrast even over white PDF pages in dark mode.
                        color: Color.alphaBlend(
                          colors.primarySoft,
                          colors.surface,
                        ),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: colors.primary, width: 1),
                      ),
                      child: Text(
                        'PDF',
                        style: textTheme.labelSmall?.copyWith(
                          color: colors.textPrimary,
                          fontWeight: FontWeight.w700,
                          fontSize: 10,
                          letterSpacing: 0.4,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ActionIconButton extends StatelessWidget {
  const _ActionIconButton({
    required this.tooltip,
    required this.icon,
    required this.color,
    required this.disabledColor,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final Color color;
  final Color disabledColor;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      constraints: const BoxConstraints.tightFor(
        width: _kMinTouchTarget,
        height: _kMinTouchTarget,
      ),
      style: IconButton.styleFrom(
        minimumSize: const Size(_kMinTouchTarget, _kMinTouchTarget),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        foregroundColor: color,
        disabledForegroundColor: disabledColor,
      ),
      icon: Icon(icon, size: 20),
    );
  }
}

class _PageThumbnailPainter extends CustomPainter {
  const _PageThumbnailPainter({
    required this.page,
    required this.paperColor,
    required this.ruleColor,
    this.pdfBackgroundImage,
  });

  final EditorPageState page;
  final Color paperColor;
  final Color ruleColor;
  final ui.Image? pdfBackgroundImage;

  @override
  void paint(Canvas canvas, Size size) {
    final pageWidth = page.sizePt.width;
    final pageHeight = page.sizePt.height;
    if (!pageWidth.isFinite ||
        !pageHeight.isFinite ||
        pageWidth <= 0 ||
        pageHeight <= 0 ||
        size.width <= 0 ||
        size.height <= 0) {
      return;
    }

    final scale = math.min(size.width / pageWidth, size.height / pageHeight);
    final dx = (size.width - pageWidth * scale) * 0.5;
    final dy = (size.height - pageHeight * scale) * 0.5;

    canvas.save();
    canvas.translate(dx, dy);
    canvas.scale(scale, scale);
    CommittedPageRenderer.paintToCanvas(
      canvas,
      page,
      paperColor: paperColor,
      ruleColor: ruleColor,
      pdfBackgroundImage: pdfBackgroundImage,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _PageThumbnailPainter oldDelegate) {
    return oldDelegate.page != page ||
        oldDelegate.paperColor != paperColor ||
        oldDelegate.ruleColor != ruleColor ||
        !identical(oldDelegate.pdfBackgroundImage, pdfBackgroundImage);
  }
}

class _TemplateMiniPainter extends CustomPainter {
  const _TemplateMiniPainter({
    required this.template,
    required this.paperColor,
    required this.ruleColor,
  });

  final PaperTemplate template;
  final Color paperColor;
  final Color ruleColor;

  @override
  void paint(Canvas canvas, Size size) {
    const virtualSize = Size(120, 160);
    final scale = math.min(
      size.width / virtualSize.width,
      size.height / virtualSize.height,
    );
    canvas.save();
    canvas.scale(scale, scale);
    TemplatePaperRenderer.paint(
      canvas,
      virtualSize,
      template,
      paperColor: paperColor,
      ruleColor: ruleColor,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _TemplateMiniPainter oldDelegate) {
    return oldDelegate.template != template ||
        oldDelegate.paperColor != paperColor ||
        oldDelegate.ruleColor != ruleColor;
  }
}

class _TemplatePickerDialog extends StatelessWidget {
  const _TemplatePickerDialog({required this.pageNumber});

  final int pageNumber;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.extension<NoteEieiColors>()!;
    final textTheme = theme.textTheme;

    return AlertDialog(
      backgroundColor: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: colors.border, width: 1),
      ),
      title: Text(
        'Insert After Page $pageNumber',
        style: textTheme.titleMedium?.copyWith(color: colors.textPrimary),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          for (final template in _kLightToneTemplates) ...<Widget>[
            _TemplateOptionTile(
              template: template,
              colors: colors,
              onTap: () => Navigator.of(context).pop(template),
            ),
            if (template != _kLightToneTemplates.last)
              const SizedBox(height: 6),
          ],
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          style: TextButton.styleFrom(
            minimumSize: const Size(64, _kMinTouchTarget),
            foregroundColor: colors.textPrimary,
          ),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}

class _TemplateOptionTile extends StatelessWidget {
  const _TemplateOptionTile({
    required this.template,
    required this.colors,
    required this.onTap,
  });

  final PaperTemplate template;
  final NoteEieiColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final (label, icon) = switch (template) {
      PaperTemplate.blank => ('Blank', Icons.crop_portrait_rounded),
      PaperTemplate.ruled => ('Ruled', Icons.notes_rounded),
      PaperTemplate.grid => ('Grid', Icons.grid_4x4_rounded),
      PaperTemplate.dotted => ('Dotted', Icons.grain_rounded),
    };

    return Semantics(
      button: true,
      label: '$label paper template',
      child: Material(
        color: colors.surfaceAlt,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: colors.border, width: 1),
            ),
            child: Row(
              children: <Widget>[
                Container(
                  width: 28,
                  height: 36,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: colors.border, width: 1),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: CustomPaint(
                      painter: _TemplateMiniPainter(
                        template: template,
                        paperColor: colors.paperBase,
                        ruleColor: colors.paperRuleLine,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Icon(icon, size: 18, color: colors.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    label,
                    style: textTheme.bodyMedium?.copyWith(
                      color: colors.textPrimary,
                      fontWeight: FontWeight.w600,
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

class _DeletePageConfirmDialog extends StatelessWidget {
  const _DeletePageConfirmDialog({required this.pageNumber});

  final int pageNumber;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.extension<NoteEieiColors>()!;
    final textTheme = theme.textTheme;

    return AlertDialog(
      backgroundColor: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: colors.border, width: 1),
      ),
      title: Text(
        'Delete Page $pageNumber?',
        style: textTheme.titleMedium?.copyWith(color: colors.textPrimary),
      ),
      content: Text(
        'Page $pageNumber will be permanently removed from this notebook.',
        style: textTheme.bodyMedium?.copyWith(color: colors.textMuted),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          style: TextButton.styleFrom(
            minimumSize: const Size(64, _kMinTouchTarget),
            foregroundColor: colors.textPrimary,
          ),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          style: FilledButton.styleFrom(
            minimumSize: const Size(64, _kMinTouchTarget),
            backgroundColor: colors.destructive,
            foregroundColor: colors.onPrimary,
          ),
          child: const Text('Delete'),
        ),
      ],
    );
  }
}

Future<T?> _showAppDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) {
  final disableAnimations = MediaQuery.disableAnimationsOf(context);
  final barrierColor = Theme.of(context).shadowColor.withValues(alpha: 0.45);
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: barrierColor,
    transitionDuration:
        disableAnimations ? Duration.zero : _kDialogAnimDuration,
    pageBuilder: (dialogContext, _, _) => builder(dialogContext),
    transitionBuilder: (dialogContext, animation, _, child) {
      if (MediaQuery.disableAnimationsOf(dialogContext)) {
        return child;
      }
      return FadeTransition(
        opacity: CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
        child: child,
      );
    },
  );
}

List<String> _swapOrder(
  List<EditorPageState> pages,
  int fromIndex,
  int toIndex,
) {
  final ids = pages.map((page) => page.pageId).toList(growable: false);
  final temp = ids[fromIndex];
  ids[fromIndex] = ids[toIndex];
  ids[toIndex] = temp;
  return ids;
}

List<String> _moveOrder(
  List<EditorPageState> pages,
  int fromIndex,
  int toIndex,
) {
  final ids = pages.map((page) => page.pageId).toList();
  final moved = ids.removeAt(fromIndex);
  ids.insert(toIndex, moved);
  return ids;
}
