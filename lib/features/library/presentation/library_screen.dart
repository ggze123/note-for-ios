import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../core/models/page_elements.dart';
import '../../../core/storage/backup_archive_service.dart';
import '../../../core/storage/storage_providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../editor/pdf/pdf_document_service.dart';
import '../../editor/presentation/editor_screen.dart';
import '../../editor/state/auto_save_coordinator.dart';
import '../../editor/state/editor_controller.dart';
import '../models/library_models.dart';
import '../state/library_controller.dart';
import 'library_sidebar.dart';
import 'notebook_dialogs.dart';

const double _kSplitBreakpointPx = 720.0;
const double _kMinTouchTarget = 44.0;

/// Injectable backup file picker returning raw `.noteeiei.zip` bytes or `null` if cancelled.
typedef PickBackupFileFn = Future<Uint8List?> Function();

/// Injectable backup file saver returning the saved path/URI or `null` if cancelled.
typedef SaveBackupFileFn = Future<String?> Function({
  required String suggestedFileName,
  required Uint8List bytes,
});

/// Selected PDF filename and raw bytes returned by [PickPdfFileFn].
class PickedPdfFile {
  const PickedPdfFile({
    required this.fileName,
    required this.bytes,
  });

  final String fileName;
  final Uint8List bytes;
}

/// Injectable PDF file picker returning [PickedPdfFile] or `null` if cancelled.
typedef PickPdfFileFn = Future<PickedPdfFile?> Function();

/// Injectable PDF file saver returning the saved path/URI or `null` if cancelled.
typedef SavePdfFileFn = Future<String?> Function({
  required String suggestedFileName,
  required Uint8List bytes,
});

enum _NotebookMenuAction { rename, move, exportPdf, exportBackup, delete }

/// Split-workspace library shelf for managing folders, notebooks,
/// PDF imports/exports, `.noteeiei.zip` backups, and launching [EditorScreen].
class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({
    super.key,
    this.pickBackupFile,
    this.saveBackupFile,
    this.pickPdfFile,
    this.savePdfFile,
  });

  final PickBackupFileFn? pickBackupFile;
  final SaveBackupFileFn? saveBackupFile;
  final PickPdfFileFn? pickPdfFile;
  final SavePdfFileFn? savePdfFile;

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  bool _isOpeningNotebook = false;

  Future<Uint8List?> _defaultPickBackupFile() async {
    final result = await FilePicker.platform.pickFiles(
      dialogTitle: 'Select NoteEiei Backup (.noteeiei.zip)',
      type: FileType.custom,
      allowedExtensions: const <String>['zip'],
      withData: true,
    );
    if (result == null || result.files.isEmpty) {
      return null;
    }
    final picked = result.files.first;
    if (picked.bytes != null) {
      return picked.bytes;
    }
    final path = picked.path;
    if (path == null) {
      return null;
    }
    return File(path).readAsBytes();
  }

  Future<String?> _defaultSaveBackupFile({
    required String suggestedFileName,
    required Uint8List bytes,
  }) {
    return FilePicker.platform.saveFile(
      dialogTitle: 'Save NoteEiei Backup (.noteeiei.zip)',
      fileName: suggestedFileName,
      type: FileType.custom,
      allowedExtensions: const <String>['zip'],
      bytes: bytes,
    );
  }

  Future<PickedPdfFile?> _defaultPickPdfFile() async {
    final result = await FilePicker.platform.pickFiles(
      dialogTitle: 'Import PDF Document',
      type: FileType.custom,
      allowedExtensions: const <String>['pdf'],
      withData: true,
    );
    if (result == null || result.files.isEmpty) {
      return null;
    }
    final picked = result.files.first;
    Uint8List? bytes = picked.bytes;
    if (bytes == null) {
      final path = picked.path;
      if (path == null) {
        return null;
      }
      bytes = await File(path).readAsBytes();
    }
    return PickedPdfFile(fileName: picked.name, bytes: bytes);
  }

  Future<String?> _defaultSavePdfFile({
    required String suggestedFileName,
    required Uint8List bytes,
  }) {
    return FilePicker.platform.saveFile(
      dialogTitle: 'Export Flattened PDF (.pdf)',
      fileName: suggestedFileName,
      type: FileType.custom,
      allowedExtensions: const <String>['pdf'],
      bytes: bytes,
    );
  }

  String _sanitizeFileBase(String title) {
    final cleaned = title
        .trim()
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_')
        .replaceAll(RegExp(r'\s+'), '_');
    return cleaned.isEmpty ? 'notebook' : cleaned;
  }

  String _sanitizeBackupFileName(String title) =>
      '${_sanitizeFileBase(title)}.noteeiei.zip';

  String _sanitizePdfFileName(String title) =>
      '${_sanitizeFileBase(title)}.pdf';

  String _titleFromPdfFileName(String fileName) {
    final base = p.basename(fileName.trim());
    final stripped = base
        .replaceFirst(RegExp(r'\.pdf$', caseSensitive: false), '')
        .trim();
    return stripped.isEmpty ? 'Imported PDF' : stripped;
  }

  void _showMessage(String message, {bool isError = false}) {
    if (!mounted) return;
    final theme = Theme.of(context);
    final colors = theme.extension<NoteEieiColors>()!;
    final isSplitLayout =
        MediaQuery.sizeOf(context).width >= _kSplitBreakpointPx;
    final offsetForSidebar =
        isSplitLayout && (ModalRoute.of(context)?.isCurrent ?? false);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          margin: EdgeInsets.fromLTRB(
            offsetForSidebar ? 252 : 16,
            0,
            16,
            16,
          ),
          backgroundColor: isError ? colors.destructive : colors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(
              color: isError ? colors.destructive : colors.border,
            ),
          ),
          content: Text(
            message,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: isError ? colors.onPrimary : colors.textPrimary,
            ),
          ),
        ),
      );
  }

  void _closeDrawerIfOpen() {
    final scaffoldState = _scaffoldKey.currentState;
    if (scaffoldState != null && scaffoldState.isDrawerOpen) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _handleSelectFolder(String? folderId) async {
    _closeDrawerIfOpen();
    try {
      await ref.read(libraryControllerProvider.notifier).selectFolder(folderId);
    } catch (_) {
      _showMessage('Could not load folder notebooks.', isError: true);
    }
  }

  Future<void> _handleCreateFolder({String? parentFolderId}) async {
    _closeDrawerIfOpen();
    final name = await showAppDialog<String>(
      context: context,
      barrierLabel: 'Dismiss New Folder dialog',
      builder: (_) => FolderDialog(
        title: parentFolderId == null ? 'New Folder' : 'New Subfolder',
        confirmLabel: 'Create',
      ),
    );
    if (name == null || !mounted) return;

    try {
      final colorHex = notebookCoverPalette.first;
      await ref.read(libraryControllerProvider.notifier).createFolder(
            name: name,
            parentFolderId: parentFolderId,
            colorHex: colorHex,
          );
    } catch (_) {
      _showMessage('Could not create folder.', isError: true);
    }
  }

  Future<void> _handleFolderAction(
    FolderModel folder,
    FolderMenuAction action,
  ) async {
    final controller = ref.read(libraryControllerProvider.notifier);
    final currentFolders =
        ref.read(libraryControllerProvider).valueOrNull?.folders ??
            const <FolderModel>[];

    switch (action) {
      case FolderMenuAction.addSubfolder:
        await _handleCreateFolder(parentFolderId: folder.id);
      case FolderMenuAction.rename:
        _closeDrawerIfOpen();
        final newName = await showAppDialog<String>(
          context: context,
          barrierLabel: 'Dismiss Rename Folder dialog',
          builder: (_) => FolderDialog(
            title: 'Rename Folder',
            confirmLabel: 'Save',
            initialName: folder.name,
          ),
        );
        if (newName == null || newName == folder.name || !mounted) return;
        try {
          await controller.renameFolder(folder.id, newName);
        } catch (_) {
          _showMessage('Could not rename folder.', isError: true);
        }
      case FolderMenuAction.move:
        _closeDrawerIfOpen();
        final excludedIds = collectFolderSubtreeIds(currentFolders, folder.id);
        final target = await showAppDialog<FolderMoveSelection>(
          context: context,
          barrierLabel: 'Dismiss Move Folder dialog',
          builder: (_) => MoveToFolderDialog(
            title: 'Move "${folder.name}"',
            folders: currentFolders,
            currentFolderId: folder.parentFolderId,
            excludedFolderIds: excludedIds,
          ),
        );
        if (target == null || !mounted) return;
        try {
          await controller.moveFolder(folder.id, target.folderId);
        } on FolderCycleException catch (e) {
          _showMessage(e.message, isError: true);
        } catch (_) {
          _showMessage('Could not move folder.', isError: true);
        }
      case FolderMenuAction.delete:
        _closeDrawerIfOpen();
        final confirmed = await showAppDialog<bool>(
          context: context,
          barrierLabel: 'Dismiss Delete Folder dialog',
          builder: (_) => ConfirmDeleteDialog(
            title: 'Delete "${folder.name}"?',
            message:
                'This permanently deletes this folder, its subfolders, and all notebooks inside.',
          ),
        );
        if (confirmed != true || !mounted) return;
        try {
          await controller.deleteFolder(folder.id);
        } catch (_) {
          _showMessage('Could not delete folder.', isError: true);
        }
    }
  }

  Future<void> _handleCreateNotebook() async {
    final current = ref.read(libraryControllerProvider).valueOrNull;
    if (current == null) return;

    final spec = await showAppDialog<NotebookCreationSpec>(
      context: context,
      barrierLabel: 'Dismiss New Notebook dialog',
      builder: (_) => CreateNotebookDialog(
        folders: current.folders,
        initialFolderId: current.selectedFolderId,
      ),
    );
    if (spec == null || !mounted) return;

    try {
      await ref.read(libraryControllerProvider.notifier).createNotebook(
            title: spec.title,
            folderId: spec.folderId,
            coverStyle: spec.coverStyle,
            defaultTemplate: spec.defaultTemplate,
            defaultPageSize: spec.defaultPageSize,
          );
    } catch (_) {
      _showMessage('Could not create notebook.', isError: true);
    }
  }

  Future<void> _handleNotebookAction(
    NotebookSummary notebook,
    _NotebookMenuAction action,
  ) async {
    final controller = ref.read(libraryControllerProvider.notifier);
    final currentFolders =
        ref.read(libraryControllerProvider).valueOrNull?.folders ??
            const <FolderModel>[];

    switch (action) {
      case _NotebookMenuAction.rename:
        final newTitle = await showAppDialog<String>(
          context: context,
          barrierLabel: 'Dismiss Rename Notebook dialog',
          builder: (_) => FolderDialog(
            title: 'Rename Notebook',
            confirmLabel: 'Save',
            fieldLabel: 'Notebook Title',
            initialName: notebook.title,
          ),
        );
        if (newTitle == null || newTitle == notebook.title || !mounted) return;
        try {
          await controller.renameNotebook(notebook.id, newTitle);
        } catch (_) {
          _showMessage('Could not rename notebook.', isError: true);
        }
      case _NotebookMenuAction.move:
        final target = await showAppDialog<FolderMoveSelection>(
          context: context,
          barrierLabel: 'Dismiss Move Notebook dialog',
          builder: (_) => MoveToFolderDialog(
            title: 'Move "${notebook.title}"',
            folders: currentFolders,
            currentFolderId: notebook.folderId,
          ),
        );
        if (target == null || !mounted) return;
        try {
          await controller.moveNotebook(notebook.id, target.folderId);
        } catch (_) {
          _showMessage('Could not move notebook.', isError: true);
        }
      case _NotebookMenuAction.exportPdf:
        await _exportNotebookPdf(notebook.id, titleHint: notebook.title);
      case _NotebookMenuAction.exportBackup:
        await _exportNotebookBackup(notebook.id, titleHint: notebook.title);
      case _NotebookMenuAction.delete:
        final confirmed = await showAppDialog<bool>(
          context: context,
          barrierLabel: 'Dismiss Delete Notebook dialog',
          builder: (_) => ConfirmDeleteDialog(
            title: 'Delete "${notebook.title}"?',
            message:
                'This permanently deletes this notebook and all of its pages from this device.',
          ),
        );
        if (confirmed != true || !mounted) return;
        try {
          await controller.deleteNotebook(notebook.id);
        } catch (_) {
          _showMessage('Could not delete notebook.', isError: true);
        }
    }
  }

  Future<void> _handleImportPdf() async {
    final controller = ref.read(libraryControllerProvider.notifier);
    final current = ref.read(libraryControllerProvider).valueOrNull;
    try {
      final pickFn = widget.pickPdfFile ?? _defaultPickPdfFile;
      final picked = await pickFn();
      if (picked == null || !mounted) return;

      final title = _titleFromPdfFileName(picked.fileName);
      final summary = await controller.importPdfNotebook(
        pdfBytes: picked.bytes,
        title: title,
        folderId: current?.selectedFolderId,
      );
      if (!mounted) return;
      final pageLabel = summary.pageCount == 1 ? 'page' : 'pages';
      _showMessage(
        'Imported "${summary.title}" (${summary.pageCount} $pageLabel).',
      );
    } on PasswordProtectedPdfException {
      _showMessage(
        'Password-protected PDFs are not supported yet. Please unlock the PDF first.',
        isError: true,
      );
    } on InvalidPdfException catch (error) {
      _showMessage('Could not import PDF: ${error.message}', isError: true);
    } catch (_) {
      _showMessage('Could not import PDF.', isError: true);
    }
  }

  Future<void> _exportNotebookPdf(
    String notebookId, {
    String? titleHint,
  }) async {
    final controller = ref.read(libraryControllerProvider.notifier);
    try {
      final bytes = await controller.exportNotebookPdf(notebookId);
      final resolvedTitle = titleHint ??
          ref
              .read(libraryControllerProvider)
              .valueOrNull
              ?.notebooks
              .where((nb) => nb.id == notebookId)
              .firstOrNull
              ?.title ??
          'notebook';
      final saveFn = widget.savePdfFile ?? _defaultSavePdfFile;
      final savedPath = await saveFn(
        suggestedFileName: _sanitizePdfFileName(resolvedTitle),
        bytes: bytes,
      );
      if (savedPath != null) {
        _showMessage('Flattened PDF exported.');
      }
    } catch (_) {
      _showMessage('Could not export flattened PDF.', isError: true);
    }
  }

  Future<void> _exportNotebookBackup(
    String notebookId, {
    String? titleHint,
  }) async {
    final controller = ref.read(libraryControllerProvider.notifier);
    try {
      final bytes = await controller.exportNotebookBackup(notebookId);
      final resolvedTitle = titleHint ??
          ref
              .read(libraryControllerProvider)
              .valueOrNull
              ?.notebooks
              .where((nb) => nb.id == notebookId)
              .firstOrNull
              ?.title ??
          'notebook';
      final saveFn = widget.saveBackupFile ?? _defaultSaveBackupFile;
      final savedPath = await saveFn(
        suggestedFileName: _sanitizeBackupFileName(resolvedTitle),
        bytes: bytes,
      );
      if (savedPath != null) {
        _showMessage('Notebook backup exported.');
      }
    } catch (_) {
      _showMessage('Could not export notebook backup.', isError: true);
    }
  }

  Future<void> _handleExportAll() async {
    _closeDrawerIfOpen();
    try {
      final bytes = await ref
          .read(libraryControllerProvider.notifier)
          .exportFullLibraryBackup();
      final saveFn = widget.saveBackupFile ?? _defaultSaveBackupFile;
      final savedPath = await saveFn(
        suggestedFileName: 'noteeiei-library-backup.noteeiei.zip',
        bytes: bytes,
      );
      if (savedPath != null) {
        _showMessage('Full library backup exported.');
      }
    } catch (_) {
      _showMessage('Could not export library backup.', isError: true);
    }
  }

  Future<void> _handleRestoreBackup() async {
    _closeDrawerIfOpen();
    final controller = ref.read(libraryControllerProvider.notifier);
    try {
      final pickFn = widget.pickBackupFile ?? _defaultPickBackupFile;
      final bytes = await pickFn();
      if (bytes == null || !mounted) return;

      final inspection = await controller.inspectBackupBytes(bytes);
      if (!mounted) return;

      final strategy = await showAppDialog<BackupConflictStrategy>(
        context: context,
        barrierLabel: 'Dismiss Restore Backup dialog',
        builder: (_) => RestoreConflictDialog(inspection: inspection),
      );
      if (strategy == null || !mounted) return;

      final result = await controller.restoreBackupBytes(
        bytes,
        conflictStrategy: strategy,
      );
      _showMessage(
        'Restored ${result.notebooksRestored} notebook(s) and '
        '${result.pagesRestored} page(s).',
      );
    } on InvalidBackupArchiveException catch (error) {
      _showMessage('Invalid backup archive: ${error.message}', isError: true);
    } catch (_) {
      _showMessage('Could not restore backup archive.', isError: true);
    }
  }

  Future<void> _openNotebook(NotebookSummary summary) async {
    if (_isOpeningNotebook) return;
    _isOpeningNotebook = true;

    var openedRoute = false;
    var hasPendingAfterClose = false;
    try {
      final libraryNotifier = ref.read(libraryControllerProvider.notifier);
      final doc = await libraryNotifier.loadNotebook(summary.id);
      final repository = await ref.read(libraryRepositoryProvider.future);
      if (!mounted) return;

      var sessionActive = true;
      final editorNotifier = ref.read(editorControllerProvider.notifier);
      final coordinator = AutoSaveCoordinator(
        onSave: repository.savePageContent,
        onError: (error, _) {
          if (sessionActive &&
              mounted &&
              ref.read(editorControllerProvider).notebookId == doc.notebook.id) {
            editorNotifier.setSaveError(error.toString());
          }
        },
      );

      try {
        editorNotifier.loadNotebook(
          doc,
          autoSave: coordinator,
          repository: repository,
        );

        var isHandlingPop = false;
        openedRoute = true;
        await Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            builder: (routeContext) => PopScope(
              canPop: false,
              onPopInvokedWithResult: (didPop, _) async {
                if (didPop || isHandlingPop) return;
                isHandlingPop = true;
                var poppedRoute = false;
                try {
                  final flushed = await editorNotifier.flushPendingSaves();
                  if (!routeContext.mounted) return;
                  if (!flushed) {
                    _showMessage(
                      'Could not save latest changes. Please try again.',
                      isError: true,
                    );
                    return;
                  }
                  if (ModalRoute.of(routeContext)?.isCurrent ?? false) {
                    poppedRoute = true;
                    Navigator.of(routeContext).pop();
                  }
                } finally {
                  if (!poppedRoute) {
                    isHandlingPop = false;
                  }
                }
              },
              child: EditorScreen(
                notebookId: doc.notebook.id,
                onBackToLibrary: () {
                  if (isHandlingPop) return;
                  if (!(ModalRoute.of(routeContext)?.isCurrent ?? false)) {
                    return;
                  }
                  isHandlingPop = true;
                  Navigator.of(routeContext).pop();
                },
                onExportNotebook: (nbId) =>
                    _exportNotebookBackup(nbId, titleHint: doc.notebook.title),
                onExportPdf: (nbId) =>
                    _exportNotebookPdf(nbId, titleHint: doc.notebook.title),
              ),
            ),
          ),
        );
      } finally {
        sessionActive = false;
        await coordinator.flushNow();
        hasPendingAfterClose = coordinator.hasPendingWrites;
        editorNotifier.detachNotebook(autoSave: coordinator);
        coordinator.dispose();
      }
    } catch (_) {
      _showMessage('Could not open notebook.', isError: true);
    } finally {
      _isOpeningNotebook = false;
    }

    if (!openedRoute || !mounted) return;
    if (hasPendingAfterClose) {
      _showMessage(
        'Some changes could not be saved before closing.',
        isError: true,
      );
    }
    try {
      await ref.read(libraryControllerProvider.notifier).refresh();
    } catch (_) {
      _showMessage('Could not refresh library.', isError: true);
    }
  }

  void _retryStorage() {
    ref.invalidate(appDocumentsDirectoryProvider);
    ref.invalidate(appDatabaseProvider);
    ref.invalidate(pageContentStoreProvider);
    ref.invalidate(assetStoreProvider);
    ref.invalidate(libraryRepositoryProvider);
    ref.invalidate(backupArchiveServiceProvider);
    ref.invalidate(flattenedPdfExporterProvider);
    ref.invalidate(libraryControllerProvider);
  }

  String _formatUpdatedLabel(int updatedAtMs) {
    final dt = DateTime.fromMillisecondsSinceEpoch(updatedAtMs, isUtc: true)
        .toLocal();
    final month = dt.month.toString().padLeft(2, '0');
    final day = dt.day.toString().padLeft(2, '0');
    return '${dt.year}-$month-$day';
  }

  @override
  Widget build(BuildContext context) {
    final asyncLibrary = ref.watch(libraryControllerProvider);
    final themeMode = ref.watch(appThemeModeProvider);
    final colors = Theme.of(context).extension<NoteEieiColors>()!;

    final data = asyncLibrary.valueOrNull;
    final folders = data?.folders ?? const <FolderModel>[];
    final notebooks = data?.notebooks ?? const <NotebookSummary>[];
    final selectedFolderId = data?.selectedFolderId;
    final viewMode = data?.viewMode ?? LibraryViewMode.grid;
    final isBusy = data?.isBusy ?? false;
    final isStorageReady = data != null;

    final selectedFolderName = selectedFolderId == null
        ? 'All Notes'
        : folders
                .where((folder) => folder.id == selectedFolderId)
                .firstOrNull
                ?.name ??
            'All Notes';

    Widget buildSidebar({required bool showBorderRight}) {
      return LibrarySidebar(
        folders: folders,
        selectedFolderId: selectedFolderId,
        isStorageReady: isStorageReady,
        isBusy: isBusy,
        showBorderRight: showBorderRight,
        onSelectFolder: _handleSelectFolder,
        onAddFolder: _handleCreateFolder,
        onFolderAction: _handleFolderAction,
        onExportAll: _handleExportAll,
        onRestoreBackup: _handleRestoreBackup,
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final isSplitLayout = constraints.maxWidth >= _kSplitBreakpointPx;

        final mainContent = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _LibraryHeaderBar(
              title: selectedFolderName,
              notebookCount: notebooks.length,
              viewMode: viewMode,
              themeMode: themeMode,
              isSplitLayout: isSplitLayout,
              actionsEnabled: isStorageReady && !isBusy,
              onOpenDrawer: () => _scaffoldKey.currentState?.openDrawer(),
              onToggleViewMode: () =>
                  ref.read(libraryControllerProvider.notifier).toggleViewMode(),
              onCycleThemeMode: () =>
                  ref.read(appThemeModeProvider.notifier).cycleThemeMode(),
              onImportPdf: _handleImportPdf,
              onCreateNotebook: _handleCreateNotebook,
            ),
            if (isBusy)
              LinearProgressIndicator(
                minHeight: 2,
                color: colors.primary,
                backgroundColor: colors.primarySoft,
              ),
            Expanded(
              child: asyncLibrary.when(
                loading: () => Center(
                  child: CircularProgressIndicator(color: colors.primary),
                ),
                error: (error, _) => _ErrorStateView(
                  message: 'Could not open your local library storage.',
                  onRetry: _retryStorage,
                ),
                data: (state) {
                  if (state.notebooks.isEmpty) {
                    return _EmptyLibraryView(
                      folderName: selectedFolderName,
                      actionsEnabled: !state.isBusy,
                      onCreateNotebook: _handleCreateNotebook,
                    );
                  }
                  if (state.viewMode == LibraryViewMode.list) {
                    return ListView.separated(
                      padding: const EdgeInsets.all(20),
                      itemCount: state.notebooks.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                      itemBuilder: (context, index) {
                        final nb = state.notebooks[index];
                        return _NotebookListRow(
                          notebook: nb,
                          updatedLabel: _formatUpdatedLabel(nb.updatedAt),
                          actionsEnabled: !state.isBusy,
                          onOpen: state.isBusy ? null : () => _openNotebook(nb),
                          onAction: (action) =>
                              _handleNotebookAction(nb, action),
                        );
                      },
                    );
                  }
                  return LayoutBuilder(
                    builder: (context, gridConstraints) {
                      final width = gridConstraints.maxWidth;
                      final columns = width >= 960
                          ? 4
                          : width >= 680
                              ? 3
                              : 2;
                      return GridView.builder(
                        padding: const EdgeInsets.all(20),
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: columns,
                          crossAxisSpacing: 16,
                          mainAxisSpacing: 16,
                          childAspectRatio: 0.78,
                        ),
                        itemCount: state.notebooks.length,
                        itemBuilder: (context, index) {
                          final nb = state.notebooks[index];
                          return _NotebookGridCard(
                            notebook: nb,
                            updatedLabel: _formatUpdatedLabel(nb.updatedAt),
                            actionsEnabled: !state.isBusy,
                            onOpen:
                                state.isBusy ? null : () => _openNotebook(nb),
                            onAction: (action) =>
                                _handleNotebookAction(nb, action),
                          );
                        },
                      );
                    },
                  );
                },
              ),
            ),
          ],
        );

        return Scaffold(
          key: _scaffoldKey,
          backgroundColor: colors.desk,
          drawer: isSplitLayout
              ? null
              : Drawer(
                  width: 232,
                  backgroundColor: colors.surfaceAlt,
                  child: buildSidebar(showBorderRight: false),
                ),
          body: isSplitLayout
              ? Row(
                  children: <Widget>[
                    buildSidebar(showBorderRight: true),
                    Expanded(child: mainContent),
                  ],
                )
              : mainContent,
        );
      },
    );
  }
}

class _LibraryHeaderBar extends StatelessWidget {
  const _LibraryHeaderBar({
    required this.title,
    required this.notebookCount,
    required this.viewMode,
    required this.themeMode,
    required this.isSplitLayout,
    required this.actionsEnabled,
    required this.onOpenDrawer,
    required this.onToggleViewMode,
    required this.onCycleThemeMode,
    required this.onImportPdf,
    required this.onCreateNotebook,
  });

  final String title;
  final int notebookCount;
  final LibraryViewMode viewMode;
  final ThemeMode themeMode;
  final bool isSplitLayout;
  final bool actionsEnabled;
  final VoidCallback onOpenDrawer;
  final VoidCallback onToggleViewMode;
  final VoidCallback onCycleThemeMode;
  final VoidCallback onImportPdf;
  final VoidCallback onCreateNotebook;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.extension<NoteEieiColors>()!;
    final textTheme = theme.textTheme;
    final countLabel =
        notebookCount == 1 ? '1 notebook' : '$notebookCount notebooks';

    final (themeIcon, themeTooltip) = switch (themeMode) {
      ThemeMode.system => (Icons.brightness_auto_rounded, 'Theme: System'),
      ThemeMode.light => (Icons.light_mode_rounded, 'Theme: Light'),
      ThemeMode.dark => (Icons.dark_mode_rounded, 'Theme: Dark'),
    };
    final isGrid = viewMode == LibraryViewMode.grid;
    final viewIcon = isGrid ? Icons.view_list_rounded : Icons.grid_view_rounded;
    final viewTooltip = isGrid ? 'Switch to List View' : 'Switch to Grid View';

    return DecoratedBox(
      key: const ValueKey<String>('library_header_bar'),
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(bottom: BorderSide(color: colors.border, width: 1)),
      ),
      child: SafeArea(
        bottom: false,
        left: !isSplitLayout,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: <Widget>[
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (!isSplitLayout) ...<Widget>[
                    Tooltip(
                      message: 'Open Folders',
                      child: Semantics(
                        button: true,
                        label: 'Open Folders',
                        child: IconButton(
                          constraints: const BoxConstraints(
                            minWidth: _kMinTouchTarget,
                            minHeight: _kMinTouchTarget,
                          ),
                          icon: Icon(
                            Icons.menu_rounded,
                            color: colors.textPrimary,
                          ),
                          onPressed: onOpenDrawer,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      Icons.edit_note_rounded,
                      size: 22,
                      color: colors.primary,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'NoteEiei',
                      style: textTheme.titleMedium?.copyWith(
                        color: colors.textPrimary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Flexible(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.titleMedium?.copyWith(
                            color: colors.textPrimary,
                            fontSize: isSplitLayout ? 20 : 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          countLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodySmall?.copyWith(
                            color: colors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  Tooltip(
                    message: viewTooltip,
                    child: Semantics(
                      button: true,
                      label: viewTooltip,
                      child: IconButton(
                        constraints: const BoxConstraints(
                          minWidth: _kMinTouchTarget,
                          minHeight: _kMinTouchTarget,
                        ),
                        icon: Icon(viewIcon, color: colors.textPrimary),
                        onPressed: actionsEnabled ? onToggleViewMode : null,
                      ),
                    ),
                  ),
                  Tooltip(
                    message: themeTooltip,
                    child: Semantics(
                      button: true,
                      label: themeTooltip,
                      child: IconButton(
                        constraints: const BoxConstraints(
                          minWidth: _kMinTouchTarget,
                          minHeight: _kMinTouchTarget,
                        ),
                        icon: Icon(themeIcon, color: colors.textPrimary),
                        onPressed: onCycleThemeMode,
                      ),
                    ),
                  ),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      minimumSize:
                          const Size(_kMinTouchTarget, _kMinTouchTarget),
                      foregroundColor: colors.textPrimary,
                      side: BorderSide(color: colors.border),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                    ),
                    onPressed: actionsEnabled ? onImportPdf : null,
                    child: const Text('Import PDF'),
                  ),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize:
                          const Size(_kMinTouchTarget, _kMinTouchTarget),
                      backgroundColor: colors.primary,
                      foregroundColor: colors.onPrimary,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                    ),
                    onPressed: actionsEnabled ? onCreateNotebook : null,
                    child: const Text('+ New Notebook'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NotebookGridCard extends StatelessWidget {
  const _NotebookGridCard({
    required this.notebook,
    required this.updatedLabel,
    required this.actionsEnabled,
    required this.onOpen,
    required this.onAction,
  });

  final NotebookSummary notebook;
  final String updatedLabel;
  final bool actionsEnabled;
  final VoidCallback? onOpen;
  final ValueChanged<_NotebookMenuAction> onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.extension<NoteEieiColors>()!;
    final textTheme = theme.textTheme;
    final coverColor = parseCoverColorHex(
      notebook.coverStyle,
      fallback: colors.primary,
    );
    final pageCountLabel =
        notebook.pageCount == 1 ? '1 page' : '${notebook.pageCount} pages';

    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: colors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          Semantics(
            button: true,
            enabled: onOpen != null,
            label: '${notebook.title}, $pageCountLabel',
            child: InkWell(
              onTap: onOpen,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Expanded(
                    child: _MinimalVectorCover(
                      coverColor: coverColor,
                      template: notebook.defaultPaperTemplate,
                      hasPdfPages: notebook.hasPdfPages,
                      colors: colors,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 52, 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          notebook.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.titleMedium?.copyWith(
                            color: colors.textPrimary,
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '$pageCountLabel • $updatedLabel',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodySmall?.copyWith(
                            color: colors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            right: 4,
            bottom: 8,
            child: _NotebookMenuButton(
              notebookTitle: notebook.title,
              enabled: actionsEnabled,
              colors: colors,
              onAction: onAction,
            ),
          ),
        ],
      ),
    );
  }
}

class _NotebookListRow extends StatelessWidget {
  const _NotebookListRow({
    required this.notebook,
    required this.updatedLabel,
    required this.actionsEnabled,
    required this.onOpen,
    required this.onAction,
  });

  final NotebookSummary notebook;
  final String updatedLabel;
  final bool actionsEnabled;
  final VoidCallback? onOpen;
  final ValueChanged<_NotebookMenuAction> onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.extension<NoteEieiColors>()!;
    final textTheme = theme.textTheme;
    final coverColor = parseCoverColorHex(
      notebook.coverStyle,
      fallback: colors.primary,
    );
    final pageCountLabel =
        notebook.pageCount == 1 ? '1 page' : '${notebook.pageCount} pages';

    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: colors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: <Widget>[
          Semantics(
            button: true,
            enabled: onOpen != null,
            label: '${notebook.title}, $pageCountLabel',
            child: InkWell(
              onTap: onOpen,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 72),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 56, 10),
                  child: Row(
                    children: <Widget>[
                      SizedBox(
                        width: 44,
                        height: 54,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: _MinimalVectorCover(
                            coverColor: coverColor,
                            template: notebook.defaultPaperTemplate,
                            hasPdfPages: false,
                            colors: colors,
                            compact: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Row(
                              children: <Widget>[
                                Flexible(
                                  child: Text(
                                    notebook.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: textTheme.titleMedium?.copyWith(
                                      color: colors.textPrimary,
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                if (notebook.hasPdfPages) ...<Widget>[
                                  const SizedBox(width: 8),
                                  _PdfBadge(colors: colors),
                                ],
                              ],
                            ),
                            const SizedBox(height: 3),
                            Text(
                              '${paperTemplateLabel(notebook.defaultPaperTemplate)}'
                              ' • $pageCountLabel • Updated $updatedLabel',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.bodySmall?.copyWith(
                                color: colors.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            right: 6,
            top: 0,
            bottom: 0,
            child: Center(
              child: _NotebookMenuButton(
                notebookTitle: notebook.title,
                enabled: actionsEnabled,
                colors: colors,
                onAction: onAction,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _NotebookMenuButton extends StatelessWidget {
  const _NotebookMenuButton({
    required this.notebookTitle,
    required this.enabled,
    required this.colors,
    required this.onAction,
  });

  final String notebookTitle;
  final bool enabled;
  final NoteEieiColors colors;
  final ValueChanged<_NotebookMenuAction> onAction;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return ConstrainedBox(
      constraints: const BoxConstraints(
        minWidth: _kMinTouchTarget,
        minHeight: _kMinTouchTarget,
      ),
      child: PopupMenuButton<_NotebookMenuAction>(
        tooltip: 'Notebook actions: $notebookTitle',
        enabled: enabled,
        style: IconButton.styleFrom(
          minimumSize: const Size(_kMinTouchTarget, _kMinTouchTarget),
        ),
        color: colors.surface,
        icon: Icon(Icons.more_vert_rounded, color: colors.textMuted),
        onSelected: onAction,
        itemBuilder: (context) => <PopupMenuEntry<_NotebookMenuAction>>[
          const PopupMenuItem<_NotebookMenuAction>(
            value: _NotebookMenuAction.rename,
            child: Text('Rename'),
          ),
          const PopupMenuItem<_NotebookMenuAction>(
            value: _NotebookMenuAction.move,
            child: Text('Move'),
          ),
          const PopupMenuItem<_NotebookMenuAction>(
            value: _NotebookMenuAction.exportPdf,
            child: Text('Export PDF'),
          ),
          const PopupMenuItem<_NotebookMenuAction>(
            value: _NotebookMenuAction.exportBackup,
            child: Text('Export .noteeiei.zip'),
          ),
          const PopupMenuDivider(),
          PopupMenuItem<_NotebookMenuAction>(
            value: _NotebookMenuAction.delete,
            child: Text(
              'Delete',
              style: textTheme.bodyMedium?.copyWith(color: colors.destructive),
            ),
          ),
        ],
      ),
    );
  }
}

class _MinimalVectorCover extends StatelessWidget {
  const _MinimalVectorCover({
    required this.coverColor,
    required this.template,
    required this.hasPdfPages,
    required this.colors,
    this.compact = false,
  });

  final Color coverColor;
  final PaperTemplate template;
  final bool hasPdfPages;
  final NoteEieiColors colors;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final spineTint = Color.lerp(
      coverColor,
      Theme.of(context).shadowColor,
      0.24,
    )!;
    final lineTint = colors.paperBase.withValues(alpha: 0.28);

    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        ColoredBox(color: coverColor),
        Positioned(
          left: 0,
          top: 0,
          bottom: 0,
          width: compact ? 8 : 16,
          child: ColoredBox(color: spineTint),
        ),
        if (!compact)
          Positioned(
            left: 28,
            right: 16,
            top: 22,
            bottom: 22,
            child: CustomPaint(
              painter: _CoverMotifPainter(
                lineColor: lineTint,
                surfaceColor: colors.paperBase.withValues(alpha: 0.14),
                template: template,
              ),
            ),
          ),
        if (hasPdfPages)
          Positioned(
            top: 10,
            right: 10,
            child: _PdfBadge(colors: colors),
          ),
      ],
    );
  }
}

class _CoverMotifPainter extends CustomPainter {
  const _CoverMotifPainter({
    required this.lineColor,
    required this.surfaceColor,
    required this.template,
  });

  final Color lineColor;
  final Color surfaceColor;
  final PaperTemplate template;

  @override
  void paint(Canvas canvas, Size size) {
    final cardRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, 0, size.width, size.height),
      const Radius.circular(6),
    );
    canvas.drawRRect(cardRect, Paint()..color = surfaceColor);

    final strokePaint = Paint()
      ..color = lineColor
      ..strokeWidth = 1.2;

    switch (template) {
      case PaperTemplate.blank:
        final corner = Paint()
          ..color = lineColor
          ..strokeWidth = 1.5;
        canvas.drawLine(
          Offset(12, size.height - 16),
          Offset(size.width * 0.55, size.height - 16),
          corner,
        );
      case PaperTemplate.ruled:
        for (var y = 18.0; y < size.height - 12; y += 14) {
          canvas.drawLine(
            Offset(10, y),
            Offset(size.width - 10, y),
            strokePaint,
          );
        }
      case PaperTemplate.grid:
        for (var y = 14.0; y < size.height - 10; y += 14) {
          canvas.drawLine(
            Offset(8, y),
            Offset(size.width - 8, y),
            strokePaint,
          );
        }
        for (var x = 14.0; x < size.width - 8; x += 14) {
          canvas.drawLine(
            Offset(x, 8),
            Offset(x, size.height - 8),
            strokePaint,
          );
        }
      case PaperTemplate.dotted:
        final dotPaint = Paint()..color = lineColor;
        for (var y = 16.0; y < size.height - 10; y += 14) {
          for (var x = 14.0; x < size.width - 10; x += 14) {
            canvas.drawCircle(Offset(x, y), 1.4, dotPaint);
          }
        }
    }
  }

  @override
  bool shouldRepaint(covariant _CoverMotifPainter oldDelegate) {
    return oldDelegate.lineColor != lineColor ||
        oldDelegate.surfaceColor != surfaceColor ||
        oldDelegate.template != template;
  }
}

class _PdfBadge extends StatelessWidget {
  const _PdfBadge({required this.colors});

  final NoteEieiColors colors;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: colors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Text(
          'PDF',
          style: textTheme.labelSmall?.copyWith(
            color: colors.accent,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.4,
          ),
        ),
      ),
    );
  }
}

class _EmptyLibraryView extends StatelessWidget {
  const _EmptyLibraryView({
    required this.folderName,
    required this.actionsEnabled,
    required this.onCreateNotebook,
  });

  final String folderName;
  final bool actionsEnabled;
  final VoidCallback onCreateNotebook;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.extension<NoteEieiColors>()!;
    final textTheme = theme.textTheme;

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: colors.border),
            ),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(
                    Icons.menu_book_outlined,
                    size: 40,
                    color: colors.primary,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'No notebooks yet',
                    style: textTheme.titleMedium?.copyWith(
                      color: colors.textPrimary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Create your first notebook in "$folderName" to start writing offline.',
                    textAlign: TextAlign.center,
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.textMuted,
                    ),
                  ),
                  const SizedBox(height: 18),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize:
                          const Size(_kMinTouchTarget, _kMinTouchTarget),
                      backgroundColor: colors.primary,
                      foregroundColor: colors.onPrimary,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    onPressed: actionsEnabled ? onCreateNotebook : null,
                    child: const Text('Create Notebook'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ErrorStateView extends StatelessWidget {
  const _ErrorStateView({
    required this.message,
    required this.onRetry,
  });

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.extension<NoteEieiColors>()!;
    final textTheme = theme.textTheme;

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: colors.border),
            ),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(
                    Icons.error_outline_rounded,
                    size: 40,
                    color: colors.destructive,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    message,
                    textAlign: TextAlign.center,
                    style: textTheme.bodyMedium?.copyWith(
                      color: colors.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize:
                          const Size(_kMinTouchTarget, _kMinTouchTarget),
                      backgroundColor: colors.primary,
                      foregroundColor: colors.onPrimary,
                    ),
                    onPressed: onRetry,
                    child: const Text('Retry'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
