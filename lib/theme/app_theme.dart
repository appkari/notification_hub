import 'package:flutter/material.dart';

/// Radius scale. Three steps only; the round clear button is the one
/// exception and is a circle on purpose.
class AppRadius {
  AppRadius._();

  static const double sm = 4;
  static const double md = 10;
  static const double lg = 16;

  static BorderRadius get small => BorderRadius.circular(sm);
  static BorderRadius get medium => BorderRadius.circular(md);
  static BorderRadius get large => BorderRadius.circular(lg);
}

/// Spacing scale in logical pixels.
class AppSpace {
  AppSpace._();

  static const double xs = 4;
  static const double s = 8;
  static const double m = 16;
  static const double l = 24;
  static const double xl = 40;
}

/// Colors. Warm paper and graphite ink carry the whole interface. The accent
/// is used in one place: the clear button.
class AppColors {
  AppColors._();

  static const accentLight = Color(0xFFFF5A36);
  static const accentDark = Color(0xFFFF7A59);
}

const _sans = 'Instrument Sans';
const _serif = 'Instrument Serif';

FontWeight _weightFor(double wght) {
  final index = ((wght.clamp(100, 900) - 100) / 100).round();
  return FontWeight.values[index];
}

TextStyle _sansStyle(
  double size,
  double wght, {
  double height = 1.35,
  double letterSpacing = 0,
}) => TextStyle(
  fontFamily: _sans,
  fontSize: size,
  fontWeight: _weightFor(wght),
  fontVariations: [FontVariation('wght', wght)],
  height: height,
  letterSpacing: letterSpacing,
);

TextStyle _serifStyle(double size, {double height = 1.1}) => TextStyle(
  fontFamily: _serif,
  fontSize: size,
  fontWeight: FontWeight.w400,
  height: height,
  letterSpacing: -0.2,
);

/// Serif display style for screen and section titles.
TextStyle serifTitle(BuildContext context, {double size = 24}) =>
    _serifStyle(size).copyWith(color: Theme.of(context).colorScheme.onSurface);

TextTheme _textTheme(Color ink, Color muted) {
  return TextTheme(
    displaySmall: _serifStyle(36).copyWith(color: ink),
    headlineMedium: _serifStyle(30).copyWith(color: ink),
    headlineSmall: _serifStyle(24).copyWith(color: ink),
    titleLarge: _serifStyle(22).copyWith(color: ink),
    titleMedium: _sansStyle(16, 600).copyWith(color: ink),
    titleSmall: _sansStyle(14, 600).copyWith(color: ink),
    bodyLarge: _sansStyle(16, 400, height: 1.4).copyWith(color: ink),
    bodyMedium: _sansStyle(14, 400, height: 1.4).copyWith(color: ink),
    bodySmall: _sansStyle(12.5, 400).copyWith(color: muted),
    labelLarge: _sansStyle(14, 600).copyWith(color: ink),
    labelMedium: _sansStyle(12.5, 500).copyWith(color: muted),
    labelSmall: _sansStyle(11.5, 500).copyWith(color: muted),
  );
}

class AppTheme {
  AppTheme._();

  static ThemeData get light => _build(
    const ColorScheme(
      brightness: Brightness.light,
      primary: Color(0xFF16181D),
      onPrimary: Color(0xFFF6F5F1),
      primaryContainer: Color(0xFFE6E4DD),
      onPrimaryContainer: Color(0xFF16181D),
      secondary: Color(0xFF4A4944),
      onSecondary: Color(0xFFF6F5F1),
      secondaryContainer: Color(0xFFECEAE4),
      onSecondaryContainer: Color(0xFF16181D),
      tertiary: AppColors.accentLight,
      onTertiary: Color(0xFF16181D),
      tertiaryContainer: Color(0xFFFFDAD1),
      onTertiaryContainer: Color(0xFF16181D),
      error: Color(0xFFB3261E),
      onError: Colors.white,
      errorContainer: Color(0xFFF6DCD8),
      onErrorContainer: Color(0xFF410E0B),
      surface: Color(0xFFF6F5F1),
      onSurface: Color(0xFF16181D),
      onSurfaceVariant: Color(0xFF6B6A66),
      surfaceContainerLowest: Color(0xFFFFFFFF),
      surfaceContainerLow: Color(0xFFF1F0EB),
      surfaceContainer: Color(0xFFECEAE4),
      surfaceContainerHigh: Color(0xFFE6E4DD),
      surfaceContainerHighest: Color(0xFFE0DED7),
      outline: Color(0xFF8A8982),
      outlineVariant: Color(0xFFE3E1DA),
      shadow: Color(0xFF000000),
      scrim: Color(0xFF000000),
      inverseSurface: Color(0xFF16181D),
      onInverseSurface: Color(0xFFF6F5F1),
      inversePrimary: Color(0xFFF2F1EC),
    ),
  );

  static ThemeData get dark => _build(
    const ColorScheme(
      brightness: Brightness.dark,
      primary: Color(0xFFF2F1EC),
      onPrimary: Color(0xFF141517),
      primaryContainer: Color(0xFF2C2D32),
      onPrimaryContainer: Color(0xFFF2F1EC),
      secondary: Color(0xFFC9C8C1),
      onSecondary: Color(0xFF141517),
      secondaryContainer: Color(0xFF25262A),
      onSecondaryContainer: Color(0xFFF2F1EC),
      tertiary: AppColors.accentDark,
      onTertiary: Color(0xFF141517),
      tertiaryContainer: Color(0xFF5A2517),
      onTertiaryContainer: Color(0xFFFFDAD1),
      error: Color(0xFFFF8A80),
      onError: Color(0xFF3B0A08),
      errorContainer: Color(0xFF5C1A15),
      onErrorContainer: Color(0xFFFFDAD6),
      surface: Color(0xFF141517),
      onSurface: Color(0xFFF2F1EC),
      onSurfaceVariant: Color(0xFF9A9992),
      surfaceContainerLowest: Color(0xFF0F1012),
      surfaceContainerLow: Color(0xFF191A1D),
      surfaceContainer: Color(0xFF1E1F23),
      surfaceContainerHigh: Color(0xFF25262A),
      surfaceContainerHighest: Color(0xFF2C2D32),
      outline: Color(0xFF75746E),
      outlineVariant: Color(0xFF2A2C31),
      shadow: Color(0xFF000000),
      scrim: Color(0xFF000000),
      inverseSurface: Color(0xFFF2F1EC),
      onInverseSurface: Color(0xFF141517),
      inversePrimary: Color(0xFF16181D),
    ),
  );

  static ThemeData _build(ColorScheme scheme) {
    final text = _textTheme(scheme.onSurface, scheme.onSurfaceVariant);
    final shape = RoundedRectangleBorder(borderRadius: AppRadius.medium);
    final hairline = BorderSide(color: scheme.outlineVariant);

    return ThemeData(
      useMaterial3: true,
      brightness: scheme.brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: scheme.surface,
      canvasColor: scheme.surface,
      fontFamily: _sans,
      textTheme: text,
      splashFactory: InkRipple.splashFactory,
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant,
        thickness: 1,
        space: 1,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: scheme.surface,
        foregroundColor: scheme.onSurface,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        elevation: 0,
        centerTitle: false,
        titleSpacing: AppSpace.m,
        titleTextStyle: _serifStyle(28).copyWith(color: scheme.onSurface),
        iconTheme: IconThemeData(color: scheme.onSurface, size: 22),
        actionsIconTheme: IconThemeData(color: scheme.onSurface, size: 22),
      ),
      cardTheme: CardThemeData(
        color: scheme.surfaceContainerLowest,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.medium,
          side: hairline,
        ),
      ),
      listTileTheme: ListTileThemeData(
        contentPadding: const EdgeInsets.symmetric(horizontal: AppSpace.m),
        iconColor: scheme.onSurfaceVariant,
        titleTextStyle: text.bodyLarge,
        subtitleTextStyle: text.bodySmall,
      ),
      iconTheme: IconThemeData(color: scheme.onSurfaceVariant, size: 22),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: scheme.primary,
          foregroundColor: scheme.onPrimary,
          minimumSize: const Size(0, 46),
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.l),
          shape: shape,
          textStyle: text.labelLarge,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: scheme.primary,
          foregroundColor: scheme.onPrimary,
          elevation: 0,
          minimumSize: const Size(0, 46),
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.l),
          shape: shape,
          textStyle: text.labelLarge,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: scheme.onSurface,
          minimumSize: const Size(0, 46),
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.l),
          side: BorderSide(color: scheme.outline),
          shape: shape,
          textStyle: text.labelLarge,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: scheme.onSurface,
          shape: shape,
          textStyle: text.labelLarge,
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(foregroundColor: scheme.onSurface),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.selected)
                  ? scheme.surface
                  : scheme.outline,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.selected)
                  ? scheme.primary
                  : scheme.surfaceContainerHigh,
        ),
        trackOutlineColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.selected)
                  ? scheme.primary
                  : scheme.outline,
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surfaceContainerLowest,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.large,
          side: hairline,
        ),
        titleTextStyle: _serifStyle(24).copyWith(color: scheme.onSurface),
        contentTextStyle: text.bodyMedium,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        modalBackgroundColor: scheme.surface,
        showDragHandle: true,
        dragHandleColor: scheme.outlineVariant,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppRadius.lg),
          ),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: scheme.inverseSurface,
        contentTextStyle: text.bodyMedium?.copyWith(
          color: scheme.onInverseSurface,
        ),
        actionTextColor:
            scheme.brightness == Brightness.light
                ? AppColors.accentDark
                : scheme.onInverseSurface,
        shape: shape,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: false,
        border: OutlineInputBorder(
          borderRadius: AppRadius.medium,
          borderSide: BorderSide(color: scheme.outline),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: AppRadius.medium,
          borderSide: BorderSide(color: scheme.outline),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: AppRadius.medium,
          borderSide: BorderSide(color: scheme.onSurface, width: 1.5),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: scheme.surfaceContainer,
        side: BorderSide.none,
        shape: RoundedRectangleBorder(borderRadius: AppRadius.small),
        labelStyle: text.labelMedium,
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          shape: shape,
          side: BorderSide(color: scheme.outline),
          selectedBackgroundColor: scheme.primary,
          selectedForegroundColor: scheme.onPrimary,
          foregroundColor: scheme.onSurface,
          textStyle: text.labelLarge,
        ),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: scheme.onSurface,
        linearTrackColor: scheme.surfaceContainerHigh,
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: scheme.inverseSurface,
          borderRadius: AppRadius.small,
        ),
        textStyle: text.labelMedium?.copyWith(color: scheme.onInverseSurface),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: scheme.surfaceContainerLowest,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.medium,
          side: hairline,
        ),
        textStyle: text.bodyMedium,
      ),
    );
  }
}
