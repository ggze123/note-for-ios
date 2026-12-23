import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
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
import 'package:noteeiei/features/editor/presentation/editor_screen.dart';
import 'package:noteeiei/features/editor/state/editor_controller.dart';
import 'package:noteeiei/features/library/data/library_repository.dart';
import 'package:noteeiei/features/library/presentation/library_screen.dart';
import 'package:noteeiei/features/library/presentation/library_sidebar.dart';
import 'package:noteeiei/features/library/presentation/notebook_dialogs.dart';
import 'package:noteeiei/main.dart';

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

  List<Override> overrides() => <Override>[
        appDocumentsDirectoryProvider.overrideWith((ref) async => tempDir),
        appDatabaseProvider.overrideWith((ref) async => db),
        pageContentStoreProvider.overrideWith((ref) async => pageStore),
        assetStoreProvider.overrideWith((ref) async => assetStore),
        libraryRepositoryProvider.overrideWith((ref) async => repository),
        backupArchiveServiceProvider.overrideWith((ref) async => backupService),
      ];

  Future<void> dispose() async {
    await db.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  }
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
      bool useRootApp = false,
    }) async {
      await _setViewport(tester, viewport);
      final container = ProviderContainer(overrides: env.overrides());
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

        // Import PDF shows Milestone 3 notice.
        await tester.tap(find.widgetWithText(OutlinedButton, 'Import PDF'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Milestone 3'), findsOneWidget);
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
  });
}
