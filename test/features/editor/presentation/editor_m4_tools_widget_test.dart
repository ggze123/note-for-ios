import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noteeiei/core/storage/asset_store.dart';
import 'package:noteeiei/core/storage/storage_providers.dart';
import 'package:noteeiei/core/theme/app_theme.dart';
import 'package:noteeiei/features/editor/presentation/editor_screen.dart';
import 'package:noteeiei/features/editor/state/editor_controller.dart';
import 'package:noteeiei/features/editor/tools/image_import_service.dart';

Future<Uint8List> _makeTestPng(int width, int height, Color color) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(
    Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    Paint()..color = color,
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  try {
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    return byteData!.buffer.asUint8List();
  } finally {
    image.dispose();
    picture.dispose();
  }
}

void main() {
  late Directory tempDir;
  late AssetStore assetStore;
  late Uint8List samplePngBytes;

  setUpAll(() async {
    samplePngBytes = await _makeTestPng(120, 80, const Color(0xFF0D9488));
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('noteeiei_m4_widget_');
    assetStore = AssetStore(tempDir);
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Future<ProviderContainer> pumpEditor(
    WidgetTester tester, {
    required Size size,
    required ThemeData theme,
    Future<PickedImageFile?> Function()? onPickImage,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final container = ProviderContainer(
      overrides: <Override>[
        assetStoreProvider.overrideWith((ref) async => assetStore),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: theme,
          home: EditorScreen(onPickImage: onPickImage),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  testWidgets('M4 toolbar controls maintain >=44x44pt targets and zero overflow in Light & Dark', (tester) async {
    for (final (size, theme) in <(Size, ThemeData)>[
      (const Size(500, 800), AppTheme.light()),
      (const Size(1024, 768), AppTheme.dark()),
    ]) {
      await pumpEditor(tester, size: size, theme: theme);

      for (final tooltip in const <String>[
        'Lasso',
        'Text Box',
        'Insert Image',
      ]) {
        final finder = find.byTooltip(tooltip);
        expect(finder, findsOneWidget, reason: 'Missing $tooltip at $size');
        final rect = tester.getRect(finder);
        expect(rect.width, greaterThanOrEqualTo(44.0));
        expect(rect.height, greaterThanOrEqualTo(44.0));
      }
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('end-to-end Text Box creation, Thai/Emoji typing, formatting, and Done commit', (tester) async {
    final container = await pumpEditor(
      tester,
      size: const Size(1024, 768),
      theme: AppTheme.light(),
    );

    await tester.tap(find.byTooltip('Text Box'));
    await tester.pumpAndSettle();

    // Tap inside the A4 page center area with Apple Pencil (stylus-only default).
    final tap = await tester.startGesture(
      const Offset(512, 320),
      kind: PointerDeviceKind.stylus,
    );
    await tap.up();
    await tester.pumpAndSettle();

    final fieldFinder = find.byType(TextField);
    expect(fieldFinder, findsOneWidget);
    await tester.enterText(fieldFinder, 'สวัสดี NoteEiei 📝');
    await tester.pump();

    await tester.tap(find.byTooltip('Bold'));
    await tester.tap(find.byTooltip('Italic'));
    await tester.tap(find.byTooltip('Align Center'));
    await tester.tap(find.byTooltip('Increase Font Size'));
    await tester.pump();

    await tester.tap(find.byTooltip('Done Editing Text'));
    await tester.pumpAndSettle();

    final boxes =
        container.read(editorControllerProvider).pages.first.content.textBoxes;
    expect(boxes, hasLength(1));
    expect(boxes.first.text, 'สวัสดี NoteEiei 📝');
    expect(boxes.first.isBold, isTrue);
    expect(boxes.first.isItalic, isTrue);
    expect(boxes.first.textAlign, 'center');
    expect(boxes.first.fontSizePt, 20.0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('end-to-end Insert Image, Duplicate, and Delete via overlay bar', (tester) async {
    final container = await pumpEditor(
      tester,
      size: const Size(1024, 768),
      theme: AppTheme.dark(),
      onPickImage: () async => PickedImageFile(
        bytes: samplePngBytes,
        fileName: 'sample.png',
      ),
    );

    await container.read(assetStoreProvider.future);
    await tester.tap(find.byTooltip('Insert Image'));
    for (var i = 0; i < 20; i++) {
      if (container
          .read(editorControllerProvider)
          .pages
          .first
          .content
          .images
          .isNotEmpty) {
        break;
      }
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pump();
    }
    await tester.pumpAndSettle();

    var images =
        container.read(editorControllerProvider).pages.first.content.images;
    expect(images, hasLength(1));
    expect(find.byTooltip('Duplicate Image'), findsOneWidget);

    await tester.tap(find.byTooltip('Duplicate Image'));
    await tester.pumpAndSettle();
    images =
        container.read(editorControllerProvider).pages.first.content.images;
    expect(images, hasLength(2));

    await tester.tap(find.byTooltip('Delete Image'));
    await tester.pumpAndSettle();
    images =
        container.read(editorControllerProvider).pages.first.content.images;
    expect(images, hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('end-to-end Lasso selection, Recolor, Duplicate, Delete, and Undo/Redo', (tester) async {
    final container = await pumpEditor(
      tester,
      size: const Size(1024, 768),
      theme: AppTheme.light(),
    );

    // Draw a pen stroke on page center.
    final gesture = await tester.startGesture(
      const Offset(450, 300),
      kind: PointerDeviceKind.stylus,
    );
    await gesture.moveTo(const Offset(550, 320));
    await gesture.up();
    await tester.pumpAndSettle();

    expect(
      container.read(editorControllerProvider).pages.first.content.strokes,
      hasLength(1),
    );

    // Switch to Lasso and circle the stroke.
    await tester.tap(find.byTooltip('Lasso'));
    await tester.pumpAndSettle();

    final lasso = await tester.startGesture(
      const Offset(400, 260),
      kind: PointerDeviceKind.stylus,
    );
    await lasso.moveTo(const Offset(600, 260));
    await lasso.moveTo(const Offset(600, 380));
    await lasso.moveTo(const Offset(400, 380));
    await lasso.moveTo(const Offset(400, 260));
    await lasso.up();
    await tester.pumpAndSettle();

    expect(find.byTooltip('Recolor Selection'), findsOneWidget);
    await tester.tap(find.byTooltip('Recolor Selection'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Apply Color 3'));
    await tester.pumpAndSettle();

    expect(
      container
          .read(editorControllerProvider)
          .pages
          .first
          .content
          .strokes
          .first
          .colorArgb,
      EditorController.defaultPenColors[2],
    );

    await tester.tap(find.byTooltip('Duplicate Selection'));
    await tester.pumpAndSettle();
    expect(
      container.read(editorControllerProvider).pages.first.content.strokes,
      hasLength(2),
    );

    await tester.tap(find.byTooltip('Delete Selection'));
    await tester.pumpAndSettle();
    expect(
      container.read(editorControllerProvider).pages.first.content.strokes,
      hasLength(1),
    );

    await tester.tap(find.byTooltip('Undo'));
    await tester.pumpAndSettle();
    expect(
      container.read(editorControllerProvider).pages.first.content.strokes,
      hasLength(2),
    );
    expect(tester.takeException(), isNull);
  });
}
