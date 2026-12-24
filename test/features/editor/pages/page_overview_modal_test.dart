import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noteeiei/core/geometry/page_coordinate_transform.dart';
import 'package:noteeiei/core/models/page_elements.dart';
import 'package:noteeiei/core/theme/app_theme.dart';
import 'package:noteeiei/features/editor/pages/page_overview_modal.dart';
import 'package:noteeiei/features/editor/presentation/editor_screen.dart';
import 'package:noteeiei/features/editor/state/editor_controller.dart';

EditorPageState _makePage(
  String id, {
  PaperTemplate template = PaperTemplate.ruled,
  PageSizePt sizePt = PageSizePt.a4Portrait,
  List<Stroke> strokes = const <Stroke>[],
}) {
  return EditorPageState(
    pageId: id,
    sizePt: sizePt,
    template: template,
    content: PageContent(strokes: strokes),
    contentRevision: 0,
  );
}

bool _containsEmoji(String text) {
  final emojiPattern = RegExp(
    r'[\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}]',
    unicode: true,
  );
  return emojiPattern.hasMatch(text);
}

Future<void> _pumpModal(
  WidgetTester tester, {
  required Size viewportSize,
  required List<EditorPageState> pages,
  int currentPageIndex = 0,
  ValueChanged<int>? onSelectPage,
  Future<void> Function(int afterIndex, PaperTemplate template)? onInsertAfter,
  Future<void> Function(String pageId)? onDuplicate,
  Future<void> Function(String pageId)? onDelete,
  Future<void> Function(List<String> orderedPageIds)? onReorder,
  ThemeData? theme,
  bool disableAnimations = false,
}) async {
  tester.view.physicalSize = viewportSize;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    MaterialApp(
      theme: theme ?? AppTheme.light(),
      home: MediaQuery(
        data: MediaQueryData(
          size: viewportSize,
          disableAnimations: disableAnimations,
        ),
        child: Scaffold(
          body: PageOverviewModal(
            pages: pages,
            currentPageIndex: currentPageIndex,
            onSelectPage: onSelectPage ?? (_) {},
            onInsertAfter: onInsertAfter ?? (_, _) async {},
            onDuplicate: onDuplicate ?? (_) async {},
            onDelete: onDelete ?? (_) async {},
            onReorder: onReorder ?? (_) async {},
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _iconButtonByTooltip(String tooltip) {
  return find.ancestor(
    of: find.byTooltip(tooltip),
    matching: find.byType(IconButton),
  );
}

void main() {
  final p1 = _makePage('p1', template: PaperTemplate.ruled);
  final p2 = _makePage(
    'p2',
    template: PaperTemplate.grid,
    sizePt: PageSizePt.a4Landscape,
  );
  final p3 = _makePage('p3', template: PaperTemplate.dotted);

  group('PageOverviewModal widget tests', () {
    for (final size in const <Size>[Size(1024, 768), Size(500, 800)]) {
      testWidgets(
        'renders thumbnails, page badges, >=44x44 controls, zero emojis, and no overflow at $size',
        (tester) async {
          await _pumpModal(
            tester,
            viewportSize: size,
            pages: <EditorPageState>[p1, p2, p3],
            currentPageIndex: 1,
          );

          expect(tester.takeException(), isNull, reason: 'Overflow at $size');
          expect(find.text('Page Overview'), findsOneWidget);
          expect(find.text('1'), findsOneWidget);
          expect(find.text('2'), findsOneWidget);
          expect(find.text('3'), findsOneWidget);

          // Ensure zero emoji characters appear in visible Text widgets.
          for (final textWidget in tester.widgetList<Text>(find.byType(Text))) {
            final value = textWidget.data ?? '';
            expect(
              _containsEmoji(value),
              isFalse,
              reason: 'Unexpected emoji in "$value"',
            );
          }

          // Active page thumbnail highlights with NoteEieiColors.primary border.
          final activeThumb = find.byKey(const ValueKey<String>('page_thumb_p2'));
          final activeBox = tester.widget<Container>(activeThumb);
          final activeBorder =
              (activeBox.decoration! as BoxDecoration).border! as Border;
          expect(activeBorder.top.color, NoteEieiColors.light.primary);

          final inactiveThumb =
              find.byKey(const ValueKey<String>('page_thumb_p1'));
          final inactiveBox = tester.widget<Container>(inactiveThumb);
          final inactiveBorder =
              (inactiveBox.decoration! as BoxDecoration).border! as Border;
          expect(inactiveBorder.top.color, NoteEieiColors.light.border);

          // Scroll through grid if needed on narrow screens and check visible controls >= 44x44.
          for (var pageNum = 1; pageNum <= 3; pageNum++) {
            for (final action in <String>[
              'Move Earlier (Page $pageNum)',
              'Move Later (Page $pageNum)',
              'Insert After (Page $pageNum)',
              'Duplicate (Page $pageNum)',
              'Delete (Page $pageNum)',
            ]) {
              final finder = find.byTooltip(action);
              await tester.ensureVisible(finder);
              await tester.pumpAndSettle();
              final controlSize = tester.getSize(finder);
              expect(
                controlSize.width,
                greaterThanOrEqualTo(44.0),
                reason: '$action width ${controlSize.width} < 44 at $size',
              );
              expect(
                controlSize.height,
                greaterThanOrEqualTo(44.0),
                reason: '$action height ${controlSize.height} < 44 at $size',
              );
            }
          }

          final closeFinder = find.byTooltip('Close Page Overview');
          expect(closeFinder, findsOneWidget);
          expect(tester.getSize(closeFinder).width, greaterThanOrEqualTo(44.0));
          expect(tester.getSize(closeFinder).height, greaterThanOrEqualTo(44.0));
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets(
      'single-page notebook disables Delete and both Move buttons with disabled semantics',
      (tester) async {
        var deleteCalled = false;
        await _pumpModal(
          tester,
          viewportSize: const Size(1024, 768),
          pages: <EditorPageState>[p1],
          onDelete: (_) async => deleteCalled = true,
        );

        for (final tooltip in const <String>[
          'Delete (Page 1)',
          'Move Earlier (Page 1)',
          'Move Later (Page 1)',
        ]) {
          final finder = find.byTooltip(tooltip);
          expect(finder, findsOneWidget);
          expect(
            tester.widget<IconButton>(_iconButtonByTooltip(tooltip)).onPressed,
            isNull,
            reason: '$tooltip must be disabled on 1-page notebook',
          );
          final semantics = tester.getSemantics(finder);
          expect(
            semantics.getSemanticsData().flagsCollection.isEnabled,
            Tristate.isFalse,
            reason: '$tooltip semantics must report disabled',
          );
        }

        await tester.tap(find.byTooltip('Delete (Page 1)'), warnIfMissed: false);
        await tester.pumpAndSettle();
        expect(deleteCalled, isFalse);
        expect(find.byType(AlertDialog), findsNothing);
      },
    );

    testWidgets(
      'Insert After opens light-tone template picker and passes chosen template',
      (tester) async {
        (int, PaperTemplate)? inserted;
        await _pumpModal(
          tester,
          viewportSize: const Size(1024, 768),
          pages: <EditorPageState>[p1, p2],
          onInsertAfter: (afterIndex, template) async {
            inserted = (afterIndex, template);
          },
        );

        await tester.tap(find.byTooltip('Insert After (Page 1)'));
        await tester.pumpAndSettle();

        for (final label in const <String>['Blank', 'Ruled', 'Grid', 'Dotted']) {
          final option = find.text(label);
          expect(option, findsOneWidget);
          final tileFinder = find.ancestor(
            of: option,
            matching: find.byType(InkWell),
          );
          expect(
            tester.getSize(tileFinder.first).height,
            greaterThanOrEqualTo(44.0),
          );
        }

        await tester.tap(find.text('Grid'));
        await tester.pumpAndSettle();

        expect(inserted, (0, PaperTemplate.grid));
      },
    );

    testWidgets('Duplicate calls onDuplicate with target pageId', (
      tester,
    ) async {
      String? duplicatedId;
      await _pumpModal(
        tester,
        viewportSize: const Size(1024, 768),
        pages: <EditorPageState>[p1, p2],
        onDuplicate: (pageId) async => duplicatedId = pageId,
      );

      await tester.tap(find.byTooltip('Duplicate (Page 1)'));
      await tester.pumpAndSettle();

      expect(duplicatedId, 'p1');
    });

    testWidgets(
      'Move Earlier and Move Later enforce bounds and pass swapped page ID order',
      (tester) async {
        final reorders = <List<String>>[];
        await _pumpModal(
          tester,
          viewportSize: const Size(1024, 768),
          pages: <EditorPageState>[p1, p2, p3],
          onReorder: (order) async => reorders.add(order),
        );

        expect(
          tester
              .widget<IconButton>(_iconButtonByTooltip('Move Earlier (Page 1)'))
              .onPressed,
          isNull,
        );
        expect(
          tester
              .widget<IconButton>(_iconButtonByTooltip('Move Later (Page 3)'))
              .onPressed,
          isNull,
        );

        await tester.tap(find.byTooltip('Move Later (Page 1)'));
        await tester.pumpAndSettle();
        expect(reorders.last, equals(<String>['p2', 'p1', 'p3']));

        await tester.tap(find.byTooltip('Move Earlier (Page 3)'));
        await tester.pumpAndSettle();
        expect(reorders.last, equals(<String>['p1', 'p3', 'p2']));
      },
    );

    testWidgets(
      'Delete on multi-page notebook requires confirmation and respects Cancel',
      (tester) async {
        final deletedIds = <String>[];
        await _pumpModal(
          tester,
          viewportSize: const Size(1024, 768),
          pages: <EditorPageState>[p1, p2],
          onDelete: (pageId) async => deletedIds.add(pageId),
        );

        // First open and cancel.
        await tester.tap(find.byTooltip('Delete (Page 1)'));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);

        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(deletedIds, isEmpty);

        // Open again and confirm with destructive button.
        await tester.tap(find.byTooltip('Delete (Page 1)'));
        await tester.pumpAndSettle();
        final confirmButton = find.widgetWithText(FilledButton, 'Delete');
        expect(confirmButton, findsOneWidget);
        expect(
          tester
              .widget<FilledButton>(confirmButton)
              .style
              ?.backgroundColor
              ?.resolve(const <WidgetState>{}),
          NoteEieiColors.light.destructive,
        );

        await tester.tap(confirmButton);
        await tester.pumpAndSettle();
        expect(deletedIds, equals(<String>['p1']));
      },
    );

    testWidgets('tapping a thumbnail invokes onSelectPage with its index', (
      tester,
    ) async {
      int? selected;
      await _pumpModal(
        tester,
        viewportSize: const Size(1024, 768),
        pages: <EditorPageState>[p1, p2, p3],
        onSelectPage: (index) => selected = index,
      );

      await tester.tap(find.byKey(const ValueKey<String>('page_thumb_p3')));
      await tester.pumpAndSettle();

      expect(selected, 2);
    });

    testWidgets('long-press dragging page 1 onto page 3 calls onReorder', (
      tester,
    ) async {
      List<String>? reordered;
      await _pumpModal(
        tester,
        viewportSize: const Size(1024, 768),
        pages: <EditorPageState>[p1, p2, p3],
        onReorder: (order) async => reordered = order,
      );

      final start = tester.getCenter(
        find.byKey(const ValueKey<String>('page_thumb_p1')),
      );
      final target = tester.getCenter(
        find.byKey(const ValueKey<String>('page_thumb_p3')),
      );
      final gesture = await tester.startGesture(start);
      await tester.pump(const Duration(milliseconds: 600));
      await gesture.moveTo(target);
      await tester.pump(const Duration(milliseconds: 100));
      await gesture.up();
      await tester.pumpAndSettle();

      expect(reordered, equals(<String>['p2', 'p3', 'p1']));
    });

    testWidgets(
      'surfaces throwing mutation callback via dismissible inline error banner and clears on next success',
      (tester) async {
        var failDelete = true;
        await _pumpModal(
          tester,
          viewportSize: const Size(1024, 768),
          pages: <EditorPageState>[p1, p2],
          onDelete: (_) async {
            if (failDelete) throw StateError('disk error');
          },
        );

        await tester.tap(find.byTooltip('Delete (Page 1)'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byType(SnackBar), findsNothing);
        final bannerFinder = find.byKey(
          const ValueKey<String>('page_overview_error_banner'),
        );
        expect(
          find.descendant(
            of: find.byType(PageOverviewModal),
            matching: bannerFinder,
          ),
          findsOneWidget,
        );
        expect(
          tester.widget<Container>(bannerFinder).color,
          NoteEieiColors.light.destructive,
        );
        expect(find.textContaining('Could not delete page'), findsOneWidget);

        final dismissFinder = find.byTooltip('Dismiss error');
        expect(dismissFinder, findsOneWidget);
        expect(tester.getSize(dismissFinder).width, greaterThanOrEqualTo(44.0));
        expect(
          tester.getSize(dismissFinder).height,
          greaterThanOrEqualTo(44.0),
        );

        await tester.tap(dismissFinder);
        await tester.pumpAndSettle();
        expect(bannerFinder, findsNothing);

        // Trigger again, then succeed on a subsequent mutation -> auto-clears.
        await tester.tap(find.byTooltip('Delete (Page 1)'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
        await tester.pumpAndSettle();
        expect(bannerFinder, findsOneWidget);

        failDelete = false;
        await tester.tap(find.byTooltip('Duplicate (Page 1)'));
        await tester.pumpAndSettle();
        expect(bannerFinder, findsNothing);
      },
    );

    testWidgets(
      'PageOverviewModal.show surfaces error banner unobstructed inside dialog and falls back to SnackBar if popped mid-flight',
      (tester) async {
        tester.view.physicalSize = const Size(1024, 768);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final failingController = _FailingDeleteEditorController();
        final container = ProviderContainer(
          overrides: [
            editorControllerProvider.overrideWith(() => failingController),
          ],
        );
        addTearDown(container.dispose);
        container.read(editorControllerProvider.notifier).addBlankPage();

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: AppTheme.light(),
              home: Scaffold(
                body: Builder(
                  builder: (context) => Center(
                    child: TextButton(
                      onPressed: () => PageOverviewModal.show(context),
                      child: const Text('Open Overview'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open Overview'));
        await tester.pumpAndSettle();

        // Failing delete while modal stays open -> inline banner inside dialog, no SnackBar.
        await tester.tap(find.byTooltip('Delete (Page 1)'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byType(SnackBar), findsNothing);
        final bannerFinder = find.byKey(
          const ValueKey<String>('page_overview_error_banner'),
        );
        expect(
          find.descendant(
            of: find.byType(PageOverviewModal),
            matching: bannerFinder,
          ),
          findsOneWidget,
        );
        expect(
          find.text('Could not delete page. Please try again.'),
          findsOneWidget,
        );

        final dismissFinder = find.byTooltip('Dismiss error');
        expect(tester.getSize(dismissFinder).width, greaterThanOrEqualTo(44.0));
        expect(
          tester.getSize(dismissFinder).height,
          greaterThanOrEqualTo(44.0),
        );
        await tester.tap(dismissFinder);
        await tester.pumpAndSettle();
        expect(bannerFinder, findsNothing);

        // Failing delete that rejects after modal is popped -> falls back to root SnackBar.
        final pendingFailure = Completer<void>();
        failingController.pendingDelete = pendingFailure;
        await tester.tap(find.byTooltip('Delete (Page 1)'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
        await tester.pump();

        await tester.tap(find.byTooltip('Close Page Overview'));
        await tester.pumpAndSettle();
        expect(find.byType(PageOverviewModal), findsNothing);

        pendingFailure.completeError(StateError('late disk error'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
        expect(snackBar.backgroundColor, NoteEieiColors.light.destructive);
        expect(
          find.text('Could not delete page. Please try again.'),
          findsOneWidget,
        );
      },
    );
  });

  group('EditorScreen Page Overview wiring', () {
    testWidgets(
      'opens live PageOverviewModal from top nav, mutates pages, and jumps viewport to selected page',
      (tester) async {
        tester.view.physicalSize = const Size(1024, 768);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final container = ProviderContainer();
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: AppTheme.light(),
              home: const MediaQuery(
                data: MediaQueryData(
                  size: Size(1024, 768),
                  disableAnimations: true,
                ),
                child: EditorScreen(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final overviewButton = find.byTooltip('Page Overview');
        expect(overviewButton, findsOneWidget);
        expect(tester.getSize(overviewButton).width, greaterThanOrEqualTo(44.0));
        expect(tester.getSize(overviewButton).height, greaterThanOrEqualTo(44.0));

        await tester.tap(overviewButton);
        await tester.pumpAndSettle();

        expect(find.byType(PageOverviewModal), findsOneWidget);
        expect(
          tester
              .widget<IconButton>(_iconButtonByTooltip('Delete (Page 1)'))
              .onPressed,
          isNull,
        );

        // Insert a Grid page after page 1; modal updates live to 2 pages.
        await tester.tap(find.byTooltip('Insert After (Page 1)'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Grid'));
        await tester.pumpAndSettle();

        var pages = container.read(editorControllerProvider).pages;
        expect(pages, hasLength(2));
        final p1Id = pages[0].pageId;
        final p2Id = pages[1].pageId;
        expect(pages[1].template, PaperTemplate.grid);
        expect(find.text('2'), findsOneWidget);
        expect(
          tester
              .widget<IconButton>(_iconButtonByTooltip('Delete (Page 1)'))
              .onPressed,
          isNotNull,
        );

        // Duplicate page 1 -> [p1, p1Copy, p2].
        await tester.tap(find.byTooltip('Duplicate (Page 1)'));
        await tester.pumpAndSettle();
        pages = container.read(editorControllerProvider).pages;
        expect(pages, hasLength(3));
        final p1CopyId = pages[1].pageId;
        expect(pages[0].pageId, p1Id);
        expect(pages[2].pageId, p2Id);

        // Reorder page 1 later -> [p1Copy, p1, p2].
        await tester.tap(find.byTooltip('Move Later (Page 1)'));
        await tester.pumpAndSettle();
        pages = container.read(editorControllerProvider).pages;
        expect(
          pages.map((p) => p.pageId).toList(),
          equals(<String>[p1CopyId, p1Id, p2Id]),
        );

        // Delete duplicated page -> [p1, p2].
        await tester.tap(find.byTooltip('Delete (Page 1)'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
        await tester.pumpAndSettle();
        pages = container.read(editorControllerProvider).pages;
        expect(
          pages.map((p) => p.pageId).toList(),
          equals(<String>[p1Id, p2Id]),
        );

        // Tap thumbnail of page 2 to close modal and jump viewport to page 2.
        await tester.tap(
          find.byKey(ValueKey<String>('page_thumb_${pages[1].pageId}')),
        );
        await tester.pumpAndSettle();

        expect(find.byType(PageOverviewModal), findsNothing);
        expect(find.text('2 / 2'), findsOneWidget);
      },
    );
  });
}

class _FailingDeleteEditorController extends EditorController {
  Completer<void>? pendingDelete;

  @override
  Future<void> deletePage(String pageId) async {
    final pending = pendingDelete;
    if (pending != null) {
      pendingDelete = null;
      return pending.future;
    }
    throw StateError('disk error');
  }
}
