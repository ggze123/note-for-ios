import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noteeiei/core/geometry/page_coordinate_transform.dart';
import 'package:noteeiei/core/models/page_elements.dart';
import 'package:noteeiei/core/storage/app_database.dart';
import 'package:noteeiei/core/storage/asset_store.dart';
import 'package:noteeiei/core/storage/page_content_store.dart';
import 'package:noteeiei/core/theme/app_theme.dart';
import 'package:noteeiei/features/editor/presentation/editor_screen.dart';
import 'package:noteeiei/features/editor/presentation/editor_toolbar.dart';
import 'package:noteeiei/features/editor/state/auto_save_coordinator.dart';
import 'package:noteeiei/features/editor/state/editor_controller.dart';
import 'package:noteeiei/features/library/data/library_repository.dart';
import 'package:noteeiei/features/library/models/library_models.dart';

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  int maxAttempts = 100,
}) async {
  for (var i = 0; i < maxAttempts; i++) {
    if (condition()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  expect(condition(), isTrue, reason: 'Timed out waiting for async condition.');
}

void _commitTestStroke(
  EditorController controller, {
  required String pageId,
  Offset start = const Offset(80, 120),
  Offset end = const Offset(200, 120),
  int startTimestampMs = 0,
}) {
  controller.beginPointerStroke(
    pageId: pageId,
    pagePointPt: start,
    kind: PointerDeviceKind.stylus,
    pressure: 0.6,
    pressureMin: 0.0,
    pressureMax: 1.0,
    tilt: 0.0,
    orientation: 0.0,
    timestampMs: startTimestampMs,
  );
  controller.updatePointerStroke(
    pagePointPt: end,
    kind: PointerDeviceKind.stylus,
    pressure: 0.7,
    pressureMin: 0.0,
    pressureMax: 1.0,
    tilt: 0.0,
    orientation: 0.0,
    timestampMs: startTimestampMs + 16,
  );
  controller.endPointerStroke();
}

class _TestEnv {
  _TestEnv({
    required this.tempDir,
    required this.db,
    required this.pageStore,
    required this.assetStore,
    required this.repository,
  });

  final Directory tempDir;
  final AppDatabase db;
  final PageContentStore pageStore;
  final AssetStore assetStore;
  final LibraryRepository repository;
  final List<AutoSaveCoordinator> _coordinators = <AutoSaveCoordinator>[];

  static Future<_TestEnv> create() async {
    final tempDir = await Directory.systemTemp.createTemp('noteeiei_task6_');
    final db = AppDatabase.inMemory();
    final pageStore = PageContentStore(tempDir);
    final assetStore = AssetStore(tempDir);
    final repository = LibraryRepository(
      db: db,
      pageStore: pageStore,
      assetStore: assetStore,
    );
    return _TestEnv(
      tempDir: tempDir,
      db: db,
      pageStore: pageStore,
      assetStore: assetStore,
      repository: repository,
    );
  }

  AutoSaveCoordinator createAutoSave({
    Duration debounceDuration = const Duration(milliseconds: 500),
    Future<void> Function(String notebookId, String pageId, PageContent content)?
        onSaveOverride,
    void Function(Object error, StackTrace stackTrace)? onError,
  }) {
    final coordinator = AutoSaveCoordinator(
      debounceDuration: debounceDuration,
      onSave: onSaveOverride ?? repository.savePageContent,
      onError: onError,
    );
    _coordinators.add(coordinator);
    return coordinator;
  }

  Future<NotebookDocument> createNotebook({
    String title = 'Physics Notes',
    PaperTemplate template = PaperTemplate.ruled,
  }) async {
    final summary = await repository.createNotebook(
      title: title,
      coverStyle: 'sage',
      defaultTemplate: template,
      defaultPageSize: PageSizePt.a4Portrait,
    );
    return repository.loadNotebookDocument(summary.id);
  }

  Future<void> dispose() async {
    for (final coordinator in _coordinators) {
      coordinator.dispose();
    }
    await db.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  }
}

void main() {
  group('EditorController persistence integration', () {
    late _TestEnv env;

    setUp(() async {
      env = await _TestEnv.create();
    });

    tearDown(() async {
      await env.dispose();
    });

    test('default in-memory state exposes backward-compatible persistence defaults',
        () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final state = container.read(editorControllerProvider);
      final controller = container.read(editorControllerProvider.notifier);

      expect(state.notebookId, isNull);
      expect(state.notebookTitle, 'NoteEiei');
      expect(state.hasPdfPages, isFalse);
      expect(state.isSaving, isFalse);
      expect(state.lastSaveError, isNull);
      expect(controller.isNotebookPersisted, isFalse);
    });

    test(
      'coalesces rapid strokes within 500 ms debounce and restores identically after reload',
      () async {
        final doc = await env.createNotebook(title: 'Calculus');
        final pageId = doc.pages.first.pageId;
        var saveCount = 0;

        final autoSave = env.createAutoSave(
          debounceDuration: const Duration(milliseconds: 500),
          onSaveOverride: (notebookId, pId, content) async {
            saveCount++;
            await env.repository.savePageContent(notebookId, pId, content);
          },
        );

        final container = ProviderContainer();
        addTearDown(container.dispose);
        final controller = container.read(editorControllerProvider.notifier);
        controller.loadNotebook(
          doc,
          autoSave: autoSave,
          repository: env.repository,
        );

        expect(controller.isNotebookPersisted, isTrue);
        expect(container.read(editorControllerProvider).notebookId, doc.notebook.id);
        expect(container.read(editorControllerProvider).notebookTitle, 'Calculus');

        _commitTestStroke(
          controller,
          pageId: pageId,
          start: const Offset(40, 60),
          end: const Offset(140, 60),
          startTimestampMs: 0,
        );
        await Future<void>.delayed(const Duration(milliseconds: 120));
        _commitTestStroke(
          controller,
          pageId: pageId,
          start: const Offset(40, 100),
          end: const Offset(180, 100),
          startTimestampMs: 120,
        );

        // Still inside debounce window: nothing flushed yet.
        expect(saveCount, 0);
        final beforeDebounce =
            await env.pageStore.readPageContent(doc.notebook.id, pageId);
        expect(beforeDebounce.strokes, isEmpty);

        final expectedStrokes =
            container.read(editorControllerProvider).pages.first.content.strokes;
        expect(expectedStrokes, hasLength(2));

        // Wait past the 500 ms debounce window.
        await Future<void>.delayed(const Duration(milliseconds: 700));
        expect(saveCount, 1);

        // Reopen into a fresh ProviderContainer.
        final reloadedDoc =
            await env.repository.loadNotebookDocument(doc.notebook.id);
        final freshContainer = ProviderContainer();
        addTearDown(freshContainer.dispose);
        final freshAutoSave = env.createAutoSave();
        freshContainer.read(editorControllerProvider.notifier).loadNotebook(
              reloadedDoc,
              autoSave: freshAutoSave,
              repository: env.repository,
            );

        final restoredStrokes = freshContainer
            .read(editorControllerProvider)
            .pages
            .first
            .content
            .strokes;
        expect(restoredStrokes, equals(expectedStrokes));
      },
    );

    test(
      'undo and redo mark affected page dirty and persist both states on flush',
      () async {
        final doc = await env.createNotebook();
        final pageId = doc.pages.first.pageId;
        final autoSave = env.createAutoSave(
          debounceDuration: const Duration(seconds: 10),
        );

        final container = ProviderContainer();
        addTearDown(container.dispose);
        final controller = container.read(editorControllerProvider.notifier);
        controller.loadNotebook(
          doc,
          autoSave: autoSave,
          repository: env.repository,
        );

        _commitTestStroke(controller, pageId: pageId);
        final committedStroke = container
            .read(editorControllerProvider)
            .pages
            .first
            .content
            .strokes
            .single;

        await controller.flushPendingSaves();
        expect(
          (await env.pageStore.readPageContent(doc.notebook.id, pageId)).strokes,
          equals(<Stroke>[committedStroke]),
        );

        controller.undo();
        expect(autoSave.hasPendingWrites, isTrue);
        await controller.flushPendingSaves();
        expect(
          (await env.pageStore.readPageContent(doc.notebook.id, pageId)).strokes,
          isEmpty,
        );

        controller.redo();
        expect(autoSave.hasPendingWrites, isTrue);
        await controller.flushPendingSaves();
        expect(
          (await env.pageStore.readPageContent(doc.notebook.id, pageId)).strokes,
          equals(<Stroke>[committedStroke]),
        );

        // Eraser edits also mark the page dirty.
        controller.selectTool(ToolType.eraser);
        controller.selectEraserMode(EraserMode.stroke);
        _commitTestStroke(
          controller,
          pageId: pageId,
          start: const Offset(140, 90),
          end: const Offset(140, 150),
          startTimestampMs: 100,
        );
        expect(autoSave.hasPendingWrites, isTrue);
        await controller.flushPendingSaves();
        expect(
          (await env.pageStore.readPageContent(doc.notebook.id, pageId)).strokes,
          isEmpty,
        );
      },
    );

    test(
      'insertPageAfter, duplicatePage, deletePage (with 1-page guard), and reorderPages persist DB sortOrder and survive reload',
      () async {
        final doc = await env.createNotebook();
        final p0Id = doc.pages.first.pageId;
        final autoSave = env.createAutoSave(
          debounceDuration: const Duration(seconds: 10),
        );

        final container = ProviderContainer();
        addTearDown(container.dispose);
        final controller = container.read(editorControllerProvider.notifier);
        controller.loadNotebook(
          doc,
          autoSave: autoSave,
          repository: env.repository,
        );

        // Guard: deleting the sole remaining page is a no-op.
        await controller.deletePage(p0Id);
        expect(container.read(editorControllerProvider).pages, hasLength(1));

        // Add a stroke on page 0 (unflushed) to verify duplicatePage flushes first.
        _commitTestStroke(controller, pageId: p0Id);
        final originalStroke = container
            .read(editorControllerProvider)
            .pages
            .first
            .content
            .strokes
            .single;

        // Insert a grid page after index 0.
        await controller.insertPageAfter(
          afterIndex: 0,
          template: PaperTemplate.grid,
        );
        var pages = container.read(editorControllerProvider).pages;
        expect(pages, hasLength(2));
        final p1Id = pages[1].pageId;
        expect(pages[1].template, PaperTemplate.grid);

        // Duplicate page 0 -> [p0, p0Copy, p1].
        await controller.duplicatePage(p0Id);
        pages = container.read(editorControllerProvider).pages;
        expect(pages, hasLength(3));
        final p0CopyId = pages[1].pageId;
        expect(p0CopyId, isNot(p0Id));
        expect(pages[0].pageId, p0Id);
        expect(pages[2].pageId, p1Id);
        expect(pages[1].content.strokes, equals(<Stroke>[originalStroke]));

        // Invalid reorder permutation is ignored cleanly.
        await controller.reorderPages(<String>[p0Id, p0Id, p1Id]);
        expect(
          container
              .read(editorControllerProvider)
              .pages
              .map((p) => p.pageId)
              .toList(),
          equals(<String>[p0Id, p0CopyId, p1Id]),
        );

        // Valid reorder -> [p1, p0, p0Copy].
        await controller.reorderPages(<String>[p1Id, p0Id, p0CopyId]);
        expect(
          container
              .read(editorControllerProvider)
              .pages
              .map((p) => p.pageId)
              .toList(),
          equals(<String>[p1Id, p0Id, p0CopyId]),
        );

        // Delete duplicated page -> [p1, p0].
        await controller.deletePage(p0CopyId);
        expect(
          container
              .read(editorControllerProvider)
              .pages
              .map((p) => p.pageId)
              .toList(),
          equals(<String>[p1Id, p0Id]),
        );
        expect(
          await env.pageStore.pageFile(doc.notebook.id, p0CopyId).exists(),
          isFalse,
        );

        // Reload from DB and disk and verify exact order, sortOrder 0..N-1, template, and stroke.
        final reloaded =
            await env.repository.loadNotebookDocument(doc.notebook.id);
        expect(
          reloaded.pages.map((p) => p.pageId).toList(),
          equals(<String>[p1Id, p0Id]),
        );
        expect(
          reloaded.pageMetadata.map((m) => m.sortOrder).toList(),
          equals(<int>[0, 1]),
        );
        expect(reloaded.pages[0].template, PaperTemplate.grid);
        expect(reloaded.pages[1].content.strokes, equals(<Stroke>[originalStroke]));
      },
    );

    test(
      'flushPendingSaves safely skips state updates after container disposal',
      () async {
        final doc = await env.createNotebook();
        final pageId = doc.pages.first.pageId;
        final saveGate = Completer<void>();

        final autoSave = env.createAutoSave(
          debounceDuration: const Duration(seconds: 10),
          onSaveOverride: (notebookId, pId, content) async {
            await saveGate.future;
            await env.repository.savePageContent(notebookId, pId, content);
          },
        );

        final container = ProviderContainer();
        final controller = container.read(editorControllerProvider.notifier);
        controller.loadNotebook(
          doc,
          autoSave: autoSave,
          repository: env.repository,
        );

        _commitTestStroke(controller, pageId: pageId);
        final flushFuture = controller.flushPendingSaves();

        container.dispose();
        saveGate.complete();
        await flushFuture;
      },
    );

    test(
      'failed flushPendingSaves returns false, sets/preserves lastSaveError, aborts duplicatePage, and clears error on recovery',
      () async {
        final doc = await env.createNotebook();
        final pageId = doc.pages.first.pageId;
        var shouldFail = true;

        final container = ProviderContainer();
        addTearDown(container.dispose);
        final controller = container.read(editorControllerProvider.notifier);

        // Case 1: onError does not call setSaveError -> fallback message populated.
        final autoSaveFallback = env.createAutoSave(
          debounceDuration: const Duration(seconds: 10),
          onSaveOverride: (notebookId, pId, content) async {
            if (shouldFail) {
              throw const FileSystemException('Disk full');
            }
            await env.repository.savePageContent(notebookId, pId, content);
          },
        );
        controller.loadNotebook(
          doc,
          autoSave: autoSaveFallback,
          repository: env.repository,
        );

        _commitTestStroke(controller, pageId: pageId);
        expect(await controller.flushPendingSaves(), isFalse);
        expect(
          container.read(editorControllerProvider).lastSaveError,
          'Could not save latest changes.',
        );
        expect(autoSaveFallback.hasPendingWrites, isTrue);

        // duplicatePage aborts when flush fails so stale disk state is never copied.
        await controller.duplicatePage(pageId);
        expect(container.read(editorControllerProvider).pages, hasLength(1));

        // Case 2: onError sets specific message via setSaveError -> preserved.
        final autoSaveCustomError = env.createAutoSave(
          debounceDuration: const Duration(seconds: 10),
          onSaveOverride: (notebookId, pId, content) async {
            if (shouldFail) {
              throw const FileSystemException('Permission denied');
            }
            await env.repository.savePageContent(notebookId, pId, content);
          },
          onError: (error, _) => controller.setSaveError('Save failed: $error'),
        );
        controller.loadNotebook(
          doc,
          autoSave: autoSaveCustomError,
          repository: env.repository,
        );
        _commitTestStroke(controller, pageId: pageId);
        expect(await controller.flushPendingSaves(), isFalse);
        expect(
          container.read(editorControllerProvider).lastSaveError,
          contains('Permission denied'),
        );

        // Recovery clears lastSaveError and returns true.
        shouldFail = false;
        expect(await controller.flushPendingSaves(), isTrue);
        expect(container.read(editorControllerProvider).lastSaveError, isNull);
        expect(autoSaveCustomError.hasPendingWrites, isFalse);
      },
    );

    test(
      'deletePage discards pending failed writes for deleted page so later flushes never retry it',
      () async {
        final doc = await env.createNotebook();
        final p0Id = doc.pages.first.pageId;
        final savedPageIds = <String>[];
        var failDeletedPage = true;
        late String deletedPageId;

        final autoSave = env.createAutoSave(
          debounceDuration: const Duration(seconds: 10),
          onSaveOverride: (notebookId, pId, content) async {
            savedPageIds.add(pId);
            if (failDeletedPage && pId == deletedPageId) {
              throw const FileSystemException('Transient write failure');
            }
            await env.repository.savePageContent(notebookId, pId, content);
          },
        );

        final container = ProviderContainer();
        addTearDown(container.dispose);
        final controller = container.read(editorControllerProvider.notifier);
        controller.loadNotebook(
          doc,
          autoSave: autoSave,
          repository: env.repository,
        );

        await controller.insertPageAfter(
          afterIndex: 0,
          template: PaperTemplate.blank,
        );
        deletedPageId = container.read(editorControllerProvider).pages[1].pageId;

        _commitTestStroke(controller, pageId: deletedPageId);
        expect(await controller.flushPendingSaves(), isFalse);
        expect(autoSave.hasPendingWrites, isTrue);

        savedPageIds.clear();
        failDeletedPage = false;
        await controller.deletePage(deletedPageId);
        expect(
          container.read(editorControllerProvider).pages.map((p) => p.pageId),
          equals(<String>[p0Id]),
        );
        expect(autoSave.hasPendingWrites, isFalse);

        savedPageIds.clear();
        expect(await controller.flushPendingSaves(), isTrue);
        expect(savedPageIds, isNot(contains(deletedPageId)));
        expect(container.read(editorControllerProvider).lastSaveError, isNull);
      },
    );

    test(
      'deletePage keeps pending writes when repository.deletePage throws so edits persist after recovery',
      () async {
        final doc = await env.createNotebook();
        final p0Id = doc.pages.first.pageId;
        var failWrite = true;

        final autoSave = env.createAutoSave(
          debounceDuration: const Duration(seconds: 10),
          onSaveOverride: (notebookId, pId, content) async {
            if (failWrite) {
              throw const FileSystemException('Transient write failure');
            }
            await env.repository.savePageContent(notebookId, pId, content);
          },
        );

        final container = ProviderContainer();
        addTearDown(container.dispose);
        final controller = container.read(editorControllerProvider.notifier);
        controller.loadNotebook(
          doc,
          autoSave: autoSave,
          repository: env.repository,
        );

        await controller.insertPageAfter(
          afterIndex: 0,
          template: PaperTemplate.blank,
        );
        final targetPageId =
            container.read(editorControllerProvider).pages[1].pageId;

        _commitTestStroke(controller, pageId: targetPageId);
        final expectedStrokes = container
            .read(editorControllerProvider)
            .pages[1]
            .content
            .strokes;
        expect(expectedStrokes, hasLength(1));

        expect(await controller.flushPendingSaves(), isFalse);
        expect(autoSave.hasPendingWrites, isTrue);
        expect(container.read(editorControllerProvider).lastSaveError, isNotNull);

        await env.db.customStatement('''
          CREATE TRIGGER block_page_delete
          BEFORE DELETE ON pages
          WHEN OLD.id = '$targetPageId'
          BEGIN
            SELECT RAISE(ABORT, 'delete blocked');
          END;
        ''');

        await expectLater(
          controller.deletePage(targetPageId),
          throwsA(
            predicate<Object>(
              (error) => error.toString().contains('delete blocked'),
            ),
          ),
        );

        // Page and its pending write remain intact after delete failure.
        expect(
          container.read(editorControllerProvider).pages.map((p) => p.pageId),
          equals(<String>[p0Id, targetPageId]),
        );
        expect(autoSave.hasPendingWrites, isTrue);
        expect(container.read(editorControllerProvider).lastSaveError, isNotNull);
        expect(
          (await env.pageStore.readPageContent(doc.notebook.id, targetPageId))
              .strokes,
          isEmpty,
        );

        // Once onSave recovers, flushing persists the retained edits to disk.
        failWrite = false;
        expect(await controller.flushPendingSaves(), isTrue);
        expect(autoSave.hasPendingWrites, isFalse);
        expect(container.read(editorControllerProvider).lastSaveError, isNull);
        expect(
          (await env.pageStore.readPageContent(doc.notebook.id, targetPageId))
              .strokes,
          equals(expectedStrokes),
        );
      },
    );

    test(
      'persisted structural page mutations clear undo/redo history while unpersisted notebooks keep it',
      () async {
        final doc = await env.createNotebook();
        final p0Id = doc.pages.first.pageId;
        final autoSave = env.createAutoSave(
          debounceDuration: const Duration(seconds: 10),
        );

        final container = ProviderContainer();
        addTearDown(container.dispose);
        final controller = container.read(editorControllerProvider.notifier);
        controller.loadNotebook(
          doc,
          autoSave: autoSave,
          repository: env.repository,
        );

        // insertPageAfter clears prior stroke history.
        _commitTestStroke(controller, pageId: p0Id);
        expect(container.read(editorControllerProvider).canUndo, isTrue);
        await controller.insertPageAfter(
          afterIndex: 0,
          template: PaperTemplate.grid,
        );
        expect(container.read(editorControllerProvider).canUndo, isFalse);
        expect(container.read(editorControllerProvider).canRedo, isFalse);
        final p1Id = container.read(editorControllerProvider).pages[1].pageId;

        // duplicatePage clears prior stroke history.
        _commitTestStroke(controller, pageId: p0Id, startTimestampMs: 10);
        expect(container.read(editorControllerProvider).canUndo, isTrue);
        await controller.duplicatePage(p0Id);
        expect(container.read(editorControllerProvider).canUndo, isFalse);
        expect(container.read(editorControllerProvider).canRedo, isFalse);
        final p0CopyId =
            container.read(editorControllerProvider).pages[1].pageId;

        // reorderPages clears prior stroke history.
        _commitTestStroke(controller, pageId: p0Id, startTimestampMs: 20);
        expect(container.read(editorControllerProvider).canUndo, isTrue);
        await controller.reorderPages(<String>[p1Id, p0Id, p0CopyId]);
        expect(container.read(editorControllerProvider).canUndo, isFalse);
        expect(container.read(editorControllerProvider).canRedo, isFalse);

        // deletePage clears prior stroke history.
        _commitTestStroke(controller, pageId: p0Id, startTimestampMs: 30);
        expect(container.read(editorControllerProvider).canUndo, isTrue);
        await controller.deletePage(p0CopyId);
        expect(container.read(editorControllerProvider).canUndo, isFalse);
        expect(container.read(editorControllerProvider).canRedo, isFalse);

        // Unpersisted session keeps undo/redo for structural page ops.
        final memContainer = ProviderContainer();
        addTearDown(memContainer.dispose);
        final memController =
            memContainer.read(editorControllerProvider.notifier);
        await memController.insertPageAfter(
          afterIndex: 0,
          template: PaperTemplate.blank,
        );
        expect(memContainer.read(editorControllerProvider).canUndo, isTrue);
        memController.undo();
        expect(memContainer.read(editorControllerProvider).pages, hasLength(1));
      },
    );
  });

  group('EditorScreen lifecycle & top nav integration', () {
    late _TestEnv env;

    setUp(() async {
      env = await _TestEnv.create();
    });

    tearDown(() async {
      await env.dispose();
    });

    testWidgets(
      'flushes immediately on paused and inactive lifecycle transitions',
      (tester) async {
        tester.view.physicalSize = const Size(1024, 768);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final doc = (await tester.runAsync(() => env.createNotebook()))!;
        final pageId = doc.pages.first.pageId;
        var saveCompletedCount = 0;
        final autoSave = env.createAutoSave(
          debounceDuration: const Duration(seconds: 10),
          onSaveOverride: (notebookId, pId, content) async {
            await env.repository.savePageContent(notebookId, pId, content);
            saveCompletedCount++;
          },
        );

        final container = ProviderContainer();
        addTearDown(container.dispose);
        final controller = container.read(editorControllerProvider.notifier);
        controller.loadNotebook(
          doc,
          autoSave: autoSave,
          repository: env.repository,
        );

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: AppTheme.light(),
              home: EditorScreen(notebookId: doc.notebook.id),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Start in resumed so inactive -> hidden -> paused follows Flutter's lifecycle state machine.
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pump();

        // Stroke 1 -> AppLifecycleState.inactive.
        _commitTestStroke(controller, pageId: pageId, startTimestampMs: 0);
        expect(autoSave.hasPendingWrites, isTrue);
        expect(
          (await tester.runAsync(
            () => env.pageStore.readPageContent(doc.notebook.id, pageId),
          ))!
              .strokes,
          isEmpty,
        );

        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        await _pumpUntil(tester, () => saveCompletedCount == 1);

        final afterInactive = await tester.runAsync(
          () => env.pageStore.readPageContent(doc.notebook.id, pageId),
        );
        expect(afterInactive!.strokes, hasLength(1));

        // Stroke 2 -> hidden -> AppLifecycleState.paused.
        _commitTestStroke(
          controller,
          pageId: pageId,
          start: const Offset(90, 160),
          end: const Offset(210, 160),
          startTimestampMs: 50,
        );
        expect(autoSave.hasPendingWrites, isTrue);

        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        await tester.pump();
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await _pumpUntil(tester, () => saveCompletedCount == 2);

        final afterPause = await tester.runAsync(
          () => env.pageStore.readPageContent(doc.notebook.id, pageId),
        );
        expect(afterPause!.strokes, hasLength(2));

        // Also settle any in-flight repository call before tearDown deletes tempDir.
        await tester.runAsync(() => controller.flushPendingSaves());
      },
    );

    testWidgets(
      'Back button and Export Backup button flush before invoking callbacks, and + Page persists',
      (tester) async {
        tester.view.physicalSize = const Size(1024, 768);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final doc = (await tester.runAsync(
          () => env.createNotebook(title: 'Bio Lecture'),
        ))!;
        final pageId = doc.pages.first.pageId;
        var saveCompletedCount = 0;
        int? saveCountAtBack;
        String? exportedNotebookId;
        int? saveCountAtExport;
        final backCalled = Completer<void>();
        final exportCalled = Completer<void>();

        final autoSave = env.createAutoSave(
          debounceDuration: const Duration(seconds: 10),
          onSaveOverride: (notebookId, pId, content) async {
            await env.repository.savePageContent(notebookId, pId, content);
            saveCompletedCount++;
          },
        );

        final container = ProviderContainer();
        addTearDown(container.dispose);
        final controller = container.read(editorControllerProvider.notifier);
        controller.loadNotebook(
          doc,
          autoSave: autoSave,
          repository: env.repository,
        );

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: AppTheme.light(),
              home: EditorScreen(
                notebookId: doc.notebook.id,
                onBackToLibrary: () {
                  saveCountAtBack = saveCompletedCount;
                  if (!backCalled.isCompleted) backCalled.complete();
                },
                onExportNotebook: (notebookId) async {
                  saveCountAtExport = saveCompletedCount;
                  exportedNotebookId = notebookId;
                  if (!exportCalled.isCompleted) exportCalled.complete();
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Stroke 1 -> Back button.
        _commitTestStroke(controller, pageId: pageId, startTimestampMs: 0);
        await tester.tap(find.byTooltip('Back to Library'));
        await _pumpUntil(tester, () => backCalled.isCompleted);

        expect(saveCountAtBack, 1);
        expect(
          (await tester.runAsync(
            () => env.pageStore.readPageContent(doc.notebook.id, pageId),
          ))!
              .strokes,
          hasLength(1),
        );

        // Stroke 2 -> Export Backup button.
        _commitTestStroke(
          controller,
          pageId: pageId,
          start: const Offset(100, 180),
          end: const Offset(220, 180),
          startTimestampMs: 100,
        );
        await tester.tap(find.byTooltip('Export Backup (.noteeiei.zip)'));
        await _pumpUntil(tester, () => exportCalled.isCompleted);

        expect(exportedNotebookId, doc.notebook.id);
        expect(saveCountAtExport, 2);
        expect(
          (await tester.runAsync(
            () => env.pageStore.readPageContent(doc.notebook.id, pageId),
          ))!
              .strokes,
          hasLength(2),
        );

        // + Page button persists new page row to SQLite.
        await tester.tap(find.byTooltip('Add Page'));
        await _pumpUntil(
          tester,
          () => container.read(editorControllerProvider).pages.length == 2,
        );

        final reloaded = await tester.runAsync(
          () => env.repository.loadNotebookDocument(doc.notebook.id),
        );
        expect(reloaded!.pages, hasLength(2));
        expect(find.text('1 / 2'), findsOneWidget);
      },
    );

    testWidgets(
      'failed flush blocks Back and Export callbacks and shows error SnackBar',
      (tester) async {
        tester.view.physicalSize = const Size(1024, 768);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final doc = (await tester.runAsync(
          () => env.createNotebook(title: 'Unsaved Notes'),
        ))!;
        final pageId = doc.pages.first.pageId;
        var backInvoked = false;
        var exportInvoked = false;

        final autoSave = env.createAutoSave(
          debounceDuration: const Duration(seconds: 10),
          onSaveOverride: (_, _, _) async {
            throw const FileSystemException('Disk full');
          },
        );

        final container = ProviderContainer();
        addTearDown(container.dispose);
        final controller = container.read(editorControllerProvider.notifier);
        controller.loadNotebook(
          doc,
          autoSave: autoSave,
          repository: env.repository,
        );

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: AppTheme.light(),
              home: EditorScreen(
                notebookId: doc.notebook.id,
                onBackToLibrary: () => backInvoked = true,
                onExportNotebook: (_) async => exportInvoked = true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        _commitTestStroke(controller, pageId: pageId);

        await tester.tap(find.byTooltip('Back to Library'));
        await _pumpUntil(
          tester,
          () =>
              find
                  .text('Could not save latest changes. Please try again.')
                  .evaluate()
                  .isNotEmpty,
        );
        expect(backInvoked, isFalse);

        await tester.tap(find.byTooltip('Export Backup (.noteeiei.zip)'));
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
        expect(exportInvoked, isFalse);
        expect(
          find.text('Could not save latest changes. Please try again.'),
          findsOneWidget,
        );
        expect(
          container.read(editorControllerProvider).lastSaveError,
          'Could not save latest changes.',
        );
      },
    );

    testWidgets(
      'EditorTopNavBar keeps >=44x44 targets, PDF badge, and zero overflow at 500x800 and 1024x768',
      (tester) async {
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        for (final size in const <Size>[Size(500, 800), Size(1024, 768)]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;

          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.light(),
              home: Scaffold(
                body: Align(
                  alignment: Alignment.topCenter,
                  child: EditorTopNavBar(
                    title: 'Very Long Thermodynamics Study Notebook Title',
                    stylusOnlyMode: true,
                    themeMode: ThemeMode.system,
                    focusMode: false,
                    hasPdfPages: true,
                    isSaving: true,
                    onBackToLibrary: () {},
                    onOpenPageOverview: () {},
                    onExportBackup: () {},
                    onToggleStylusOnly: () {},
                    onCycleThemeMode: () {},
                    onToggleFocusMode: () {},
                  ),
                ),
              ),
            ),
          );
          await tester.pump();

          expect(tester.takeException(), isNull, reason: 'Overflow at $size');
          expect(find.text('PDF'), findsOneWidget);

          const requiredTooltips = <String>[
            'Back to Library',
            'Page Overview',
            'Export Backup (.noteeiei.zip)',
          ];
          for (final tooltip in requiredTooltips) {
            final finder = find.byTooltip(tooltip);
            expect(finder, findsOneWidget, reason: 'Missing $tooltip at $size');
            final boxSize = tester.getSize(finder);
            expect(
              boxSize.width,
              greaterThanOrEqualTo(44.0),
              reason: '$tooltip width < 44 at $size',
            );
            expect(
              boxSize.height,
              greaterThanOrEqualTo(44.0),
              reason: '$tooltip height < 44 at $size',
            );
          }
        }
      },
    );

    testWidgets(
      '+ Page uses notebook defaultPaperTemplate and shows error SnackBar when insertPage fails',
      (tester) async {
        tester.view.physicalSize = const Size(1024, 768);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final flakyRepo = _FailingInsertPageRepository(
          db: env.db,
          pageStore: env.pageStore,
          assetStore: env.assetStore,
        );
        final doc = (await tester.runAsync(() async {
          final summary = await flakyRepo.createNotebook(
            title: 'Grid Notebook',
            coverStyle: '#0D9488',
            defaultTemplate: PaperTemplate.grid,
            defaultPageSize: PageSizePt.a4Portrait,
          );
          return flakyRepo.loadNotebookDocument(summary.id);
        }))!;
        final autoSave = env.createAutoSave(
          debounceDuration: const Duration(seconds: 10),
        );

        final container = ProviderContainer();
        addTearDown(container.dispose);
        final controller = container.read(editorControllerProvider.notifier);
        controller.loadNotebook(
          doc,
          autoSave: autoSave,
          repository: flakyRepo,
        );

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: AppTheme.light(),
              home: EditorScreen(notebookId: doc.notebook.id),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Successful + Page matches the notebook's defaultPaperTemplate (grid).
        await tester.tap(find.byTooltip('Add Page'));
        await _pumpUntil(
          tester,
          () => container.read(editorControllerProvider).pages.length == 2,
        );
        expect(
          container.read(editorControllerProvider).pages[1].template,
          PaperTemplate.grid,
        );
        final reloaded = await tester.runAsync(
          () => flakyRepo.loadNotebookDocument(doc.notebook.id),
        );
        expect(reloaded!.pages[1].template, PaperTemplate.grid);

        // Failing insertPage surfaces styled error SnackBar with no unhandled exception.
        flakyRepo.failInsertPage = true;
        await tester.tap(find.byTooltip('Add Page'));
        await _pumpUntil(
          tester,
          () => find
              .text('Could not add page. Please try again.')
              .evaluate()
              .isNotEmpty,
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(container.read(editorControllerProvider).pages, hasLength(2));
        final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
        expect(snackBar.backgroundColor, NoteEieiColors.light.destructive);
        final snackBarText = tester.widget<Text>(
          find.text('Could not add page. Please try again.'),
        );
        expect(snackBarText.style?.color, NoteEieiColors.light.onPrimary);
      },
    );
  });
}

class _FailingInsertPageRepository extends LibraryRepository {
  _FailingInsertPageRepository({
    required super.db,
    required super.pageStore,
    required super.assetStore,
  });

  bool failInsertPage = false;

  @override
  Future<EditorPageState> insertPage({
    required String notebookId,
    required int insertIndex,
    required PaperTemplate template,
    PageSizePt? sizePt,
  }) async {
    if (failInsertPage) {
      throw const FileSystemException('Simulated insertPage failure');
    }
    return super.insertPage(
      notebookId: notebookId,
      insertIndex: insertIndex,
      template: template,
      sizePt: sizePt,
    );
  }
}
