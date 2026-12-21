import 'dart:ui';

/// Resolves normalized stroke pressure from varying stylus hardware or falls
/// back to pointer velocity for devices without pressure variation (such as
/// Apple Pencil USB-C, mouse, and touch).
class AdaptivePressureResolver {
  const AdaptivePressureResolver();

  static const double minPressure = 0.18;
  static const double maxPressure = 1.0;
  static const double defaultPressure = 0.55;
  static const double minHardwareRange = 0.01;

  static const double _maxVelocityPtPerMs = 1.8;
  static const double _smoothingAlpha = 0.35;

  /// Returns `true` only when [kind] is a stylus with finite readings and a
  /// real hardware pressure range greater than [minHardwareRange].
  static bool isVaryingHardwarePressure({
    required PointerDeviceKind kind,
    required double pressure,
    required double pressureMin,
    required double pressureMax,
  }) {
    final isStylus = kind == PointerDeviceKind.stylus ||
        kind == PointerDeviceKind.invertedStylus;
    if (!isStylus) return false;
    if (!pressure.isFinite || !pressureMin.isFinite || !pressureMax.isFinite) {
      return false;
    }
    final range = pressureMax - pressureMin;
    return range.isFinite && range > minHardwareRange;
  }

  /// Resolves a finite pressure value clamped to `[0.18, 1.0]`.
  ///
  /// Uses normalized hardware pressure when [isVaryingHardwarePressure] is
  /// `true`; otherwise computes a velocity-based fallback (slower = thicker,
  /// faster = thinner) exponentially smoothed with [previousResolvedPressure].
  double resolveNormalizedPressure({
    required PointerDeviceKind kind,
    required double rawPressure,
    required double pressureMin,
    required double pressureMax,
    required Offset? previousPoint,
    required Offset currentPoint,
    required int dtMs,
    double? previousResolvedPressure,
  }) {
    final hasPreviousResolved =
        previousResolvedPressure != null && previousResolvedPressure.isFinite;
    final fallback = hasPreviousResolved
        ? previousResolvedPressure.clamp(minPressure, maxPressure)
        : defaultPressure;

    if (isVaryingHardwarePressure(
      kind: kind,
      pressure: rawPressure,
      pressureMin: pressureMin,
      pressureMax: pressureMax,
    )) {
      final normalized = (rawPressure - pressureMin) / (pressureMax - pressureMin);
      if (!normalized.isFinite) return fallback;
      return normalized.clamp(minPressure, maxPressure);
    }

    if (previousPoint == null || dtMs <= 0) return fallback;
    if (!previousPoint.dx.isFinite ||
        !previousPoint.dy.isFinite ||
        !currentPoint.dx.isFinite ||
        !currentPoint.dy.isFinite) {
      return fallback;
    }

    final distance = (currentPoint - previousPoint).distance;
    if (!distance.isFinite) return fallback;

    final velocityPtPerMs = distance / dtMs;
    final speedFactor = (velocityPtPerMs / _maxVelocityPtPerMs).clamp(0.0, 1.0);
    final velocityPressure =
        maxPressure - speedFactor * (maxPressure - minPressure);

    if (hasPreviousResolved) {
      final smoothed =
          fallback * (1.0 - _smoothingAlpha) + velocityPressure * _smoothingAlpha;
      return smoothed.clamp(minPressure, maxPressure);
    }
    return velocityPressure.clamp(minPressure, maxPressure);
  }
}
