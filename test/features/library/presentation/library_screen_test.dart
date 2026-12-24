import 'dart:async';
import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noteeiei/core/geometry/page_coordinate_transform.dart';
import 'package:noteeiei/core/models/page_elements.dart';
import 'package:noteeiei/core/storage/app_database.dart';
import 'package:noteeiei/core/storage/asset_store.dart';
import 'package:noteeiei/core/storage/backup_archive_service.dart';
import 'package:noteeiei/core/storage/page_content_store.dart';
import 'package:noteeiei/core/storage/storage_providers.dart';
import 'package:noteeiei/core/theme/app_theme.dart';
import 'package:noteeiei/features/editor/pdf/pdf_document_service.dart';
import 'package:noteeiei/features/editor/presentation/editor_screen.dart';
import 'package:noteeiei/features/editor/state/editor_controller.dart';
import 'package:noteeiei/features/library/data/library_repository.dart';
import 'package:noteeiei/features/library/models/library_models.dart';
import 'package:noteeiei/features/library/presentation/library_screen.dart';
import 'package:noteeiei/features/library/presentation/library_sidebar.dart';
import 'package:noteeiei/features/library/presentation/notebook_dialogs.dart';
import 'package:noteeiei/features/library/state/library_controller.dart';
import 'package:noteeiei/main.dart';
import 'package:pdf/pdf.dart' as pdf;

final RegExp _emojiPattern = RegExp(
  r'[\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}]',
  unicode: true,
);

class _LibraryTestEnv {
  _LibraryTestEnv({
    required this.tempDir,
    required this.db,
    required this.pageStore,
    required this.assetStore,
    required this.repository,
    required this.backupService,
  });

  final Directory tempDir;
  final AppDatabase db;
  final PageContentStore pageStore;
  final AssetStore assetStore;
  final LibraryRepository repository;
  final BackupArchiveService backupService;

  static Future<_LibraryTestEnv> create() async {
    final tempDir = await Directory.systemTemp.createTemp('noteeiei_task8_');
    final db = AppDatabase.inMemory();
    final pageStore = PageContentStore(tempDir);
    final assetStore = AssetStore(tempDir);
    final repository = LibraryRepository(
      db: db,
      pageStore: pageStore,
      assetStore: assetStore,
    );
    final backupService = BackupArchiveService(
      db: db,
      pageStore: pageStore,
      assetStore: assetStore,
      repository: repository,
    );
    return _LibraryTestEnv(
      tempDir: tempDir,
      db: db,
      pageStore: pageStore,
      assetStore: assetStore,
      repository: repository,
      backupService: backupService,
    );
  }

  List<Override> overrides({PdfDocumentService? pdfService}) => <Override>[
        appDocumentsDirectoryProvider.overrideWith((ref) async => tempDir),
        appDatabaseProvider.overrideWith((ref) async => db),
        pageContentStoreProvider.overrideWith((ref) async => pageStore),
        assetStoreProvider.overrideWith((ref) async => assetStore),
        libraryRepositoryProvider.overrideWith((ref) async => repository),
        backupArchiveServiceProvider.overrideWith((ref) async => backupService),
        if (pdfService != null)
          pdfDocumentServiceProvider.overrideWithValue(pdfService),
      ];

  Future<void> dispose() async {
    await db.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  }
}

Future<Uint8List> _createSampleTwoPagePdfBytes() async {
  final doc = pdf.PdfDocument();
  final page1 = pdf.PdfPage(
    doc,
    pageFormat: const pdf.PdfPageFormat(300, 400, marginAll: 0),
  );
  final g1 = page1.getGraphics();
  g1.setFillColor(const pdf.PdfColor(1.0, 1.0, 1.0));
  g1.drawRect(0, 0, 300, 400);
  g1.fillPath();
  g1.setFillColor(const pdf.PdfColor(13 / 255, 148 / 255, 136 / 255));
  g1.drawRect(0, 300, 300, 100);
  g1.fillPath();

  final page2 = pdf.PdfPage(
    doc,
    pageFormat: const pdf.PdfPageFormat(420, 300, marginAll: 0),
  );
  final g2 = page2.getGraphics();
  g2.setFillColor(const pdf.PdfColor(1.0, 1.0, 1.0));
  g2.drawRect(0, 0, 420, 300);
  g2.fillPath();
  g2.setFillColor(const pdf.PdfColor(29 / 255, 78 / 255, 216 / 255));
  g2.drawRect(0, 200, 420, 100);
  g2.fillPath();

  return doc.save();
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  int maxAttempts = 120,
}) async {
  for (var i = 0; i < maxAttempts; i++) {
    if (condition()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(condition(), isTrue, reason: 'Timed out waiting for async condition.');
}

Future<void> _setViewport(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  late Directory pathProviderDir;

  setUpAll(() async {
    pathProviderDir =
        await Directory.systemTemp.createTemp('noteeiei_lib_pdfrx_cache_');
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      return switch (call.method) {
        'getTemporaryDirectory' ||
        'getApplicationDocumentsDirectory' ||
        'getApplicationSupportDirectory' =>
          pathProviderDir.path,
        _ => null,
      };
    });
  });

  tearDownAll(() async {
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    if (await pathProviderDir.exists()) {
      await pathProviderDir.delete(recursive: true);
    }
  });

  group('LibraryScreen & App Root Wiring', () {
    late _LibraryTestEnv env;

    setUp(() async {
      env = await _LibraryTestEnv.create();
    });

    tearDown(() async {
      await env.dispose();
    });

    Future<ProviderContainer> pumpLibraryApp(
      WidgetTester tester, {
      Size viewport = const Size(1024, 768),
      PickBackupFileFn? pickBackupFile,
      SaveBackupFileFn? saveBackupFile,
      PickPdfFileFn? pickPdfFile,
      SavePdfFileFn? savePdfFile,
      PdfDocumentService? pdfService,
      bool useRootApp = false,
    }) async {
      await _setViewport(tester, viewport);
      final container = ProviderContainer(
        overrides: env.overrides(pdfService: pdfService),
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: useRootApp
              ? const NoteEieiApp()
              : Consumer(
                  builder: (context, ref, _) {
                    final themeMode = ref.watch(appThemeModeProvider);
                    return MaterialApp(
                      title: 'NoteEiei',
                      theme: AppTheme.light(),
                      darkTheme: AppTheme.dark(),
                      themeMode: themeMode,
                      home: LibraryScreen(
                        pickBackupFile: pickBackupFile,
                        saveBackupFile: saveBackupFile,
                        pickPdfFile: pickPdfFile,
                        savePdfFile: savePdfFile,
                      ),
                    );
                  },
                ),
        ),
      );
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pumpAndSettle();
      return container;
    }

    testWidgets(
      'renders branding, All Notes, backup card, CTAs, >=44x44 targets, and zero emojis',
      (tester) async {
        await pumpLibraryApp(tester, useRootApp: true);

        expect(find.byType(LibraryScreen), findsOneWidget);
        expect(find.text('NoteEiei'), findsOneWidget);
        expect(find.text('All Notes'), findsWidgets);
        expect(find.textContaining('.noteeiei.zip'), findsWidgets);
        expect(find.text('+ New Notebook'), findsWidgets);
        expect(find.text('Import PDF'), findsOneWidget);

        // Zero emojis in rendered Text widgets.
        for (final textWidget in tester.widgetList<Text>(find.byType(Text))) {
          final value = textWidget.data ?? textWidget.textSpan?.toPlainText() ?? '';
          expect(
            _emojiPattern.hasMatch(value),
            isFalse,
            reason: 'Unexpected emoji in UI text: "$value"',
          );
        }

        // Verify key interactive controls meet >= 44x44 touch target minimum.
        final controlFinders = <String, Finder>{
          '+ New Notebook': find.widgetWithText(FilledButton, '+ New Notebook'),
          'Import PDF': find.widgetWithText(OutlinedButton, 'Import PDF'),
          'Export All': find.widgetWithText(FilledButton, 'Export All'),
          'Restore': find.widgetWithText(OutlinedButton, 'Restore'),
          'New Folder': find.byTooltip('New Folder'),
          'Theme Toggle': find.byTooltip('Theme: System'),
          'View Mode Toggle': find.byTooltip('Switch to List View'),
        };

        for (final entry in controlFinders.entries) {
          expect(entry.value, findsOneWidget, reason: 'Missing ${entry.key}');
          final size = tester.getSize(entry.value);
          expect(
            size.width,
            greaterThanOrEqualTo(44.0),
            reason: '${entry.key} width ${size.width} < 44',
          );
          expect(
            size.height,
            greaterThanOrEqualTo(44.0),
            reason: '${entry.key} height ${size.height} < 44',
          );
        }

        // Import PDF is wired and enabled once storage finishes loading.
        final importButton = tester.widget<OutlinedButton>(
          find.widgetWithText(OutlinedButton, 'Import PDF'),
        );
        expect(importButton.onPressed, isNotNull);
      },
    );

    testWidgets(
      'keeps NoteEiei visible synchronously during AsyncLoading',
      (tester) async {
        await _setViewport(tester, const Size(1024, 768));
        final completer = Completer<LibraryRepository>();
        final container = ProviderContainer(
          overrides: <Override>[
            libraryRepositoryProvider.overrideWith((ref) => completer.future),
          ],
        );
        addTearDown(() {
          if (!completer.isCompleted) {
            completer.complete(env.repository);
          }
          container.dispose();
        });

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const NoteEieiApp(),
          ),
        );

        expect(find.text('NoteEiei'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'responsive layout: 1024x768 split sidebar (232pt) and 500x800 drawer without overflow',
      (tester) async {
        await pumpLibraryApp(tester, viewport: const Size(1024, 768));
        expect(find.byType(LibrarySidebar), findsOneWidget);
        expect(tester.getSize(find.byType(LibrarySidebar)).width, 232.0);
        expect(find.byTooltip('Open Folders'), findsNothing);
        expect(tester.takeException(), isNull);

        await pumpLibraryApp(tester, viewport: const Size(500, 800));
        expect(find.byTooltip('Open Folders'), findsOneWidget);
        expect(tester.getSize(find.byTooltip('Open Folders')).width,
            greaterThanOrEqualTo(44.0));
        expect(tester.getSize(find.byTooltip('Open Folders')).height,
            greaterThanOrEqualTo(44.0));
        expect(tester.takeException(), isNull);

        await tester.tap(find.byTooltip('Open Folders'));
        await tester.pumpAndSettle();
        expect(find.byType(Drawer), findsOneWidget);
        expect(find.byType(LibrarySidebar), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'creates folder and notebook via dialog (A5 Portrait, Grid, #C2410C) and toggles Grid/List view',
      (tester) async {
        await pumpLibraryApp(tester);

        // Create folder
        await tester.tap(find.byTooltip('New Folder'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'Physics 101');
        await tester.tap(find.widgetWithText(FilledButton, 'Create'));
        await tester.pump();
        await _pumpUntil(
          tester,
          () => find.text('Physics 101').evaluate().isNotEmpty,
        );
        await tester.pumpAndSettle();
        expect(find.text('Physics 101'), findsOneWidget);

        // Open CreateNotebookDialog
        await tester.tap(find.widgetWithText(FilledButton, '+ New Notebook'));
        await tester.pumpAndSettle();
        expect(find.byType(CreateNotebookDialog), findsOneWidget);

        await tester.enterText(
          find.descendant(
            of: find.byType(CreateNotebookDialog),
            matching: find.byType(TextField),
          ),
          'Mechanics Notes',
        );
        // Select cover color #C2410C
        await tester.tap(find.byTooltip('Cover color #C2410C'));
        await tester.pump();
        // Select A5 Portrait page size
        await tester.tap(find.text('A5 Portrait'));
        await tester.pump();
        // Select Grid template
        await tester.tap(find.text('Grid'));
        await tester.pump();

        await tester.tap(
          find.descendant(
            of: find.byType(CreateNotebookDialog),
            matching: find.widgetWithText(FilledButton, 'Create'),
          ),
        );
        await tester.pump();
        await _pumpUntil(
          tester,
          () => find.byType(CreateNotebookDialog).evaluate().isEmpty &&
              find.byType(LinearProgressIndicator).evaluate().isEmpty &&
              find.text('Mechanics Notes').evaluate().isNotEmpty,
        );
        await tester.pumpAndSettle();

        final notebooks = await tester.runAsync(env.repository.listNotebooks);
        expect(notebooks, hasLength(1));
        final created = notebooks!.single;
        expect(created.title, 'Mechanics Notes');
        expect(created.coverStyle, '#C2410C');
        expect(created.defaultPaperTemplate, PaperTemplate.grid);
        expect(created.defaultPageWidthPt, PageSizePt.a5Portrait.width);
        expect(created.defaultPageHeightPt, PageSizePt.a5Portrait.height);

        // Toggle Grid -> List -> Grid
        await tester.tap(find.byTooltip('Switch to List View'));
        await tester.pumpAndSettle();
        expect(find.text('Mechanics Notes'), findsOneWidget);
        expect(find.byTooltip('Switch to Grid View'), findsOneWidget);

        await tester.tap(find.byTooltip('Switch to Grid View'));
        await tester.pumpAndSettle();
        expect(find.text('Mechanics Notes'), findsOneWidget);
        expect(find.byTooltip('Switch to List View'), findsOneWidget);
      },
    );

    testWidgets(
      'end-to-end: open notebook, draw stroke, return to library, reopen, stroke persists',
      (tester) async {
        final created = (await tester.runAsync(
          () => env.repository.createNotebook(
            title: 'Chemistry Lab',
            coverStyle: '#0D9488',
            defaultTemplate: PaperTemplate.ruled,
            defaultPageSize: PageSizePt.a4Portrait,
          ),
        ))!;

        final container = await pumpLibraryApp(tester);
        expect(find.text('Chemistry Lab'), findsOneWidget);

        // Open notebook
        await tester.tap(find.text('Chemistry Lab'));
        await tester.pump();
        await _pumpUntil(
          tester,
          () => find.byType(EditorScreen).evaluate().isNotEmpty,
        );
        await tester.pumpAndSettle();

        final editorController = container.read(editorControllerProvider.notifier);
        final pageId = container.read(editorControllerProvider).pages.first.pageId;
        editorController.beginPointerStroke(
          pageId: pageId,
          pagePointPt: const Offset(100, 120),
          kind: PointerDeviceKind.stylus,
          pressure: 0.6,
          pressureMin: 0.0,
          pressureMax: 1.0,
          tilt: 0.0,
          orientation: 0.0,
          timestampMs: 0,
        );
        editorController.updatePointerStroke(
          pagePointPt: const Offset(220, 160),
          kind: PointerDeviceKind.stylus,
          pressure: 0.8,
          pressureMin: 0.0,
          pressureMax: 1.0,
          tilt: 0.0,
          orientation: 0.0,
          timestampMs: 16,
        );
        editorController.endPointerStroke();
        await tester.pump();

        // Tap Back to Library (flushes debounced save automatically)
        await tester.tap(find.byTooltip('Back to Library'));
        await _pumpUntil(
          tester,
          () => find.byType(LibraryScreen).evaluate().isNotEmpty &&
              find.byType(EditorScreen).evaluate().isEmpty,
        );
        await tester.pumpAndSettle();

        // Verify stroke was written to disk
        final savedDoc = await tester.runAsync(
          () => env.repository.loadNotebookDocument(created.id),
        );
        expect(savedDoc!.pages.first.content.strokes, hasLength(1));

        // Reopen notebook and verify stroke is loaded
        await tester.tap(find.text('Chemistry Lab'));
        await _pumpUntil(
          tester,
          () => find.byType(EditorScreen).evaluate().isNotEmpty,
        );
        await tester.pumpAndSettle();

        final reopenedState = container.read(editorControllerProvider);
        expect(reopenedState.notebookId, created.id);
        expect(reopenedState.pages.first.content.strokes, hasLength(1));
      },
    );

    testWidgets(
      'RestoreConflictDialog defaults to cloneWithNewIds and returns overwrite only when selected',
      (tester) async {
        final inspection = BackupInspection(
          schemaVersion: 1,
          scope: BackupScope.library,
          exportedAt: DateTime.utc(2026, 12, 23, 12, 0),
          folderCount: 2,
          notebookCount: 3,
          pageCount: 12,
          conflictingNotebookIds: const <String>['nb-1'],
          conflictingFolderIds: const <String>['f-1'],
        );

        BackupConflictStrategy? firstResult;
        BackupConflictStrategy? secondResult;

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light(),
            home: Builder(
              builder: (context) => Scaffold(
                body: Column(
                  children: <Widget>[
                    TextButton(
                      onPressed: () async {
                        firstResult = await showDialog<BackupConflictStrategy>(
                          context: context,
                          builder: (_) =>
                              RestoreConflictDialog(inspection: inspection),
                        );
                      },
                      child: const Text('Open First'),
                    ),
                    TextButton(
                      onPressed: () async {
                        secondResult = await showDialog<BackupConflictStrategy>(
                          context: context,
                          builder: (_) =>
                              RestoreConflictDialog(inspection: inspection),
                        );
                      },
                      child: const Text('Open Second'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        // Default selection -> cloneWithNewIds
        await tester.tap(find.text('Open First'));
        await tester.pumpAndSettle();
        expect(find.textContaining('2 folders'), findsOneWidget);
        expect(find.textContaining('3 notebooks'), findsOneWidget);
        expect(find.textContaining('12 pages'), findsOneWidget);
        await tester.tap(find.widgetWithText(FilledButton, 'Restore'));
        await tester.pumpAndSettle();
        expect(firstResult, BackupConflictStrategy.cloneWithNewIds);

        // Explicit Overwrite selection -> overwrite
        await tester.tap(find.text('Open Second'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Overwrite Existing'));
        await tester.pump();
        await tester.tap(find.widgetWithText(FilledButton, 'Restore'));
        await tester.pumpAndSettle();
        expect(secondResult, BackupConflictStrategy.overwrite);
      },
    );

    testWidgets(
      'backup export and restore flow uses injected callbacks without OS dialogs',
      (tester) async {
        await tester.runAsync(
          () => env.repository.createNotebook(
            title: 'Backup Subject',
            coverStyle: '#475569',
            defaultTemplate: PaperTemplate.dotted,
            defaultPageSize: PageSizePt.letterPortrait,
          ),
        );

        Uint8List? exportedBytes;
        String? suggestedName;

        await pumpLibraryApp(
          tester,
          saveBackupFile: ({
            required String suggestedFileName,
            required Uint8List bytes,
          }) async {
            suggestedName = suggestedFileName;
            exportedBytes = bytes;
            return 'saved/$suggestedFileName';
          },
          pickBackupFile: () async => exportedBytes,
        );

        await tester.tap(find.widgetWithText(FilledButton, 'Export All'));
        await _pumpUntil(tester, () => exportedBytes != null);
        await tester.pumpAndSettle();
        expect(suggestedName, endsWith('.noteeiei.zip'));

        await tester.tap(find.widgetWithText(OutlinedButton, 'Restore'));
        await _pumpUntil(
          tester,
          () => find.byType(RestoreConflictDialog).evaluate().isNotEmpty,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Restore'));
        await _pumpUntil(
          tester,
          () => find.textContaining('Restored').evaluate().isNotEmpty,
        );

        final allNotebooks = await tester.runAsync(env.repository.listNotebooks);
        expect(allNotebooks, hasLength(2));
      },
    );

    testWidgets(
      'light/dark theme toggle updates LibraryScreen surface and desk colors',
      (tester) async {
        final container = await pumpLibraryApp(tester);
        container.read(appThemeModeProvider.notifier).setThemeMode(ThemeMode.light);
        await tester.pumpAndSettle();

        Scaffold scaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
        expect(scaffold.backgroundColor, NoteEieiColors.light.desk);
        final headerBar = find.byKey(const ValueKey<String>('library_header_bar'));
        expect(
          (tester.widget<DecoratedBox>(headerBar).decoration as BoxDecoration)
              .color,
          NoteEieiColors.light.surface,
        );

        await tester.tap(find.byTooltip('Theme: Light'));
        await tester.pumpAndSettle();
        expect(container.read(appThemeModeProvider), ThemeMode.dark);

        scaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
        expect(scaffold.backgroundColor, NoteEieiColors.dark.desk);
        expect(
          (tester.widget<DecoratedBox>(headerBar).decoration as BoxDecoration)
              .color,
          NoteEieiColors.dark.surface,
        );
      },
    );

    test('EditorController.cycleThemeMode syncs appThemeModeProvider without wiping pages or undo history', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final editorController = container.read(editorControllerProvider.notifier);
      final initialPageId =
          container.read(editorControllerProvider).pages.first.pageId;
      editorController.beginPointerStroke(
        pageId: initialPageId,
        pagePointPt: const Offset(20, 20),
        kind: PointerDeviceKind.stylus,
        pressure: 0.5,
        pressureMin: 0.0,
        pressureMax: 1.0,
        tilt: 0.0,
        orientation: 0.0,
        timestampMs: 0,
      );
      editorController.updatePointerStroke(
        pagePointPt: const Offset(80, 80),
        kind: PointerDeviceKind.stylus,
        pressure: 0.5,
        pressureMin: 0.0,
        pressureMax: 1.0,
        tilt: 0.0,
        orientation: 0.0,
        timestampMs: 16,
      );
      editorController.endPointerStroke();

      expect(container.read(editorControllerProvider).canUndo, isTrue);
      expect(
        container.read(editorControllerProvider).pages.first.content.strokes,
        hasLength(1),
      );
      expect(container.read(appThemeModeProvider), ThemeMode.system);

      editorController.cycleThemeMode();
      expect(container.read(appThemeModeProvider), ThemeMode.light);
      expect(container.read(editorControllerProvider).themeMode, ThemeMode.light);
      expect(
        container.read(editorControllerProvider).pages.first.pageId,
        initialPageId,
      );
      expect(
        container.read(editorControllerProvider).pages.first.content.strokes,
        hasLength(1),
      );
      expect(container.read(editorControllerProvider).canUndo, isTrue);

      // Reverse sync: updating appThemeModeProvider also updates EditorController
      container.read(appThemeModeProvider.notifier).setThemeMode(ThemeMode.dark);
      expect(container.read(editorControllerProvider).themeMode, ThemeMode.dark);
      expect(
        container.read(editorControllerProvider).pages.first.pageId,
        initialPageId,
      );
      expect(container.read(editorControllerProvider).canUndo, isTrue);
    });

    testWidgets(
      'long folder name ellipsizes in narrow 500x800 header without overflow',
      (tester) async {
        const longName =
            'Very Long University Semester Two Thermodynamics And Quantum Chemistry Folder';
        final folder = await tester.runAsync(
          () => env.repository.createFolder(name: longName),
        );

        final container =
            await pumpLibraryApp(tester, viewport: const Size(500, 800));
        await tester.runAsync(
          () => container
              .read(libraryControllerProvider.notifier)
              .selectFolder(folder!.id),
        );
        await tester.pumpAndSettle();

        expect(find.text(longName), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'deeply nested long folder names render without overflow in CreateNotebookDialog and MoveToFolderDialog',
      (tester) async {
        final deepFolders = <FolderModel>[];
        String? parentId;
        for (var depth = 0; depth < 7; depth++) {
          final id = 'deep-folder-$depth';
          deepFolders.add(
            FolderModel(
              id: id,
              name:
                  'Depth $depth Super Long Nested Folder Name That Must Ellipsize Cleanly',
              parentFolderId: parentId,
              colorHex: '#0D9488',
              createdAt: depth,
              updatedAt: depth,
              syncVersion: 0,
            ),
          );
          parentId = id;
        }

        await _setViewport(tester, const Size(500, 800));
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light(),
            home: Builder(
              builder: (context) => Scaffold(
                body: Column(
                  children: <Widget>[
                    TextButton(
                      onPressed: () => showDialog<void>(
                        context: context,
                        builder: (_) =>
                            CreateNotebookDialog(folders: deepFolders),
                      ),
                      child: const Text('Open Create'),
                    ),
                    TextButton(
                      onPressed: () => showDialog<void>(
                        context: context,
                        builder: (_) => MoveToFolderDialog(
                          title: 'Move Notebook',
                          folders: deepFolders,
                        ),
                      ),
                      child: const Text('Open Move'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Create'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.tap(find.byType(DropdownButtonFormField<String?>));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('All Notes (Root)').last);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open Move'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'keeps trailing PopupMenuButton semantically separate from primary folder and notebook buttons',
      (tester) async {
        final semanticsHandle = tester.ensureSemantics();
        try {
          await tester.runAsync(() async {
            await env.repository.createFolder(name: 'Biology');
            await env.repository.createNotebook(
              title: 'Cell Notes',
              coverStyle: '#0D9488',
              defaultTemplate: PaperTemplate.ruled,
              defaultPageSize: PageSizePt.a4Portrait,
            );
          });

          await pumpLibraryApp(tester);

          // Verify sidebar folder menu button is not inside the folder's Semantics(button: true) node.
          final folderMenu = find.byTooltip('Folder actions: Biology');
          expect(folderMenu, findsOneWidget);
          expect(
            find.ancestor(
              of: folderMenu,
              matching: find.byWidgetPredicate(
                (w) =>
                    w is Semantics &&
                    w.properties.button == true &&
                    w.properties.label == 'Biology',
              ),
            ),
            findsNothing,
          );

          // Verify grid notebook menu button is not inside the card's Semantics(button: true) node.
          final gridNotebookMenu = find.byTooltip('Notebook actions: Cell Notes');
          expect(gridNotebookMenu, findsOneWidget);
          expect(
            find.ancestor(
              of: gridNotebookMenu,
              matching: find.byWidgetPredicate(
                (w) =>
                    w is Semantics &&
                    w.properties.button == true &&
                    w.properties.label == 'Cell Notes, 1 page',
              ),
            ),
            findsNothing,
          );

          // Switch to list view and verify again.
          await tester.tap(find.byTooltip('Switch to List View'));
          await tester.pumpAndSettle();
          final listNotebookMenu = find.byTooltip('Notebook actions: Cell Notes');
          expect(listNotebookMenu, findsOneWidget);
          expect(
            find.ancestor(
              of: listNotebookMenu,
              matching: find.byWidgetPredicate(
                (w) =>
                    w is Semantics &&
                    w.properties.button == true &&
                    w.properties.label == 'Cell Notes, 1 page',
              ),
            ),
            findsNothing,
          );
        } finally {
          semanticsHandle.dispose();
        }
      },
    );

    testWidgets(
      'LibraryController guards AsyncLoading, prevents out-of-order selectFolder revert, and disables actions while isBusy',
      (tester) async {
        final loadingCompleter = Completer<LibraryRepository>();
        final loadingContainer = ProviderContainer(
          overrides: <Override>[
            libraryRepositoryProvider
                .overrideWith((ref) => loadingCompleter.future),
          ],
        );
        addTearDown(() {
          if (!loadingCompleter.isCompleted) {
            loadingCompleter.complete(env.repository);
          }
          loadingContainer.dispose();
        });

        // During AsyncLoading, refresh/selectFolder return early and _runBusy throws without clobbering loading state.
        final loadingNotifier =
            loadingContainer.read(libraryControllerProvider.notifier);
        await loadingNotifier.refresh();
        await loadingNotifier.selectFolder('missing');
        expect(loadingContainer.read(libraryControllerProvider).isLoading, isTrue);
        await expectLater(
          () => loadingNotifier.createFolder(name: 'Early'),
          throwsStateError,
        );
        expect(loadingContainer.read(libraryControllerProvider).isLoading, isTrue);

        // Test out-of-order selectFolder completion and isBusy UI disabling.
        final folder1Gate = Completer<void>();
        final folder1Entered = Completer<void>();
        final folder2Gate = Completer<void>();
        final folder2Entered = Completer<void>();
        final gatedRepo = _GatedLibraryRepository(
          db: env.db,
          pageStore: env.pageStore,
          assetStore: env.assetStore,
          onListNotebooks: (folderId) async {
            if (folderId == 'f-slow') {
              if (!folder1Entered.isCompleted) folder1Entered.complete();
              await folder1Gate.future;
            } else if (folderId == 'f-fast') {
              if (!folder2Entered.isCompleted) folder2Entered.complete();
              await folder2Gate.future;
            }
          },
        );
        await tester.runAsync(() async {
          final f1 = await env.repository.createFolder(name: 'Slow Folder');
          final f2 = await env.repository.createFolder(name: 'Fast Folder');
          gatedRepo.aliasFolderId(f1.id, 'f-slow');
          gatedRepo.aliasFolderId(f2.id, 'f-fast');
          await env.repository.createNotebook(
            title: 'Visible NB',
            folderId: f2.id,
            coverStyle: '#0D9488',
            defaultTemplate: PaperTemplate.ruled,
            defaultPageSize: PageSizePt.a4Portrait,
          );
        });

        await _setViewport(tester, const Size(1024, 768));
        final container = ProviderContainer(
          overrides: <Override>[
            appDocumentsDirectoryProvider.overrideWith((ref) async => env.tempDir),
            appDatabaseProvider.overrideWith((ref) async => env.db),
            pageContentStoreProvider.overrideWith((ref) async => env.pageStore),
            assetStoreProvider.overrideWith((ref) async => env.assetStore),
            libraryRepositoryProvider.overrideWith((ref) async => gatedRepo),
            backupArchiveServiceProvider
                .overrideWith((ref) async => env.backupService),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const NoteEieiApp(),
          ),
        );
        await _pumpUntil(
          tester,
          () => container.read(libraryControllerProvider).hasValue,
        );
        await tester.pumpAndSettle();

        final notifier = container.read(libraryControllerProvider.notifier);
        final folders = container.read(libraryControllerProvider).requireValue.folders;
        final slowFolder = folders.firstWhere((f) => f.name == 'Slow Folder');
        final fastFolder = folders.firstWhere((f) => f.name == 'Fast Folder');

        final slowFuture = notifier.selectFolder(slowFolder.id);
        await _pumpUntil(tester, () => folder1Entered.isCompleted);
        await tester.pump();

        // While isBusy is true, sidebar and notebook card interactions are disabled.
        expect(container.read(libraryControllerProvider).requireValue.isBusy, isTrue);
        final allNotesInkWell = tester.widget<InkWell>(
          find.descendant(
            of: find.byWidgetPredicate(
              (w) => w is Semantics && w.properties.label == 'All Notes',
            ),
            matching: find.byType(InkWell),
          ),
        );
        expect(allNotesInkWell.onTap, isNull);
        final notebookMenuFinder = find.ancestor(
          of: find.byTooltip('Notebook actions: Visible NB'),
          matching: find.byWidgetPredicate((w) => w is PopupMenuButton),
        );
        final notebookMenu =
            tester.widget<PopupMenuButton<dynamic>>(notebookMenuFinder);
        expect(notebookMenu.enabled, isFalse);

        // Start a newer selection and let it finish before the older slow request.
        final fastFuture = notifier.selectFolder(fastFolder.id);
        await _pumpUntil(tester, () => folder2Entered.isCompleted);
        folder2Gate.complete();
        await tester.runAsync(() => fastFuture);
        await tester.pump();

        // Older request completes now; must NOT revert selectedFolderId or clear isBusy wrongly.
        expect(container.read(libraryControllerProvider).requireValue.isBusy, isTrue);
        folder1Gate.complete();
        await tester.runAsync(() => slowFuture);
        await tester.pump();

        final finalState = container.read(libraryControllerProvider).requireValue;
        expect(finalState.selectedFolderId, fastFolder.id);
        expect(finalState.isBusy, isFalse);
        expect(finalState.notebooks.single.title, 'Visible NB');
      },
    );

    testWidgets(
      'system/swipe back (maybePop) flushes pending writes and blocks pop on save failure',
      (tester) async {
        final flakyRepo = _FlakySaveRepository(
          db: env.db,
          pageStore: env.pageStore,
          assetStore: env.assetStore,
        );
        final created = (await tester.runAsync(
          () => flakyRepo.createNotebook(
            title: 'Swipe Back Lab',
            coverStyle: '#0D9488',
            defaultTemplate: PaperTemplate.ruled,
            defaultPageSize: PageSizePt.a4Portrait,
          ),
        ))!;

        await _setViewport(tester, const Size(1024, 768));
        final container = ProviderContainer(
          overrides: <Override>[
            appDocumentsDirectoryProvider.overrideWith((ref) async => env.tempDir),
            appDatabaseProvider.overrideWith((ref) async => env.db),
            pageContentStoreProvider.overrideWith((ref) async => env.pageStore),
            assetStoreProvider.overrideWith((ref) async => env.assetStore),
            libraryRepositoryProvider.overrideWith((ref) async => flakyRepo),
            backupArchiveServiceProvider
                .overrideWith((ref) async => env.backupService),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const NoteEieiApp(),
          ),
        );
        await _pumpUntil(
          tester,
          () => find.text('Swipe Back Lab').evaluate().isNotEmpty,
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Swipe Back Lab'));
        await _pumpUntil(
          tester,
          () => find.byType(EditorScreen).evaluate().isNotEmpty,
        );
        await tester.pumpAndSettle();

        final editorController = container.read(editorControllerProvider.notifier);
        final pageId = container.read(editorControllerProvider).pages.first.pageId;
        editorController.beginPointerStroke(
          pageId: pageId,
          pagePointPt: const Offset(40, 40),
          kind: PointerDeviceKind.stylus,
          pressure: 0.6,
          pressureMin: 0.0,
          pressureMax: 1.0,
          tilt: 0.0,
          orientation: 0.0,
          timestampMs: 0,
        );
        editorController.updatePointerStroke(
          pagePointPt: const Offset(120, 90),
          kind: PointerDeviceKind.stylus,
          pressure: 0.8,
          pressureMin: 0.0,
          pressureMax: 1.0,
          tilt: 0.0,
          orientation: 0.0,
          timestampMs: 16,
        );
        editorController.endPointerStroke();

        // Fail save first: maybePop() must keep EditorScreen open and show error.
        flakyRepo.failSave = true;
        final navigator = Navigator.of(tester.element(find.byType(EditorScreen)));
        unawaited(navigator.maybePop());
        await _pumpUntil(
          tester,
          () => find
              .text('Could not save latest changes. Please try again.')
              .evaluate()
              .isNotEmpty,
        );
        expect(find.byType(EditorScreen), findsOneWidget);

        // Allow save to succeed: maybePop() must flush and return to LibraryScreen.
        flakyRepo.failSave = false;
        unawaited(navigator.maybePop());
        await _pumpUntil(
          tester,
          () => find.byType(EditorScreen).evaluate().isEmpty,
        );
        await tester.pumpAndSettle();

        final savedDoc = await tester.runAsync(
          () => flakyRepo.loadNotebookDocument(created.id),
        );
        expect(savedDoc!.pages.first.content.strokes, hasLength(1));
      },
    );

    testWidgets(
      'concurrent maybePop calls and Back button during slow flush pop EditorScreen only once',
      (tester) async {
        final saveEntered = Completer<void>();
        final saveGate = Completer<void>();
        final flakyRepo = _FlakySaveRepository(
          db: env.db,
          pageStore: env.pageStore,
          assetStore: env.assetStore,
          onBeforeSave: () async {
            if (!saveEntered.isCompleted) saveEntered.complete();
            await saveGate.future;
          },
        );
        final created = (await tester.runAsync(
          () => flakyRepo.createNotebook(
            title: 'Reentrant Pop Lab',
            coverStyle: '#0D9488',
            defaultTemplate: PaperTemplate.ruled,
            defaultPageSize: PageSizePt.a4Portrait,
          ),
        ))!;

        await _setViewport(tester, const Size(1024, 768));
        final container = ProviderContainer(
          overrides: <Override>[
            appDocumentsDirectoryProvider.overrideWith((ref) async => env.tempDir),
            appDatabaseProvider.overrideWith((ref) async => env.db),
            pageContentStoreProvider.overrideWith((ref) async => env.pageStore),
            assetStoreProvider.overrideWith((ref) async => env.assetStore),
            libraryRepositoryProvider.overrideWith((ref) async => flakyRepo),
            backupArchiveServiceProvider
                .overrideWith((ref) async => env.backupService),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const NoteEieiApp(),
          ),
        );
        await _pumpUntil(
          tester,
          () => find.text('Reentrant Pop Lab').evaluate().isNotEmpty,
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Reentrant Pop Lab'));
        await _pumpUntil(
          tester,
          () => find.byType(EditorScreen).evaluate().isNotEmpty,
        );
        await tester.pumpAndSettle();

        final editorController = container.read(editorControllerProvider.notifier);
        final pageId = container.read(editorControllerProvider).pages.first.pageId;
        editorController.beginPointerStroke(
          pageId: pageId,
          pagePointPt: const Offset(30, 30),
          kind: PointerDeviceKind.stylus,
          pressure: 0.6,
          pressureMin: 0.0,
          pressureMax: 1.0,
          tilt: 0.0,
          orientation: 0.0,
          timestampMs: 0,
        );
        editorController.updatePointerStroke(
          pagePointPt: const Offset(100, 80),
          kind: PointerDeviceKind.stylus,
          pressure: 0.8,
          pressureMin: 0.0,
          pressureMax: 1.0,
          tilt: 0.0,
          orientation: 0.0,
          timestampMs: 16,
        );
        editorController.endPointerStroke();

        final navigator =
            Navigator.of(tester.element(find.byType(EditorScreen)));
        // Fire two maybePop() calls and a Back tap while save is blocked in flight.
        unawaited(navigator.maybePop());
        await _pumpUntil(tester, () => saveEntered.isCompleted);
        unawaited(navigator.maybePop());
        await tester.tap(find.byTooltip('Back to Library'));
        await tester.pump();

        saveGate.complete();
        await _pumpUntil(
          tester,
          () => find.byType(EditorScreen).evaluate().isEmpty,
        );
        await tester.pumpAndSettle();

        expect(find.byType(EditorScreen), findsNothing);
        expect(find.byType(LibraryScreen), findsOneWidget);
        expect(find.text('Reentrant Pop Lab'), findsOneWidget);
        expect(tester.takeException(), isNull);

        final savedDoc = await tester.runAsync(
          () => flakyRepo.loadNotebookDocument(created.id),
        );
        expect(savedDoc!.pages.first.content.strokes, hasLength(1));
      },
    );

    testWidgets(
      'light mode uses textPrimary on primarySoft and RestoreConflictDialog overwrite banner',
      (tester) async {
        final container = await pumpLibraryApp(tester);
        container
            .read(appThemeModeProvider.notifier)
            .setThemeMode(ThemeMode.light);
        await tester.pumpAndSettle();

        final light = NoteEieiColors.light;

        // Selected sidebar nav item ('All Notes'): textPrimary on primarySoft, primary icon.
        final allNotesText = tester.widget<Text>(
          find.descendant(
            of: find.byType(LibrarySidebar),
            matching: find.text('All Notes'),
          ),
        );
        expect(allNotesText.style?.color, light.textPrimary);
        final allNotesIcon = tester.widget<Icon>(
          find.descendant(
            of: find.byType(LibrarySidebar),
            matching: find.byIcon(Icons.library_books_rounded),
          ),
        );
        expect(allNotesIcon.color, light.primary);

        final dialogContext = tester.element(find.byType(LibraryScreen));

        // Selected _OptionChipButton in CreateNotebookDialog ('Grid').
        unawaited(
          showDialog<NotebookCreationSpec>(
            context: dialogContext,
            builder: (_) => const CreateNotebookDialog(folders: <FolderModel>[]),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Grid'));
        await tester.pump();
        final gridChipText = tester.widget<Text>(
          find.descendant(
            of: find.byType(CreateNotebookDialog),
            matching: find.text('Grid'),
          ),
        );
        expect(gridChipText.style?.color, light.textPrimary);
        final gridChipMaterial = tester.widget<Material>(
          find
              .ancestor(
                of: find.text('Grid'),
                matching: find.byType(Material),
              )
              .first,
        );
        expect(gridChipMaterial.color, light.primarySoft);
        final gridChipShape = gridChipMaterial.shape! as RoundedRectangleBorder;
        expect(gridChipShape.side.color, light.primary);
        await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
        await tester.pumpAndSettle();

        // Selected _FolderDestinationTile in MoveToFolderDialog ('All Notes (Root)').
        unawaited(
          showDialog<FolderMoveSelection>(
            context: dialogContext,
            builder: (_) => const MoveToFolderDialog(
              title: 'Move Notebook',
              folders: <FolderModel>[],
            ),
          ),
        );
        await tester.pumpAndSettle();
        final rootTileText = tester.widget<Text>(
          find.descendant(
            of: find.byType(MoveToFolderDialog),
            matching: find.text('All Notes (Root)'),
          ),
        );
        expect(rootTileText.style?.color, light.textPrimary);
        final rootTileIcon = tester.widget<Icon>(
          find.descendant(
            of: find.byType(MoveToFolderDialog),
            matching: find.byIcon(Icons.library_books_outlined),
          ),
        );
        expect(rootTileIcon.color, light.primary);
        final rootTileMaterial = tester.widget<Material>(
          find
              .ancestor(
                of: find.text('All Notes (Root)'),
                matching: find.byType(Material),
              )
              .first,
        );
        expect(rootTileMaterial.color, light.primarySoft);
        await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
        await tester.pumpAndSettle();

        // RestoreConflictDialog overwrite warning banner: textPrimary text, destructive icon/border.
        final inspection = BackupInspection(
          schemaVersion: 1,
          scope: BackupScope.library,
          exportedAt: DateTime.utc(2026, 12, 23, 12, 0),
          folderCount: 1,
          notebookCount: 1,
          pageCount: 2,
          conflictingNotebookIds: const <String>['nb-1'],
          conflictingFolderIds: const <String>[],
        );
        unawaited(
          showDialog<BackupConflictStrategy>(
            context: dialogContext,
            builder: (_) => RestoreConflictDialog(inspection: inspection),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Overwrite Existing'));
        await tester.pump();
        final warningFinder = find.text(
          'Existing pages with matching IDs will be replaced permanently.',
        );
        final warningText = tester.widget<Text>(warningFinder);
        expect(warningText.style?.color, light.textPrimary);
        final warningIcon = tester.widget<Icon>(
          find.descendant(
            of: find.byType(RestoreConflictDialog),
            matching: find.byIcon(Icons.warning_amber_rounded),
          ),
        );
        expect(warningIcon.color, light.destructive);
        final warningBox = tester.widget<DecoratedBox>(
          find
              .ancestor(
                of: warningFinder,
                matching: find.byType(DecoratedBox),
              )
              .first,
        );
        final warningBorder =
            (warningBox.decoration as BoxDecoration).border! as Border;
        expect(warningBorder.top.color, light.destructive);
        await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'Import PDF happy path strips .pdf extension, shows PDF badge in Grid/List, and supports cancel',
      (tester) async {
        final samplePdf = await tester.runAsync(_createSampleTwoPagePdfBytes);
        PickedPdfFile? nextPick;
        await pumpLibraryApp(
          tester,
          pickPdfFile: () async => nextPick,
        );

        // Cancel returns silently without creating notebooks.
        await tester.tap(find.widgetWithText(OutlinedButton, 'Import PDF'));
        await tester.pumpAndSettle();
        expect(
          await tester.runAsync(env.repository.listNotebooks),
          isEmpty,
        );

        // Valid 2-page PDF import strips .pdf extension (case-insensitive) and shows PDF badge.
        nextPick = PickedPdfFile(
          fileName: '/tmp/Thermodynamics Lecture.PDF',
          bytes: samplePdf!,
        );
        await tester.tap(find.widgetWithText(OutlinedButton, 'Import PDF'));
        await _pumpUntil(
          tester,
          () => find.text('Thermodynamics Lecture').evaluate().isNotEmpty,
        );
        await tester.pumpAndSettle();

        expect(find.text('Thermodynamics Lecture'), findsOneWidget);
        expect(find.text('PDF'), findsOneWidget);
        expect(
          find.text('Imported "Thermodynamics Lecture" (2 pages).'),
          findsOneWidget,
        );

        // Toggle to List View -> PDF badge remains visible.
        await tester.tap(find.byTooltip('Switch to List View'));
        await tester.pumpAndSettle();
        expect(find.text('Thermodynamics Lecture'), findsOneWidget);
        expect(find.text('PDF'), findsOneWidget);

        final notebooks = await tester.runAsync(env.repository.listNotebooks);
        expect(notebooks, hasLength(1));
        expect(notebooks!.single.hasPdfPages, isTrue);
        expect(notebooks.single.pageCount, 2);
      },
    );

    testWidgets(
      'Import PDF politely rejects password-protected and corrupt PDFs without creating notebooks',
      (tester) async {
        final container = await pumpLibraryApp(
          tester,
          pdfService: _ThrowingPdfService(
            const PasswordProtectedPdfException('encrypted'),
          ),
          pickPdfFile: () async => PickedPdfFile(
            fileName: 'secret.pdf',
            bytes: Uint8List.fromList(const <int>[0x25, 0x50, 0x44, 0x46]),
          ),
        );
        expect(container, isNotNull);

        await tester.tap(find.widgetWithText(OutlinedButton, 'Import PDF'));
        await _pumpUntil(
          tester,
          () => find
              .text(
                'Password-protected PDFs are not supported yet. Please unlock the PDF first.',
              )
              .evaluate()
              .isNotEmpty,
        );
        expect(await tester.runAsync(env.repository.listNotebooks), isEmpty);

        // Corrupt PDF rejection via real PDFium backend.
        await pumpLibraryApp(
          tester,
          pickPdfFile: () async => PickedPdfFile(
            fileName: 'broken.pdf',
            bytes: Uint8List.fromList(const <int>[1, 2, 3, 4]),
          ),
        );
        await tester.tap(find.widgetWithText(OutlinedButton, 'Import PDF'));
        await _pumpUntil(
          tester,
          () => find.textContaining('Could not import PDF').evaluate().isNotEmpty,
        );
        expect(await tester.runAsync(env.repository.listNotebooks), isEmpty);
      },
    );

    testWidgets(
      'end-to-end Import PDF -> draw -> insert Ruled note -> Export PDF from Editor & Library (Light & Dark)',
      (tester) async {
        final samplePdf = (await tester.runAsync(_createSampleTwoPagePdfBytes))!;
        final savedFiles = <({String name, Uint8List bytes})>[];

        final container = await pumpLibraryApp(
          tester,
          pickPdfFile: () async => PickedPdfFile(
            fileName: 'Mixed Deck.pdf',
            bytes: samplePdf,
          ),
          savePdfFile: ({
            required String suggestedFileName,
            required Uint8List bytes,
          }) async {
            savedFiles.add((name: suggestedFileName, bytes: bytes));
            return '/tmp/$suggestedFileName';
          },
        );

        // Import 2-page PDF via real PDFium.
        await tester.tap(find.widgetWithText(OutlinedButton, 'Import PDF'));
        await _pumpUntil(
          tester,
          () => find.text('Mixed Deck').evaluate().isNotEmpty,
        );
        await tester.pumpAndSettle();

        // Open EditorScreen.
        await tester.tap(find.text('Mixed Deck'));
        await _pumpUntil(
          tester,
          () => find.byType(EditorScreen).evaluate().isNotEmpty,
        );
        await tester.pumpAndSettle();

        // Draw one stylus stroke on PDF page 1.
        final editorController =
            container.read(editorControllerProvider.notifier);
        final firstPageId =
            container.read(editorControllerProvider).pages.first.pageId;
        editorController.beginPointerStroke(
          pageId: firstPageId,
          pagePointPt: const Offset(40, 40),
          kind: PointerDeviceKind.stylus,
          pressure: 0.6,
          pressureMin: 0.0,
          pressureMax: 1.0,
          tilt: 0.0,
          orientation: 0.0,
          timestampMs: 1,
        );
        editorController.updatePointerStroke(
          pagePointPt: const Offset(140, 120),
          kind: PointerDeviceKind.stylus,
          pressure: 0.7,
          pressureMin: 0.0,
          pressureMax: 1.0,
          tilt: 0.0,
          orientation: 0.0,
          timestampMs: 16,
        );
        editorController.endPointerStroke();
        await tester.pump();

        // Insert a Ruled note page between PDF page 1 and PDF page 2.
        await tester.tap(find.byTooltip('Page Overview'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Insert After (Page 1)'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Ruled'));
        await _pumpUntil(
          tester,
          () => container.read(editorControllerProvider).pages.length == 3,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Close Page Overview'));
        await tester.pumpAndSettle();

        // Verify >=44x44 touch target and zero emojis in EditorScreen (Light mode).
        final exportMenuFinder = find.byTooltip('Export & Backup');
        expect(exportMenuFinder, findsOneWidget);
        final exportMenuSize = tester.getSize(exportMenuFinder);
        expect(exportMenuSize.width, greaterThanOrEqualTo(44.0));
        expect(exportMenuSize.height, greaterThanOrEqualTo(44.0));
        for (final textWidget in tester.widgetList<Text>(find.byType(Text))) {
          final value =
              textWidget.data ?? textWidget.textSpan?.toPlainText() ?? '';
          expect(_emojiPattern.hasMatch(value), isFalse, reason: value);
        }

        // Export flattened PDF from EditorTopNavBar menu.
        await tester.tap(exportMenuFinder);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Export Flattened PDF (.pdf)'));
        await _pumpUntil(tester, () => savedFiles.length == 1);
        await tester.pumpAndSettle();

        expect(savedFiles.first.name, 'Mixed_Deck.pdf');
        expect(savedFiles.first.bytes.take(5).toList(), <int>[
          0x25, 0x50, 0x44, 0x46, 0x2D, // %PDF-
        ]);

        // Verify exported PDF has 3 pages via real PDFium.
        final pdfService = PdfrxDocumentService();
        final exportedHandle1 = await tester.runAsync(
          () => pdfService.openBytes(
            savedFiles.first.bytes,
            sourceName: 'editor-export.pdf',
          ),
        );
        expect(exportedHandle1!.pageCount, 3);
        await tester.runAsync(exportedHandle1.dispose);

        // Return to Library, switch to Dark mode, check zero emojis & >=44x44 targets, and export via overflow menu.
        await tester.tap(find.byTooltip('Back to Library'));
        await _pumpUntil(
          tester,
          () => find.byType(EditorScreen).evaluate().isEmpty,
        );
        await tester.pumpAndSettle();

        container
            .read(appThemeModeProvider.notifier)
            .setThemeMode(ThemeMode.dark);
        await tester.pumpAndSettle();
        for (final textWidget in tester.widgetList<Text>(find.byType(Text))) {
          final value =
              textWidget.data ?? textWidget.textSpan?.toPlainText() ?? '';
          expect(_emojiPattern.hasMatch(value), isFalse, reason: value);
        }

        final overflowFinder = find.byTooltip('Notebook actions: Mixed Deck');
        expect(overflowFinder, findsOneWidget);
        final overflowSize = tester.getSize(overflowFinder);
        expect(overflowSize.width, greaterThanOrEqualTo(44.0));
        expect(overflowSize.height, greaterThanOrEqualTo(44.0));

        await tester.tap(overflowFinder);
        await tester.pumpAndSettle();
        expect(find.text('Export PDF'), findsOneWidget);
        expect(find.text('Export .noteeiei.zip'), findsOneWidget);
        await tester.tap(find.text('Export PDF'));
        await _pumpUntil(tester, () => savedFiles.length == 2);
        await tester.pumpAndSettle();

        expect(savedFiles[1].name, 'Mixed_Deck.pdf');
        expect(savedFiles[1].bytes.take(5).toList(), <int>[
          0x25, 0x50, 0x44, 0x46, 0x2D, // %PDF-
        ]);
        final exportedHandle2 = await tester.runAsync(
          () => pdfService.openBytes(
            savedFiles[1].bytes,
            sourceName: 'library-export.pdf',
          ),
        );
        expect(exportedHandle2!.pageCount, 3);
        await tester.runAsync(exportedHandle2.dispose);
        expect(tester.takeException(), isNull);
      },
    );
  });
}

class _ThrowingPdfService implements PdfDocumentService {
  const _ThrowingPdfService(this.error);

  final Object error;

  @override
  Future<PdfDocumentHandle> openBytes(
    Uint8List bytes, {
    required String sourceName,
  }) async {
    throw error;
  }

  @override
  Future<PdfDocumentHandle> openFile(File file) async {
    throw error;
  }
}

class _GatedLibraryRepository extends LibraryRepository {
  _GatedLibraryRepository({
    required super.db,
    required super.pageStore,
    required super.assetStore,
    required this.onListNotebooks,
  });

  final Future<void> Function(String? aliasKey) onListNotebooks;
  final Map<String, String> _aliases = <String, String>{};

  void aliasFolderId(String id, String alias) {
    _aliases[id] = alias;
  }

  @override
  Future<List<NotebookSummary>> listNotebooks({String? folderId}) async {
    await onListNotebooks(folderId == null ? null : _aliases[folderId]);
    return super.listNotebooks(folderId: folderId);
  }
}

class _FlakySaveRepository extends LibraryRepository {
  _FlakySaveRepository({
    required super.db,
    required super.pageStore,
    required super.assetStore,
    this.onBeforeSave,
  });

  final Future<void> Function()? onBeforeSave;
  bool failSave = false;

  @override
  Future<void> savePageContent(
    String notebookId,
    String pageId,
    PageContent content,
  ) async {
    if (onBeforeSave != null) {
      await onBeforeSave!();
    }
    if (failSave) {
      throw const FileSystemException('Simulated disk full error');
    }
    return super.savePageContent(notebookId, pageId, content);
  }
}
