import 'dart:ui';

import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noteeiei/core/models/page_elements.dart';
import 'package:noteeiei/core/storage/storage_providers.dart';
import 'package:noteeiei/core/theme/app_theme.dart';
import 'package:noteeiei/features/editor/presentation/editor_screen.dart';
import 'package:noteeiei/features/editor/presentation/editor_toolbar.dart';
import 'package:noteeiei/features/editor/state/editor_controller.dart';

void main() {
  group('AppTheme & NoteEieiColors', () {
    test('exposes exact Warm Paper Studio and Slate Dark Studio tokens', () {
      final light = AppTheme.light().extension<NoteEieiColors>();
      final dark = AppTheme.dark().extension<NoteEieiColors>();

      expect(light, isNotNull);
      expect(dark, isNotNull);

      expect(light!.surface, const Color(0xFFFFFDF9));
      expect(light.surfaceAlt, const Color(0xFFF6F3EC));
      expect(light.desk, const Color(0xFFE6E0D3));
      expect(light.textPrimary, const Color(0xFF1C2B29));
      expect(light.textMuted, const Color(0xFF55645F));
      expect(light.border, const Color(0xFFCFC7B8));
      expect(light.primary, const Color(0xFF0D9488));
      expect(light.onPrimary, const Color(0xFFFFFFFF));
      expect(light.primarySoft, const Color(0xFFCCFBF1));
      expect(light.accent, const Color(0xFFC2410C));
      expect(light.destructive, const Color(0xFFDC2626));
      expect(light.paperBase, const Color(0xFFFFFEFA));
      expect(light.paperRuleLine, const Color(0xFFD9E1DC));
      expect(light.pillBackground, const Color(0xEDFFFDF9));

      expect(dark!.surface, const Color(0xFF141519));
      expect(dark.surfaceAlt, const Color(0xFF1E2028));
      expect(dark.desk, const Color(0xFF0B0C10));
      expect(dark.textPrimary, const Color(0xFFF1F5F9));
      expect(dark.textMuted, const Color(0xFF94A3B8));
      expect(dark.border, const Color(0xFF2E3340));
      expect(dark.primary, const Color(0xFF2DD4BF));
      expect(dark.onPrimary, const Color(0xFF0B1120));
      expect(dark.primarySoft, const Color(0x2E2DD4BF));
      expect(dark.accent, const Color(0xFFFB923C));
      expect(dark.destructive, const Color(0xFFF87171));
      expect(dark.paperBase, const Color(0xFFFFFFFF));
      expect(dark.paperRuleLine, const Color(0xFFDDE5EF));
      expect(dark.pillBackground, const Color(0xEB181A22));

      final copied = light.copyWith(primary: dark.primary);
      expect(copied.primary, dark.primary);
      expect(copied.surface, light.surface);

      final lerped = light.lerp(dark, 1.0);
      expect(lerped.desk, dark.desk);
      expect(lerped.primary, dark.primary);
    });
  });

  group('EditorController', () {
    late ProviderContainer container;
    late EditorController controller;

    setUp(() {
      container = ProviderContainer();
      controller = container.read(editorControllerProvider.notifier);
    });

    tearDown(() {
      container.dispose();
    });

    EditorSessionState readState() => container.read(editorControllerProvider);

    test('starts with 1 A4 ruled page and defaults matching brief', () {
      final state = readState();
      expect(state.pages, hasLength(1));
      expect(state.pages.first.template, PaperTemplate.ruled);
      expect(state.activeTool, ToolType.pen);
      expect(state.eraserRadiusPt, 18.0);
      expect(state.stylusOnlyMode, isTrue);
      expect(state.toolbarDock, ToolbarDock.top);
      expect(state.focusMode, isFalse);
      expect(state.themeMode, ThemeMode.system);
      expect(state.colorPresets, hasLength(3));
      expect(state.widthPresets, hasLength(3));
      expect(state.canUndo, isFalse);
      expect(state.canRedo, isFalse);
    });

    test('cancelStroke discards mid-stroke ink without polluting undo history', () {
      final pageId = readState().pages.first.pageId;

      controller.beginPointerStroke(
        pageId: pageId,
        pagePointPt: const Offset(100, 100),
        kind: PointerDeviceKind.stylus,
        pressure: 0.6,
        pressureMin: 0.0,
        pressureMax: 1.0,
        tilt: 0.1,
        orientation: 0.0,
        timestampMs: 0,
      );
      controller.updatePointerStroke(
        pagePointPt: const Offset(140, 120),
        kind: PointerDeviceKind.stylus,
        pressure: 0.8,
        pressureMin: 0.0,
        pressureMax: 1.0,
        tilt: 0.1,
        orientation: 0.0,
        timestampMs: 16,
      );

      expect(readState().activeStroke, isNotNull);
      expect(readState().activeStrokePageId, pageId);

      controller.cancelStroke();

      final state = readState();
      expect(state.activeStroke, isNull);
      expect(state.activeStrokePageId, isNull);
      expect(state.pages.first.content.strokes, isEmpty);
      expect(state.canUndo, isFalse);
      expect(state.canRedo, isFalse);
    });

    test('committing a stroke supports undo and redo', () {
      final pageId = readState().pages.first.pageId;

      controller.beginPointerStroke(
        pageId: pageId,
        pagePointPt: const Offset(80, 120),
        kind: PointerDeviceKind.stylus,
        pressure: 0.5,
        pressureMin: 0.0,
        pressureMax: 1.0,
        tilt: 0.0,
        orientation: 0.0,
        timestampMs: 0,
      );
      controller.updatePointerStroke(
        pagePointPt: const Offset(200, 120),
        kind: PointerDeviceKind.stylus,
        pressure: 0.7,
        pressureMin: 0.0,
        pressureMax: 1.0,
        tilt: 0.0,
        orientation: 0.0,
        timestampMs: 20,
      );
      controller.endPointerStroke();

      var state = readState();
      expect(state.activeStroke, isNull);
      expect(state.pages.first.content.strokes, hasLength(1));
      expect(state.canUndo, isTrue);
      expect(state.canRedo, isFalse);

      controller.undo();
      state = readState();
      expect(state.pages.first.content.strokes, isEmpty);
      expect(state.canUndo, isFalse);
      expect(state.canRedo, isTrue);

      controller.redo();
      state = readState();
      expect(state.pages.first.content.strokes, hasLength(1));
      expect(state.canUndo, isTrue);
      expect(state.canRedo, isFalse);
    });

    test('eraser removes intersected stroke and undo restores it', () {
      final pageId = readState().pages.first.pageId;

      controller.beginPointerStroke(
        pageId: pageId,
        pagePointPt: const Offset(100, 150),
        kind: PointerDeviceKind.stylus,
        pressure: 0.6,
        pressureMin: 0.0,
        pressureMax: 1.0,
        tilt: 0.0,
        orientation: 0.0,
        timestampMs: 0,
      );
      controller.updatePointerStroke(
        pagePointPt: const Offset(220, 150),
        kind: PointerDeviceKind.stylus,
        pressure: 0.6,
        pressureMin: 0.0,
        pressureMax: 1.0,
        tilt: 0.0,
        orientation: 0.0,
        timestampMs: 16,
      );
      controller.endPointerStroke();
      expect(readState().pages.first.content.strokes, hasLength(1));

      controller.selectTool(ToolType.eraser);
      controller.selectEraserMode(EraserMode.stroke);
      controller.beginPointerStroke(
        pageId: pageId,
        pagePointPt: const Offset(160, 120),
        kind: PointerDeviceKind.stylus,
        pressure: 0.5,
        pressureMin: 0.0,
        pressureMax: 1.0,
        tilt: 0.0,
        orientation: 0.0,
        timestampMs: 40,
      );
      controller.updatePointerStroke(
        pagePointPt: const Offset(160, 180),
        kind: PointerDeviceKind.stylus,
        pressure: 0.5,
        pressureMin: 0.0,
        pressureMax: 1.0,
        tilt: 0.0,
        orientation: 0.0,
        timestampMs: 56,
      );
      controller.endPointerStroke();

      expect(readState().pages.first.content.strokes, isEmpty);
      expect(readState().canUndo, isTrue);

      controller.undo();
      expect(readState().pages.first.content.strokes, hasLength(1));
    });

    test('switches color presets between pen and highlighter contexts', () {
      final penPalette = readState().colorPresets;
      controller.selectTool(ToolType.highlighter);
      final highlighterPalette = readState().colorPresets;
      expect(highlighterPalette, hasLength(3));
      expect(highlighterPalette, isNot(equals(penPalette)));

      controller.selectPenKind(PenKind.ballpoint);
      expect(readState().activeTool, ToolType.pen);
      expect(readState().activePenKind, PenKind.ballpoint);
      expect(readState().colorPresets, equals(penPalette));
    });

    test('cycles toolbar dock and theme mode', () {
      expect(readState().toolbarDock, ToolbarDock.top);
      controller.cycleToolbarDock();
      expect(readState().toolbarDock, ToolbarDock.left);
      controller.cycleToolbarDock();
      expect(readState().toolbarDock, ToolbarDock.right);
      controller.cycleToolbarDock();
      expect(readState().toolbarDock, ToolbarDock.top);

      expect(readState().themeMode, ThemeMode.system);
      controller.cycleThemeMode();
      expect(readState().themeMode, ThemeMode.light);
      controller.cycleThemeMode();
      expect(readState().themeMode, ThemeMode.dark);
      controller.cycleThemeMode();
      expect(readState().themeMode, ThemeMode.system);
    });

    test(
      'color and width changes while Eraser is active update last drawing tool only',
      () {
        final originalPenColor = readState().selectedColorArgb;
        final originalPenWidth = readState().strokeWidthPt;
        final newHighlighterColor = EditorController.defaultHighlighterColors[2];
        final newHighlighterWidth = EditorController.defaultHighlighterWidths[2];

        controller.selectTool(ToolType.highlighter);
        controller.selectTool(ToolType.eraser);
        controller.selectColor(newHighlighterColor);
        controller.selectWidth(newHighlighterWidth);

        controller.selectTool(ToolType.pen);
        expect(readState().selectedColorArgb, originalPenColor);
        expect(readState().strokeWidthPt, originalPenWidth);

        controller.selectTool(ToolType.highlighter);
        expect(readState().selectedColorArgb, newHighlighterColor);
        expect(readState().strokeWidthPt, newHighlighterWidth);
      },
    );
  });

  group('NoteEieiApp & EditorScreen widget tests', () {
    Future<void> pumpLandscape(WidgetTester tester, ProviderContainer container) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: Consumer(
            builder: (context, ref, _) {
              final themeMode = ref.watch(appThemeModeProvider);
              return MaterialApp(
                title: 'NoteEiei',
                debugShowCheckedModeBanner: false,
                theme: AppTheme.light(),
                darkTheme: AppTheme.dark(),
                themeMode: themeMode,
                home: const EditorScreen(),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets(
      'renders top nav, floating pill controls, zoom badge, and >=44x44 targets',
      (tester) async {
        final container = ProviderContainer();
        addTearDown(container.dispose);
        await pumpLandscape(tester, container);

        expect(find.text('NoteEiei'), findsOneWidget);
        expect(find.text('100%'), findsOneWidget);
        expect(find.text('1 / 1'), findsOneWidget);
        expect(find.byType(EditorTopNavBar), findsOneWidget);
        expect(find.byType(FloatingPillToolbar), findsOneWidget);

        const requiredTooltips = <String>[
          'Fountain Pen',
          'Ballpoint Pen',
          'Highlighter',
          'Eraser',
          'Undo',
          'Redo',
          'Cycle Toolbar Dock',
          'Stylus Only (palm rejection)',
          'Focus Mode',
          'Theme: System',
          'Add Page',
        ];

        for (final tooltip in requiredTooltips) {
          final finder = find.byTooltip(tooltip);
          expect(finder, findsOneWidget, reason: 'Missing control: $tooltip');
          final size = tester.getSize(finder);
          expect(
            size.width,
            greaterThanOrEqualTo(44.0),
            reason: '$tooltip width ${size.width} < 44',
          );
          expect(
            size.height,
            greaterThanOrEqualTo(44.0),
            reason: '$tooltip height ${size.height} < 44',
          );
        }
      },
    );

    testWidgets('cycles dock position top -> left -> right -> top', (tester) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await pumpLandscape(tester, container);

      expect(
        container.read(editorControllerProvider).toolbarDock,
        ToolbarDock.top,
      );
      expect(
        tester.getCenter(find.byType(FloatingPillToolbar)).dy,
        lessThan(160.0),
      );

      final dockButton = find.byTooltip('Cycle Toolbar Dock');
      await tester.tap(dockButton);
      await tester.pumpAndSettle();
      expect(
        container.read(editorControllerProvider).toolbarDock,
        ToolbarDock.left,
      );
      expect(
        tester.getCenter(find.byType(FloatingPillToolbar)).dx,
        lessThan(120.0),
      );

      await tester.tap(dockButton);
      await tester.pumpAndSettle();
      expect(
        container.read(editorControllerProvider).toolbarDock,
        ToolbarDock.right,
      );
      expect(
        tester.getCenter(find.byType(FloatingPillToolbar)).dx,
        greaterThan(900.0),
      );

      await tester.tap(dockButton);
      await tester.pumpAndSettle();
      expect(
        container.read(editorControllerProvider).toolbarDock,
        ToolbarDock.top,
      );
      expect(
        tester.getCenter(find.byType(FloatingPillToolbar)).dy,
        lessThan(160.0),
      );
    });

    testWidgets('Focus Mode hides top nav and pill and restores them on tap', (
      tester,
    ) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await pumpLandscape(tester, container);

      await tester.tap(find.byTooltip('Focus Mode'));
      await tester.pumpAndSettle();

      expect(find.byType(EditorTopNavBar), findsNothing);
      expect(find.byType(FloatingPillToolbar), findsNothing);
      expect(find.byTooltip('Exit Focus Mode'), findsOneWidget);

      await tester.tap(find.byTooltip('Exit Focus Mode'));
      await tester.pumpAndSettle();

      expect(find.byType(EditorTopNavBar), findsOneWidget);
      expect(find.byType(FloatingPillToolbar), findsOneWidget);
      expect(find.byTooltip('Exit Focus Mode'), findsNothing);
    });

    testWidgets('Add Page increments page count indicator', (tester) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await pumpLandscape(tester, container);

      expect(find.text('1 / 1'), findsOneWidget);
      await tester.tap(find.byTooltip('Add Page'));
      await tester.pumpAndSettle();

      expect(container.read(editorControllerProvider).pages, hasLength(2));
      expect(find.text('1 / 2'), findsOneWidget);
    });

    testWidgets('tapping Eraser selects it first and opens mode popover on second tap', (
      tester,
    ) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await pumpLandscape(tester, container);

      final eraserButton = find.byTooltip('Eraser');
      await tester.tap(eraserButton);
      await tester.pumpAndSettle();

      expect(
        container.read(editorControllerProvider).activeTool,
        ToolType.eraser,
      );
      expect(find.text('Stroke'), findsNothing);
      expect(find.text('Partial'), findsNothing);

      await tester.tap(eraserButton);
      await tester.pumpAndSettle();

      expect(find.text('Stroke'), findsOneWidget);
      expect(find.text('Partial'), findsOneWidget);
    });

    testWidgets('mid-stroke PointerCancelEvent discards stroke cleanly on canvas', (
      tester,
    ) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await pumpLandscape(tester, container);

      final canvasFinder = find.byType(EditorScreen);
      expect(canvasFinder, findsOneWidget);

      final gesture = await tester.createGesture(
        pointer: 7,
        kind: PointerDeviceKind.stylus,
      );
      await gesture.down(const Offset(512, 384));
      await tester.pump();
      await gesture.moveTo(const Offset(560, 420));
      await tester.pump();
      expect(container.read(editorControllerProvider).activeStroke, isNotNull);

      await gesture.cancel();
      await tester.pump();

      final state = container.read(editorControllerProvider);
      expect(state.activeStroke, isNull);
      expect(state.pages.first.content.strokes, isEmpty);
      expect(state.canUndo, isFalse);
    });

    testWidgets('Undo and Redo are disabled when stacks are empty and theme cycles', (
      tester,
    ) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await pumpLandscape(tester, container);

      final undoSemantics = tester.getSemantics(find.bySemanticsLabel('Undo'));
      final redoSemantics = tester.getSemantics(find.bySemanticsLabel('Redo'));
      expect(
        undoSemantics.getSemanticsData().flagsCollection.isEnabled,
        Tristate.isFalse,
      );
      expect(
        redoSemantics.getSemanticsData().flagsCollection.isEnabled,
        Tristate.isFalse,
      );
      expect(
        tester
            .widget<InkWell>(
              find.descendant(
                of: find.byTooltip('Undo'),
                matching: find.byType(InkWell),
              ),
            )
            .onTap,
        isNull,
      );
      expect(
        tester
            .widget<InkWell>(
              find.descendant(
                of: find.byTooltip('Redo'),
                matching: find.byType(InkWell),
              ),
            )
            .onTap,
        isNull,
      );

      await tester.tap(find.byTooltip('Theme: System'));
      await tester.pumpAndSettle();
      expect(
        container.read(editorControllerProvider).themeMode,
        ThemeMode.light,
      );
      expect(find.byTooltip('Theme: Light'), findsOneWidget);

      await tester.tap(find.byTooltip('Theme: Light'));
      await tester.pumpAndSettle();
      expect(
        container.read(editorControllerProvider).themeMode,
        ThemeMode.dark,
      );
      expect(find.byTooltip('Theme: Dark'), findsOneWidget);
    });

    testWidgets(
      'keeps committed page layer and ActiveStrokePainter inside one RepaintBoundary',
      (tester) async {
        final container = ProviderContainer();
        addTearDown(container.dispose);
        await pumpLandscape(tester, container);

        final pageId = container.read(editorControllerProvider).pages.first.pageId;
        final boundaryFinder = find.byKey(
          ValueKey<String>('page_boundary_$pageId'),
        );
        expect(boundaryFinder, findsOneWidget);

        final gesture = await tester.createGesture(
          pointer: 11,
          kind: PointerDeviceKind.stylus,
        );
        await gesture.down(const Offset(512, 384));
        await tester.pump();
        await gesture.moveTo(const Offset(540, 410));
        await tester.pump();

        expect(
          find.descendant(
            of: boundaryFinder,
            matching: find.byType(RepaintBoundary),
          ),
          findsNothing,
        );

        await gesture.cancel();
        await tester.pump();
      },
    );

    testWidgets(
      'Highlighter -> Eraser keeps Highlighter Color tooltips',
      (tester) async {
        final container = ProviderContainer();
        addTearDown(container.dispose);
        await pumpLandscape(tester, container);

        await tester.tap(find.byTooltip('Highlighter'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Eraser'));
        await tester.pumpAndSettle();

        expect(find.byTooltip('Highlighter Color 1'), findsOneWidget);
        expect(find.byTooltip('Ink Color 1'), findsNothing);
      },
    );

    testWidgets(
      'resting touch pointers do not cancel active stylus stroke or pan page',
      (tester) async {
        final container = ProviderContainer();
        addTearDown(container.dispose);
        await pumpLandscape(tester, container);

        final pageId = container.read(editorControllerProvider).pages.first.pageId;
        final boundaryFinder = find.byKey(
          ValueKey<String>('page_boundary_$pageId'),
        );
        final initialTopLeft = tester.getTopLeft(boundaryFinder);

        final stylus = await tester.createGesture(
          pointer: 20,
          kind: PointerDeviceKind.stylus,
        );
        final palm1 = await tester.createGesture(
          pointer: 21,
          kind: PointerDeviceKind.touch,
        );
        final palm2 = await tester.createGesture(
          pointer: 22,
          kind: PointerDeviceKind.touch,
        );

        await stylus.down(const Offset(512, 384));
        await tester.pump();
        await stylus.moveTo(const Offset(540, 400));
        await tester.pump();
        expect(container.read(editorControllerProvider).activeStroke, isNotNull);

        await palm1.down(const Offset(360, 420));
        await tester.pump();
        await palm1.moveTo(const Offset(390, 500));
        await tester.pump();
        expect(tester.getTopLeft(boundaryFinder), initialTopLeft);
        expect(container.read(editorControllerProvider).activeStroke, isNotNull);

        await palm2.down(const Offset(420, 460));
        await tester.pump();
        await palm2.moveTo(const Offset(450, 540));
        await tester.pump();
        expect(tester.getTopLeft(boundaryFinder), initialTopLeft);
        expect(container.read(editorControllerProvider).activeStroke, isNotNull);

        await stylus.moveTo(const Offset(580, 420));
        await stylus.up();
        await palm1.up();
        await palm2.up();
        await tester.pump();

        final state = container.read(editorControllerProvider);
        expect(state.activeStroke, isNull);
        expect(state.pages.first.content.strokes, hasLength(1));
        expect(state.pages.first.content.strokes.first.points.length, 3);
      },
    );

    testWidgets(
      'evicted page clears pending raster key and re-caches when scrolled back',
      (tester) async {
        final container = ProviderContainer();
        addTearDown(container.dispose);

        tester.view.physicalSize = const Size(1024, 768);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final controller = container.read(editorControllerProvider.notifier);
        controller.addBlankPage();
        controller.addBlankPage();
        controller.addBlankPage();
        final page0Id = container.read(editorControllerProvider).pages.first.pageId;
        final page0Finder = find.byKey(ValueKey<String>('page_boundary_$page0Id'));

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: Consumer(
              builder: (context, ref, _) {
                final themeMode = ref.watch(appThemeModeProvider);
                return MaterialApp(
                  title: 'NoteEiei',
                  debugShowCheckedModeBanner: false,
                  theme: AppTheme.light(),
                  darkTheme: AppTheme.dark(),
                  themeMode: themeMode,
                  home: const EditorScreen(),
                );
              },
            ),
          ),
        );
        // Page 0 rasterization is scheduled immediately on first frame.
        expect(page0Finder, findsOneWidget);

        // Scroll straight to page 3 before letting rasterization settle,
        // evicting page 0 from [visiblePages +/- 1].
        await tester.sendEventToBinding(
          const PointerScrollEvent(
            position: Offset(512, 384),
            scrollDelta: Offset(0, 2600),
          ),
        );
        await tester.pump();
        expect(page0Finder, findsNothing);

        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 80)),
        );
        await tester.pump();

        // Scroll back to page 0 at the exact same revision/pixelRatio/theme.
        await tester.sendEventToBinding(
          const PointerScrollEvent(
            position: Offset(512, 384),
            scrollDelta: Offset(0, -2600),
          ),
        );
        await tester.pump();
        expect(page0Finder, findsOneWidget);

        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 120)),
        );
        await tester.pump();

        expect(
          find.descendant(of: page0Finder, matching: find.byType(RawImage)),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'page shadow lives outside RepaintBoundary and floating chrome shadows sit outside ClipRRect using shadowColor',
      (tester) async {
        final container = ProviderContainer();
        addTearDown(container.dispose);
        final controller = container.read(editorControllerProvider.notifier);
        controller.cycleThemeMode(); // system -> light
        controller.cycleThemeMode(); // light -> dark
        await pumpLandscape(tester, container);

        // Open Eraser popover so all 3 floating chrome widgets are mounted.
        final eraserButton = find.byTooltip('Eraser');
        await tester.tap(eraserButton);
        await tester.pumpAndSettle();
        await tester.tap(eraserButton);
        await tester.pumpAndSettle();

        final pageId = container.read(editorControllerProvider).pages.first.pageId;
        final boundaryFinder = find.byKey(
          ValueKey<String>('page_boundary_$pageId'),
        );
        final expectedShadowRgb = Theme.of(
          tester.element(boundaryFinder),
        ).shadowColor;

        bool hasBoxShadow(Widget widget) {
          BoxDecoration? dec;
          if (widget is DecoratedBox && widget.decoration is BoxDecoration) {
            dec = widget.decoration as BoxDecoration;
          } else if (widget is Container && widget.decoration is BoxDecoration) {
            dec = widget.decoration as BoxDecoration;
          }
          return dec?.boxShadow != null && dec!.boxShadow!.isNotEmpty;
        }

        List<BoxShadow> shadowsOf(Widget widget) {
          if (widget is DecoratedBox && widget.decoration is BoxDecoration) {
            return (widget.decoration as BoxDecoration).boxShadow!;
          }
          return ((widget as Container).decoration as BoxDecoration).boxShadow!;
        }

        // Page shadow must NOT be inside RepaintBoundary; must be an ancestor.
        final insidePageShadows = find
            .descendant(of: boundaryFinder, matching: find.byWidgetPredicate(hasBoxShadow));
        expect(insidePageShadows, findsNothing);

        final pageShadowAncestor = find.ancestor(
          of: boundaryFinder,
          matching: find.byWidgetPredicate(hasBoxShadow),
        );
        expect(pageShadowAncestor, findsWidgets);
        final pageShadow = shadowsOf(tester.widget(pageShadowAncestor.first)).first;
        expect(pageShadow.color.r, expectedShadowRgb.r);
        expect(pageShadow.color.g, expectedShadowRgb.g);
        expect(pageShadow.color.b, expectedShadowRgb.b);

        // Floating pill toolbar: outer DecoratedBox with shadow wraps ClipRRect.
        final pillFinder = find.byType(FloatingPillToolbar);
        final pillClip = find
            .descendant(of: pillFinder, matching: find.byType(ClipRRect))
            .first;
        final pillShadow = find.ancestor(
          of: pillClip,
          matching: find.byWidgetPredicate(hasBoxShadow),
        );
        expect(pillShadow, findsOneWidget);
        expect(
          find.descendant(of: pillClip, matching: find.byWidgetPredicate(hasBoxShadow)),
          findsNothing,
        );
        final pillBoxShadow = shadowsOf(tester.widget(pillShadow)).first;
        expect(pillBoxShadow.color.r, expectedShadowRgb.r);
        expect(pillBoxShadow.color.g, expectedShadowRgb.g);
        expect(pillBoxShadow.color.b, expectedShadowRgb.b);

        // Eraser popover: outer DecoratedBox with shadow wraps ClipRRect.
        final popoverText = find.text('Eraser Mode');
        final popoverClip = find
            .ancestor(of: popoverText, matching: find.byType(ClipRRect))
            .first;
        final popoverShadow = find.ancestor(
          of: popoverClip,
          matching: find.byWidgetPredicate(hasBoxShadow),
        );
        expect(popoverShadow, findsOneWidget);
        expect(
          find.descendant(
            of: popoverClip,
            matching: find.byWidgetPredicate(hasBoxShadow),
          ),
          findsNothing,
        );
        final popoverBoxShadow = shadowsOf(tester.widget(popoverShadow)).first;
        expect(popoverBoxShadow.color.r, expectedShadowRgb.r);
        expect(popoverBoxShadow.color.g, expectedShadowRgb.g);
        expect(popoverBoxShadow.color.b, expectedShadowRgb.b);

        // Zoom pill: outer DecoratedBox with shadow wraps ClipRRect.
        final zoomClip = find
            .ancestor(of: find.text('100%'), matching: find.byType(ClipRRect))
            .first;
        final zoomShadow = find.ancestor(
          of: zoomClip,
          matching: find.byWidgetPredicate(hasBoxShadow),
        );
        expect(zoomShadow, findsOneWidget);
        expect(
          find.descendant(of: zoomClip, matching: find.byWidgetPredicate(hasBoxShadow)),
          findsNothing,
        );
        final zoomBoxShadow = shadowsOf(tester.widget(zoomShadow)).first;
        expect(zoomBoxShadow.color.r, expectedShadowRgb.r);
        expect(zoomBoxShadow.color.g, expectedShadowRgb.g);
        expect(zoomBoxShadow.color.b, expectedShadowRgb.b);
      },
    );

    testWidgets(
      '3-touch lift and move re-seeds pinch metrics without zoom or pan jump',
      (tester) async {
        final container = ProviderContainer();
        addTearDown(container.dispose);
        await pumpLandscape(tester, container);

        final pageId = container.read(editorControllerProvider).pages.first.pageId;
        final boundaryFinder = find.byKey(
          ValueKey<String>('page_boundary_$pageId'),
        );
        final initialTopLeft = tester.getTopLeft(boundaryFinder);

        final t1 = await tester.createGesture(
          pointer: 31,
          kind: PointerDeviceKind.touch,
        );
        final t2 = await tester.createGesture(
          pointer: 32,
          kind: PointerDeviceKind.touch,
        );
        final t3 = await tester.createGesture(
          pointer: 33,
          kind: PointerDeviceKind.touch,
        );

        await t1.down(const Offset(300, 300));
        await t2.down(const Offset(500, 300));
        await t3.down(const Offset(700, 500));
        await tester.pump();

        // Lift p1 so remaining pinch pair switches from (p1, p2) to (p2, p3).
        await t1.up();
        await tester.pump();

        // Moving p2 slightly must re-seed cleanly with no jump.
        await t2.moveTo(const Offset(501, 300));
        await tester.pump();

        expect(find.text('100%'), findsOneWidget);
        expect(tester.getTopLeft(boundaryFinder), initialTopLeft);

        await t2.up();
        await t3.up();
        await tester.pump();
      },
    );

    testWidgets(
      'non-touch stroke start clears stale pinch metrics before touches move again',
      (tester) async {
        final container = ProviderContainer();
        addTearDown(container.dispose);
        await pumpLandscape(tester, container);

        final pageId = container.read(editorControllerProvider).pages.first.pageId;
        final boundaryFinder = find.byKey(
          ValueKey<String>('page_boundary_$pageId'),
        );
        final initialTopLeft = tester.getTopLeft(boundaryFinder);

        final t1 = await tester.createGesture(
          pointer: 41,
          kind: PointerDeviceKind.touch,
        );
        final t2 = await tester.createGesture(
          pointer: 42,
          kind: PointerDeviceKind.touch,
        );
        final stylus = await tester.createGesture(
          pointer: 43,
          kind: PointerDeviceKind.stylus,
        );

        await t1.down(const Offset(300, 300));
        await t2.down(const Offset(500, 300));
        await tester.pump();

        // Non-touch stroke begins while two touches are down, and t2 drifts during it.
        await stylus.down(const Offset(520, 380));
        await tester.pump();
        await t2.moveTo(const Offset(700, 300));
        await tester.pump();
        await stylus.up();
        await tester.pump();

        // First touch move after stylus lift must re-seed instead of jumping to 200%.
        await t1.moveTo(const Offset(301, 300));
        await tester.pump();

        expect(find.text('100%'), findsOneWidget);
        expect(tester.getTopLeft(boundaryFinder), initialTopLeft);

        await t1.up();
        await t2.up();
        await tester.pump();
      },
    );

    testWidgets(
      'unselected ink swatch ring uses higher-contrast textMuted in dark mode and border in light mode',
      (tester) async {
        double contrastRatio(Color a, Color b) {
          final l1 = a.computeLuminance();
          final l2 = b.computeLuminance();
          final lighter = l1 > l2 ? l1 : l2;
          final darker = l1 > l2 ? l2 : l1;
          return (lighter + 0.05) / (darker + 0.05);
        }

        final container = ProviderContainer();
        addTearDown(container.dispose);
        final controller = container.read(editorControllerProvider.notifier);
        controller.cycleThemeMode(); // system -> light
        await pumpLandscape(tester, container);

        // Ink Color 1 is selected initially; Ink Color 2 is unselected.
        Border swatchBorder(String tooltip) {
          final swatch = find.descendant(
            of: find.byTooltip(tooltip),
            matching: find.byType(AnimatedContainer),
          );
          final dec = tester.widget<AnimatedContainer>(swatch).decoration
              as BoxDecoration;
          return dec.border! as Border;
        }

        expect(swatchBorder('Ink Color 2').top.color, NoteEieiColors.light.border);

        controller.cycleThemeMode(); // light -> dark
        await tester.pumpAndSettle();

        final darkBorderColor = swatchBorder('Ink Color 2').top.color;
        expect(darkBorderColor, NoteEieiColors.dark.textMuted);
        expect(
          contrastRatio(darkBorderColor, NoteEieiColors.dark.pillBackground),
          greaterThanOrEqualTo(3.0),
        );
      },
    );

    testWidgets(
      'theme changes re-rasterize cached pages cleanly after deferred disposal',
      (tester) async {
        final container = ProviderContainer();
        addTearDown(container.dispose);
        final controller = container.read(editorControllerProvider.notifier);
        controller.cycleThemeMode(); // system -> light
        await pumpLandscape(tester, container);

        final pageId = container.read(editorControllerProvider).pages.first.pageId;
        final boundaryFinder = find.byKey(
          ValueKey<String>('page_boundary_$pageId'),
        );

        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 120)),
        );
        await tester.pump();
        expect(
          find.descendant(of: boundaryFinder, matching: find.byType(RawImage)),
          findsOneWidget,
        );

        controller.cycleThemeMode(); // light -> dark
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 120)),
        );
        await tester.pump();
        expect(
          find.descendant(of: boundaryFinder, matching: find.byType(RawImage)),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });
}
