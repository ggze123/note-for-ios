import 'package:material_ui/material_ui.dart';

/// Semantic color tokens for NoteEiei's dual-theme stationery studio palette.
class NoteEieiColors extends ThemeExtension<NoteEieiColors> {
  const NoteEieiColors({
    required this.surface,
    required this.surfaceAlt,
    required this.desk,
    required this.textPrimary,
    required this.textMuted,
    required this.border,
    required this.primary,
    required this.onPrimary,
    required this.primarySoft,
    required this.accent,
    required this.destructive,
    required this.paperBase,
    required this.paperRuleLine,
    required this.pillBackground,
  });

  final Color surface;
  final Color surfaceAlt;
  final Color desk;
  final Color textPrimary;
  final Color textMuted;
  final Color border;
  final Color primary;
  final Color onPrimary;
  final Color primarySoft;
  final Color accent;
  final Color destructive;
  final Color paperBase;
  final Color paperRuleLine;
  final Color pillBackground;

  /// Warm Paper Studio palette for daytime studying.
  static const NoteEieiColors light = NoteEieiColors(
    surface: Color(0xFFFFFDF9),
    surfaceAlt: Color(0xFFF6F3EC),
    desk: Color(0xFFE6E0D3),
    textPrimary: Color(0xFF1C2B29),
    textMuted: Color(0xFF55645F),
    border: Color(0xFFCFC7B8),
    primary: Color(0xFF0D9488),
    onPrimary: Color(0xFFFFFFFF),
    primarySoft: Color(0xFFCCFBF1),
    accent: Color(0xFFC2410C),
    destructive: Color(0xFFDC2626),
    paperBase: Color(0xFFFFFEFA),
    paperRuleLine: Color(0xFFD9E1DC),
    pillBackground: Color(0xEDFFFDF9),
  );

  /// Slate Dark Studio palette with bright brand teal accent.
  static const NoteEieiColors dark = NoteEieiColors(
    surface: Color(0xFF141519),
    surfaceAlt: Color(0xFF1E2028),
    desk: Color(0xFF0B0C10),
    textPrimary: Color(0xFFF1F5F9),
    textMuted: Color(0xFF94A3B8),
    border: Color(0xFF2E3340),
    primary: Color(0xFF2DD4BF),
    onPrimary: Color(0xFF0B1120),
    primarySoft: Color(0x2E2DD4BF),
    accent: Color(0xFFFB923C),
    destructive: Color(0xFFF87171),
    paperBase: Color(0xFFFFFFFF),
    paperRuleLine: Color(0xFFDDE5EF),
    pillBackground: Color(0xEB181A22),
  );

  @override
  NoteEieiColors copyWith({
    Color? surface,
    Color? surfaceAlt,
    Color? desk,
    Color? textPrimary,
    Color? textMuted,
    Color? border,
    Color? primary,
    Color? onPrimary,
    Color? primarySoft,
    Color? accent,
    Color? destructive,
    Color? paperBase,
    Color? paperRuleLine,
    Color? pillBackground,
  }) {
    return NoteEieiColors(
      surface: surface ?? this.surface,
      surfaceAlt: surfaceAlt ?? this.surfaceAlt,
      desk: desk ?? this.desk,
      textPrimary: textPrimary ?? this.textPrimary,
      textMuted: textMuted ?? this.textMuted,
      border: border ?? this.border,
      primary: primary ?? this.primary,
      onPrimary: onPrimary ?? this.onPrimary,
      primarySoft: primarySoft ?? this.primarySoft,
      accent: accent ?? this.accent,
      destructive: destructive ?? this.destructive,
      paperBase: paperBase ?? this.paperBase,
      paperRuleLine: paperRuleLine ?? this.paperRuleLine,
      pillBackground: pillBackground ?? this.pillBackground,
    );
  }

  @override
  NoteEieiColors lerp(ThemeExtension<NoteEieiColors>? other, double t) {
    if (other is! NoteEieiColors) return this;
    return NoteEieiColors(
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceAlt: Color.lerp(surfaceAlt, other.surfaceAlt, t)!,
      desk: Color.lerp(desk, other.desk, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      border: Color.lerp(border, other.border, t)!,
      primary: Color.lerp(primary, other.primary, t)!,
      onPrimary: Color.lerp(onPrimary, other.onPrimary, t)!,
      primarySoft: Color.lerp(primarySoft, other.primarySoft, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      destructive: Color.lerp(destructive, other.destructive, t)!,
      paperBase: Color.lerp(paperBase, other.paperBase, t)!,
      paperRuleLine: Color.lerp(paperRuleLine, other.paperRuleLine, t)!,
      pillBackground: Color.lerp(pillBackground, other.pillBackground, t)!,
    );
  }
}

/// Application theme builders backed by [NoteEieiColors].
class AppTheme {
  const AppTheme._();

  static ThemeData light() => _buildTheme(
        brightness: Brightness.light,
        colors: NoteEieiColors.light,
      );

  static ThemeData dark() => _buildTheme(
        brightness: Brightness.dark,
        colors: NoteEieiColors.dark,
      );

  static ThemeData _buildTheme({
    required Brightness brightness,
    required NoteEieiColors colors,
  }) {
    final baseScheme = ColorScheme.fromSeed(
      seedColor: colors.primary,
      brightness: brightness,
    );
    final colorScheme = baseScheme.copyWith(
      primary: colors.primary,
      onPrimary: colors.onPrimary,
      primaryContainer: colors.primarySoft,
      onPrimaryContainer: colors.textPrimary,
      secondary: colors.accent,
      error: colors.destructive,
      surface: colors.surface,
      onSurface: colors.textPrimary,
      onSurfaceVariant: colors.textMuted,
      outline: colors.border,
      outlineVariant: colors.border,
    );

    final baseTextTheme = ThemeData(brightness: brightness).textTheme;
    final textTheme = baseTextTheme.apply(
      bodyColor: colors.textPrimary,
      displayColor: colors.textPrimary,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: colors.desk,
      canvasColor: colors.desk,
      dividerColor: colors.border,
      textTheme: textTheme.copyWith(
        titleMedium: textTheme.titleMedium?.copyWith(
          color: colors.textPrimary,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.2,
        ),
        labelMedium: textTheme.labelMedium?.copyWith(
          color: colors.textPrimary,
          fontWeight: FontWeight.w600,
        ),
        bodySmall: textTheme.bodySmall?.copyWith(
          color: colors.textMuted,
        ),
      ),
      iconTheme: IconThemeData(color: colors.textPrimary, size: 20),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: colors.textPrimary,
          borderRadius: BorderRadius.circular(8),
        ),
        textStyle: textTheme.bodySmall?.copyWith(color: colors.surface),
        waitDuration: const Duration(milliseconds: 350),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: colors.primary,
        inactiveTrackColor: colors.border,
        thumbColor: colors.primary,
        overlayColor: colors.primarySoft,
        trackHeight: 4,
      ),
      extensions: <ThemeExtension<dynamic>>[colors],
    );
  }
}
