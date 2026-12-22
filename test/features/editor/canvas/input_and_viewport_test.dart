import 'dart:ui' show Offset, Size;

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noteeiei/features/editor/canvas/input_policy.dart';
import 'package:noteeiei/features/editor/canvas/viewport_controller.dart';

void main() {
  group('InputPolicy.classifyPointer', () {
    test('stylus and invertedStylus always draw regardless of mode or keys', () {
      for (final kind in [
        PointerDeviceKind.stylus,
        PointerDeviceKind.invertedStylus,
      ]) {
        expect(
          InputPolicy.classifyPointer(
            kind: kind,
            buttons: 0,
            stylusOnlyMode: true,
            spaceKeyPressed: false,
          ),
          PointerAction.draw,
        );
        expect(
          InputPolicy.classifyPointer(
            kind: kind,
            buttons: kPrimaryMouseButton,
            stylusOnlyMode: true,
            spaceKeyPressed: true,
          ),
          PointerAction.draw,
        );
        expect(
          InputPolicy.classifyPointer(
            kind: kind,
            buttons: 0,
            stylusOnlyMode: false,
            spaceKeyPressed: false,
          ),
          PointerAction.draw,
        );
      }
    });

    test('touch pans in stylusOnlyMode and draws when disabled', () {
      expect(
        InputPolicy.classifyPointer(
          kind: PointerDeviceKind.touch,
          buttons: kPrimaryMouseButton,
          stylusOnlyMode: true,
          spaceKeyPressed: false,
        ),
        PointerAction.pan,
      );
      expect(
        InputPolicy.classifyPointer(
          kind: PointerDeviceKind.touch,
          buttons: kPrimaryMouseButton,
          stylusOnlyMode: false,
          spaceKeyPressed: false,
        ),
        PointerAction.draw,
      );
    });

    test('mouse and trackpad follow button and Space modifier rules', () {
      for (final kind in [
        PointerDeviceKind.mouse,
        PointerDeviceKind.trackpad,
      ]) {
        expect(
          InputPolicy.classifyPointer(
            kind: kind,
            buttons: kPrimaryMouseButton,
            stylusOnlyMode: true,
            spaceKeyPressed: false,
          ),
          PointerAction.draw,
        );
        expect(
          InputPolicy.classifyPointer(
            kind: kind,
            buttons: kPrimaryMouseButton,
            stylusOnlyMode: true,
            spaceKeyPressed: true,
          ),
          PointerAction.pan,
        );
        expect(
          InputPolicy.classifyPointer(
            kind: kind,
            buttons: kMiddleMouseButton,
            stylusOnlyMode: true,
            spaceKeyPressed: false,
          ),
          PointerAction.pan,
        );
        expect(
          InputPolicy.classifyPointer(
            kind: kind,
            buttons: kMiddleMouseButton | kPrimaryMouseButton,
            stylusOnlyMode: true,
            spaceKeyPressed: false,
          ),
          PointerAction.pan,
        );
        expect(
          InputPolicy.classifyPointer(
            kind: kind,
            buttons: kSecondaryMouseButton,
            stylusOnlyMode: false,
            spaceKeyPressed: false,
          ),
          PointerAction.ignore,
        );
        expect(
          InputPolicy.classifyPointer(
            kind: kind,
            buttons: 0,
            stylusOnlyMode: false,
            spaceKeyPressed: false,
          ),
          PointerAction.ignore,
        );
      }
    });

    test('unknown pointer kind is ignored', () {
      expect(
        InputPolicy.classifyPointer(
          kind: PointerDeviceKind.unknown,
          buttons: kPrimaryMouseButton,
          stylusOnlyMode: false,
          spaceKeyPressed: false,
        ),
        PointerAction.ignore,
      );
    });
  });

  group('CanvasViewportController', () {
    test('starts with default scale 1.0, panOffset zero, and expected bounds', () {
      final controller = CanvasViewportController();
      addTearDown(controller.dispose);

      expect(CanvasViewportController.minScale, 0.5);
      expect(CanvasViewportController.maxScale, 5.0);
      expect(CanvasViewportController.pageGapPt, 16.0);
      expect(controller.scale, 1.0);
      expect(controller.panOffset, Offset.zero);
    });

    test('clamps out-of-bounds finite scales and ignores non-finite scales', () {
      final controller = CanvasViewportController();
      addTearDown(controller.dispose);

      var notifications = 0;
      controller.addListener(() => notifications++);

      controller.setScale(0.1);
      expect(controller.scale, 0.5);
      expect(notifications, 1);

      controller.setScale(-2.0);
      expect(controller.scale, 0.5);
      expect(notifications, 1);

      controller.setScale(10.0);
      expect(controller.scale, 5.0);
      expect(notifications, 2);

      controller.setScale(2.25);
      expect(controller.scale, 2.25);
      expect(notifications, 3);

      controller.setScale(double.nan);
      expect(controller.scale, 2.25);
      expect(notifications, 3);

      controller.setScale(double.infinity);
      expect(controller.scale, 2.25);
      expect(notifications, 3);

      controller.setScale(double.negativeInfinity);
      expect(controller.scale, 2.25);
      expect(notifications, 3);
    });

    test('focal-point zoom keeps focal point anchored and avoids NaN', () {
      final controller = CanvasViewportController();
      addTearDown(controller.dispose);

      const focal = Offset(100, 200);
      final contentBefore = (focal - controller.panOffset) / controller.scale;

      controller.setScale(2.0, focalPointPx: focal);
      expect(controller.scale, 2.0);
      expect(controller.panOffset, const Offset(-100, -200));

      final screenAfter = contentBefore * controller.scale + controller.panOffset;
      expect(screenAfter.dx, closeTo(focal.dx, 1e-6));
      expect(screenAfter.dy, closeTo(focal.dy, 1e-6));

      // Clamped zoom with a new focal point stays consistent and finite.
      const focal2 = Offset(150, 50);
      final contentBefore2 = (focal2 - controller.panOffset) / controller.scale;
      controller.setScale(10.0, focalPointPx: focal2);
      expect(controller.scale, 5.0);
      final screenAfter2 =
          contentBefore2 * controller.scale + controller.panOffset;
      expect(screenAfter2.dx, closeTo(focal2.dx, 1e-6));
      expect(screenAfter2.dy, closeTo(focal2.dy, 1e-6));

      // Non-finite focal point does not corrupt panOffset.
      final panBeforeInvalidFocal = controller.panOffset;
      controller.setScale(
        1.5,
        focalPointPx: const Offset(double.nan, 100),
      );
      expect(controller.scale, 1.5);
      expect(controller.panOffset, panBeforeInvalidFocal);
    });

    test('panBy, scrollVertical, and resetView validate inputs and notify cleanly', () {
      final controller = CanvasViewportController();
      addTearDown(controller.dispose);

      var notifications = 0;
      controller.addListener(() => notifications++);

      controller.panBy(const Offset(25, -40));
      expect(controller.panOffset, const Offset(25, -40));
      expect(notifications, 1);

      controller.panBy(const Offset(double.nan, 10));
      controller.panBy(const Offset(10, double.infinity));
      controller.panBy(Offset.zero);
      expect(controller.panOffset, const Offset(25, -40));
      expect(notifications, 1);

      controller.scrollVertical(120);
      expect(controller.panOffset, const Offset(25, -160));
      expect(notifications, 2);

      controller.scrollVertical(double.nan);
      controller.scrollVertical(double.infinity);
      controller.scrollVertical(0);
      expect(controller.panOffset, const Offset(25, -160));
      expect(notifications, 2);

      controller.setScale(3.0);
      expect(notifications, 3);

      controller.resetView();
      expect(controller.scale, 1.0);
      expect(controller.panOffset, Offset.zero);
      expect(notifications, 4);

      // Idempotent when already reset.
      controller.resetView();
      expect(notifications, 4);
    });

    test('computeBufferedPageIndices returns exact [visible - 1 .. visible + 1] window', () {
      final controller = CanvasViewportController();
      addTearDown(controller.dispose);

      const a4 = Size(595.28, 841.89);
      final pages = List<Size>.filled(25, a4);
      const stride = 841.89 + 16.0;

      // Top of document: pages 0 and 1 visible -> {0, 1, 2} (no negative index).
      expect(
        controller.computeBufferedPageIndices(
          pageSizesPt: pages,
          viewportHeightPx: 900,
          scrollOffsetPx: 0,
        ),
        {0, 1, 2},
      );

      // Scroll to start of page 10: pages 10 and 11 visible -> {9, 10, 11, 12}.
      expect(
        controller.computeBufferedPageIndices(
          pageSizesPt: pages,
          viewportHeightPx: 900,
          scrollOffsetPx: 10 * stride,
        ),
        {9, 10, 11, 12},
      );

      // Smaller viewport inside page 10 only -> {9, 10, 11}.
      expect(
        controller.computeBufferedPageIndices(
          pageSizesPt: pages,
          viewportHeightPx: 500,
          scrollOffsetPx: 10 * stride + 100,
        ),
        {9, 10, 11},
      );

      // Bottom of document: pages 23 and 24 visible -> clamped at 24 -> {22, 23, 24}.
      final totalHeight = 24 * stride + a4.height;
      expect(
        controller.computeBufferedPageIndices(
          pageSizesPt: pages,
          viewportHeightPx: 900,
          scrollOffsetPx: totalHeight - 900,
        ),
        {22, 23, 24},
      );

      // Respects current zoom scale: at 0.5x each page+gap is 428.945 px,
      // so 900 px viewport shows pages 0, 1, 2 -> {0, 1, 2, 3}.
      controller.setScale(0.5);
      expect(
        controller.computeBufferedPageIndices(
          pageSizesPt: pages,
          viewportHeightPx: 900,
          scrollOffsetPx: 0,
        ),
        {0, 1, 2, 3},
      );

      // Edge cases: empty list, invalid viewport, invalid scroll, out of range.
      expect(
        controller.computeBufferedPageIndices(
          pageSizesPt: const [],
          viewportHeightPx: 900,
          scrollOffsetPx: 0,
        ),
        isEmpty,
      );
      expect(
        controller.computeBufferedPageIndices(
          pageSizesPt: pages,
          viewportHeightPx: 0,
          scrollOffsetPx: 0,
        ),
        isEmpty,
      );
      expect(
        controller.computeBufferedPageIndices(
          pageSizesPt: pages,
          viewportHeightPx: -100,
          scrollOffsetPx: 0,
        ),
        isEmpty,
      );
      expect(
        controller.computeBufferedPageIndices(
          pageSizesPt: pages,
          viewportHeightPx: double.nan,
          scrollOffsetPx: 0,
        ),
        isEmpty,
      );
      expect(
        controller.computeBufferedPageIndices(
          pageSizesPt: pages,
          viewportHeightPx: 900,
          scrollOffsetPx: double.infinity,
        ),
        isEmpty,
      );
      expect(
        controller.computeBufferedPageIndices(
          pageSizesPt: pages,
          viewportHeightPx: 900,
          scrollOffsetPx: -2000,
        ),
        isEmpty,
      );
      expect(
        controller.computeBufferedPageIndices(
          pageSizesPt: pages,
          viewportHeightPx: 900,
          scrollOffsetPx: 50000,
        ),
        isEmpty,
      );
    });
  });
}
