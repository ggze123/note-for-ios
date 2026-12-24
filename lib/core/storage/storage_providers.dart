import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../features/editor/pdf/flattened_pdf_exporter.dart';
import '../../features/editor/pdf/pdf_document_service.dart';
import '../../features/library/data/library_repository.dart';
import 'app_database.dart';
import 'asset_store.dart';
import 'backup_archive_service.dart';
import 'page_content_store.dart';

/// Single source of truth for the application's [ThemeMode].
class AppThemeModeNotifier extends Notifier<ThemeMode> {
  @override
  ThemeMode build() => ThemeMode.system;

  void setThemeMode(ThemeMode mode) {
    if (state == mode) return;
    state = mode;
  }

  void cycleThemeMode() {
    final next = switch (state) {
      ThemeMode.system => ThemeMode.light,
      ThemeMode.light => ThemeMode.dark,
      ThemeMode.dark => ThemeMode.system,
    };
    setThemeMode(next);
  }
}

/// Global theme mode provider watched by `NoteEieiApp` and synced with `EditorController`.
final appThemeModeProvider =
    NotifierProvider<AppThemeModeNotifier, ThemeMode>(AppThemeModeNotifier.new);

/// Resolves the app's offline documents directory via `path_provider`.
///
/// Override this provider together with [appDatabaseProvider] (or override
/// [libraryRepositoryProvider] and [backupArchiveServiceProvider] directly)
/// inside tests to avoid touching real OS directories.
final appDocumentsDirectoryProvider = FutureProvider<Directory>((ref) {
  return getApplicationDocumentsDirectory();
});

/// Opens the local Drift SQLite database at `<docs>/noteeiei.sqlite`.
final appDatabaseProvider = FutureProvider<AppDatabase>((ref) async {
  final dir = await ref.watch(appDocumentsDirectoryProvider.future);
  final db = AppDatabase.openAt(File(p.join(dir.path, 'noteeiei.sqlite')));
  ref.onDispose(db.close);
  return db;
});

/// Provides atomic JSON page storage rooted at the documents directory.
final pageContentStoreProvider = FutureProvider<PageContentStore>((ref) async {
  final dir = await ref.watch(appDocumentsDirectoryProvider.future);
  return PageContentStore(dir);
});

/// Provides content-addressed PDF/image binary storage rooted at the documents directory.
final assetStoreProvider = FutureProvider<AssetStore>((ref) async {
  final dir = await ref.watch(appDocumentsDirectoryProvider.future);
  return AssetStore(dir);
});

/// Provides the FIFO-serialized [LibraryRepository].
final libraryRepositoryProvider = FutureProvider<LibraryRepository>((ref) async {
  final db = await ref.watch(appDatabaseProvider.future);
  final pageStore = await ref.watch(pageContentStoreProvider.future);
  final assetStore = await ref.watch(assetStoreProvider.future);
  return LibraryRepository(
    db: db,
    pageStore: pageStore,
    assetStore: assetStore,
  );
});

/// Provides `.noteeiei.zip` export, inspection, and restore services.
final backupArchiveServiceProvider =
    FutureProvider<BackupArchiveService>((ref) async {
  final db = await ref.watch(appDatabaseProvider.future);
  final pageStore = await ref.watch(pageContentStoreProvider.future);
  final assetStore = await ref.watch(assetStoreProvider.future);
  final repository = await ref.watch(libraryRepositoryProvider.future);
  return BackupArchiveService(
    db: db,
    pageStore: pageStore,
    assetStore: assetStore,
    repository: repository,
  );
});

/// Provides PDFium document parsing and rendering backed by `pdfrx`.
final pdfDocumentServiceProvider = Provider<PdfDocumentService>(
  (ref) => PdfrxDocumentService(),
);

/// Provides flattened PDF export combining vector templates/ink and PDF backgrounds.
final flattenedPdfExporterProvider =
    FutureProvider<FlattenedPdfExporter>((ref) async {
  final assetStore = await ref.watch(assetStoreProvider.future);
  final pdfService = ref.watch(pdfDocumentServiceProvider);
  return FlattenedPdfExporter(
    assetStore: assetStore,
    pdfService: pdfService,
  );
});
