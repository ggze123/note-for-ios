import 'package:flutter/gestures.dart';

/// Action resolved for an incoming pointer event on the editor canvas.
enum PointerAction {
  /// Route pointer events to the active drawing or erasing tool.
  draw,

  /// Route pointer events to viewport panning.
  pan,

  /// Ignore pointer events such as secondary mouse clicks or unpressed hover.
  ignore,
}

/// Stateless pointer classification for palm rejection and desktop controls.
class InputPolicy {
  const InputPolicy._();

  /// Classifies a pointer event into [PointerAction.draw],
  /// [PointerAction.pan], or [PointerAction.ignore].
  static PointerAction classifyPointer({
    required PointerDeviceKind kind,
    required int buttons,
    required bool stylusOnlyMode,
    required bool spaceKeyPressed,
  }) {
    switch (kind) {
      case PointerDeviceKind.stylus:
      case PointerDeviceKind.invertedStylus:
        return PointerAction.draw;
      case PointerDeviceKind.touch:
        return stylusOnlyMode ? PointerAction.pan : PointerAction.draw;
      case PointerDeviceKind.mouse:
      case PointerDeviceKind.trackpad:
        if ((buttons & kMiddleMouseButton) != 0) {
          return PointerAction.pan;
        }
        if ((buttons & kPrimaryMouseButton) != 0) {
          return spaceKeyPressed ? PointerAction.pan : PointerAction.draw;
        }
        return PointerAction.ignore;
      case PointerDeviceKind.unknown:
        return PointerAction.ignore;
    }
  }
}
