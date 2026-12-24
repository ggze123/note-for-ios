import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/geometry/page_coordinate_transform.dart';
import '../../../core/models/page_elements.dart';
import '../../../core/storage/backup_archive_service.dart';
import '../../../core/storage/storage_providers.dart';
import '../data/library_repository.dart';
import '../models/library_models.dart';

/// Display layout mode for the library notebook shelf.
enum LibraryViewMode { grid, list }

const Object _unset = Object();

/// Immutable UI snapshot for the library screen.
class LibraryState {
  LibraryState({
    required List<FolderModel> folders,
    required List<NotebookSummary> notebooks,
    this.selectedFolderId,
    this.viewMode = LibraryViewMode.grid,
    this.isBusy = false,
    this.errorMessage,
  })  : folders = List<FolderModel>.unmodifiable(folders),
        notebooks = List<NotebookSummary>.unmodifiable(notebooks);

  final List<FolderModel> folders;
  final List<NotebookSummary> notebooks;
  final String? selectedFolderId;
  final LibraryViewMode viewMode;
  final bool isBusy;
  final String? errorMessage;

  LibraryState copyWith({
    List<FolderModel>? folders,
    List<NotebookSummary>? notebooks,
    Object? selectedFolderId = _unset,
    LibraryViewMode? viewMode,
    bool? isBusy,
    Object? errorMessage = _unset,
  }) {
    return LibraryState(
      folders: folders ?? this.folders,
      notebooks: notebooks ?? this.notebooks,
      selectedFolderId: identical(selectedFolderId, _unset)
          ? this.selectedFolderId
          : selectedFolderId as String?,
      viewMode: viewMode ?? this.viewMode,
      isBusy: isBusy ?? this.isBusy,
      errorMessage: identical(errorMessage, _unset)
          ? this.errorMessage
          : errorMessage as String?,
    );
  }
}

/// Manages library folder tree, notebook shelf CRUD, navigation loading,
/// and `.noteeiei.zip` backup/restore operations.
class LibraryController extends AsyncNotifier<LibraryState> {
  bool _disposed = false;
  int _busyDepth = 0;
  int _loadGeneration = 0;

  @override
  Future<LibraryState> build() async {
    _disposed = false;
    _busyDepth = 0;
    _loadGeneration = 0;
    ref.onDispose(() {
      _disposed = true;
    });

    final repository = await ref.watch(libraryRepositoryProvider.future);
    final folders = await repository.listFolders();
    final notebooks = await repository.listNotebooks();
    return LibraryState(
      folders: folders,
      notebooks: notebooks,
    );
  }

  LibraryState _requireLoadedState() {
    final current = state.valueOrNull;
    if (current == null) {
      throw StateError('Library is not loaded yet.');
    }
    return current;
  }

  Future<LibraryRepository> _repository() {
    return ref.read(libraryRepositoryProvider.future);
  }

  Future<BackupArchiveService> _backupService() {
    return ref.read(backupArchiveServiceProvider.future);
  }

  Future<LibraryState> _fetchSnapshot(
    LibraryRepository repository, {
    required String? selectedFolderId,
    required LibraryViewMode viewMode,
    bool isBusy = false,
    String? errorMessage,
  }) async {
    final folders = await repository.listFolders();
    final folderStillExists = selectedFolderId != null &&
        folders.any((folder) => folder.id == selectedFolderId);
    final effectiveFolderId = folderStillExists ? selectedFolderId : null;
    final notebooks =
        await repository.listNotebooks(folderId: effectiveFolderId);
    return LibraryState(
      folders: folders,
      notebooks: notebooks,
      selectedFolderId: effectiveFolderId,
      viewMode: viewMode,
      isBusy: isBusy,
      errorMessage: errorMessage,
    );
  }

  void _setData(LibraryState next) {
    if (_disposed) return;
    state = AsyncData<LibraryState>(next);
  }

  void _syncBusyFlag() {
    final latest = state.valueOrNull;
    if (_disposed || latest == null) return;
    final expectedBusy = _busyDepth > 0;
    if (latest.isBusy != expectedBusy) {
      _setData(latest.copyWith(isBusy: expectedBusy));
    }
  }

  Future<T> _runBusy<T>(
    Future<T> Function(LibraryRepository repository) action, {
    bool reloadAfter = false,
  }) async {
    final before = _requireLoadedState();
    _busyDepth++;
    _setData(before.copyWith(isBusy: true, errorMessage: null));
    try {
      final repository = await _repository();
      final result = await action(repository);
      if (reloadAfter) {
        final generation = ++_loadGeneration;
        final latestBeforeFetch = state.valueOrNull;
        if (latestBeforeFetch != null) {
          final refreshed = await _fetchSnapshot(
            repository,
            selectedFolderId: latestBeforeFetch.selectedFolderId,
            viewMode: latestBeforeFetch.viewMode,
            isBusy: _busyDepth - 1 > 0,
            errorMessage: null,
          );
          if (!_disposed && generation == _loadGeneration) {
            final latest = state.valueOrNull;
            if (latest != null) {
              _setData(
                refreshed.copyWith(
                  viewMode: latest.viewMode,
                  isBusy: _busyDepth - 1 > 0,
                ),
              );
            }
          }
        }
      }
      return result;
    } catch (error) {
      final latest = state.valueOrNull;
      if (!_disposed && latest != null) {
        _setData(
          latest.copyWith(
            isBusy: _busyDepth - 1 > 0,
            errorMessage: error.toString(),
          ),
        );
      }
      rethrow;
    } finally {
      _busyDepth = _busyDepth > 0 ? _busyDepth - 1 : 0;
      _syncBusyFlag();
    }
  }

  Future<void> refresh() async {
    final before = state.valueOrNull;
    if (before == null) return;
    final generation = ++_loadGeneration;
    final repository = await _repository();
    final refreshed = await _fetchSnapshot(
      repository,
      selectedFolderId: before.selectedFolderId,
      viewMode: before.viewMode,
      isBusy: _busyDepth > 0,
      errorMessage: null,
    );
    if (_disposed || generation != _loadGeneration) return;
    final latest = state.valueOrNull;
    if (latest == null) return;
    _setData(
      refreshed.copyWith(
        viewMode: latest.viewMode,
        isBusy: _busyDepth > 0,
      ),
    );
  }

  Future<void> selectFolder(String? folderId) async {
    final before = state.valueOrNull;
    if (before == null) return;
    if (before.selectedFolderId == folderId && before.errorMessage == null) {
      return;
    }
    final generation = ++_loadGeneration;
    _busyDepth++;
    _setData(before.copyWith(isBusy: true, errorMessage: null));
    try {
      final repository = await _repository();
      final refreshed = await _fetchSnapshot(
        repository,
        selectedFolderId: folderId,
        viewMode: before.viewMode,
        isBusy: _busyDepth - 1 > 0,
        errorMessage: null,
      );
      if (_disposed || generation != _loadGeneration) return;
      final latest = state.valueOrNull;
      if (latest == null) return;
      _setData(
        refreshed.copyWith(
          viewMode: latest.viewMode,
          isBusy: _busyDepth - 1 > 0,
        ),
      );
    } catch (error) {
      if (!_disposed && generation == _loadGeneration) {
        final latest = state.valueOrNull;
        if (latest != null) {
          _setData(
            latest.copyWith(
              isBusy: _busyDepth - 1 > 0,
              errorMessage: error.toString(),
            ),
          );
        }
      }
      rethrow;
    } finally {
      _busyDepth = _busyDepth > 0 ? _busyDepth - 1 : 0;
      _syncBusyFlag();
    }
  }

  void toggleViewMode() {
    final current = state.valueOrNull;
    if (current == null) return;
    final nextMode = current.viewMode == LibraryViewMode.grid
        ? LibraryViewMode.list
        : LibraryViewMode.grid;
    _setData(current.copyWith(viewMode: nextMode));
  }

  void clearError() {
    final current = state.valueOrNull;
    if (current == null || current.errorMessage == null) return;
    _setData(current.copyWith(errorMessage: null));
  }

  Future<FolderModel> createFolder({
    required String name,
    String? parentFolderId,
    String colorHex = '#0D9488',
  }) {
    return _runBusy(
      (repository) => repository.createFolder(
        name: name.trim(),
        parentFolderId: parentFolderId,
        colorHex: colorHex,
      ),
      reloadAfter: true,
    );
  }

  Future<void> renameFolder(String folderId, String newName) {
    return _runBusy(
      (repository) => repository.renameFolder(folderId, newName.trim()),
      reloadAfter: true,
    );
  }

  Future<void> moveFolder(String folderId, String? newParentFolderId) {
    return _runBusy(
      (repository) => repository.moveFolder(folderId, newParentFolderId),
      reloadAfter: true,
    );
  }

  Future<void> deleteFolder(String folderId) {
    return _runBusy(
      (repository) => repository.deleteFolder(folderId),
      reloadAfter: true,
    );
  }

  Future<NotebookSummary> createNotebook({
    required String title,
    String? folderId,
    required String coverStyle,
    required PaperTemplate defaultTemplate,
    required PageSizePt defaultPageSize,
  }) {
    return _runBusy(
      (repository) => repository.createNotebook(
        title: title.trim(),
        folderId: folderId,
        coverStyle: coverStyle,
        defaultTemplate: defaultTemplate,
        defaultPageSize: defaultPageSize,
      ),
      reloadAfter: true,
    );
  }

  Future<NotebookSummary> importPdfNotebook({
    required Uint8List pdfBytes,
    required String title,
    String? folderId,
    String coverStyle = '#475569',
    PaperTemplate defaultTemplate = PaperTemplate.ruled,
  }) {
    final normalizedTitle = title.trim().isEmpty ? 'Imported PDF' : title.trim();
    return _runBusy(
      (repository) => repository.importPdfNotebook(
        pdfBytes: pdfBytes,
        title: normalizedTitle,
        folderId: folderId,
        coverStyle: coverStyle,
        defaultTemplate: defaultTemplate,
        pdfService: ref.read(pdfDocumentServiceProvider),
      ),
      reloadAfter: true,
    );
  }

  Future<void> renameNotebook(String notebookId, String newTitle) {
    return _runBusy(
      (repository) => repository.renameNotebook(notebookId, newTitle.trim()),
      reloadAfter: true,
    );
  }

  Future<void> moveNotebook(String notebookId, String? folderId) {
    return _runBusy(
      (repository) => repository.moveNotebook(notebookId, folderId),
      reloadAfter: true,
    );
  }

  Future<void> deleteNotebook(String notebookId) {
    return _runBusy(
      (repository) => repository.deleteNotebook(notebookId),
      reloadAfter: true,
    );
  }

  Future<NotebookDocument> loadNotebook(String notebookId) async {
    final repository = await _repository();
    return repository.loadNotebookDocument(notebookId);
  }

  Future<void> savePageContent(
    String notebookId,
    String pageId,
    PageContent content,
  ) async {
    final repository = await _repository();
    await repository.savePageContent(notebookId, pageId, content);
  }

  Future<Uint8List> exportNotebookBackup(String notebookId) {
    return _runBusy((_) async {
      final backupService = await _backupService();
      return backupService.exportNotebook(notebookId);
    });
  }

  Future<Uint8List> exportNotebookPdf(String notebookId) {
    return _runBusy((repository) async {
      final document = await repository.loadNotebookDocument(notebookId);
      final exporter = await ref.read(flattenedPdfExporterProvider.future);
      return exporter.exportNotebook(document);
    });
  }

  Future<Uint8List> exportFullLibraryBackup() {
    return _runBusy((_) async {
      final backupService = await _backupService();
      return backupService.exportLibrary();
    });
  }

  Future<BackupInspection> inspectBackupBytes(Uint8List zipBytes) {
    return _runBusy((_) async {
      final backupService = await _backupService();
      return backupService.inspectArchive(zipBytes);
    });
  }

  Future<RestoreResult> restoreBackupBytes(
    Uint8List zipBytes, {
    BackupConflictStrategy conflictStrategy =
        BackupConflictStrategy.cloneWithNewIds,
  }) {
    return _runBusy(
      (_) async {
        final backupService = await _backupService();
        return backupService.restoreArchive(
          zipBytes,
          conflictStrategy: conflictStrategy,
        );
      },
      reloadAfter: true,
    );
  }
}

/// Provides reactive library state and offline persistence operations.
final libraryControllerProvider =
    AsyncNotifierProvider<LibraryController, LibraryState>(
  LibraryController.new,
);
