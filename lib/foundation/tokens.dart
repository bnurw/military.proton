/// Single design foundation for the whole app: colors, spacing, radii,
/// and the type scale live here and nowhere else.
///
/// Screens must not hard-code colors or sizes; they compose these tokens
/// (directly or through the shared widgets in `widgets.dart`). Change a
/// token here and every screen changes with it.
///
/// Design language: low-dopamine, calm, high contrast. Near-black
/// background, warm off-white text, one muted accent, no gradients, no
/// confetti colors, no playful shapes.
library;

import 'package:flutter/material.dart';

/// Color tokens.
abstract final class AppColors {
  /// App background.
  static const Color background = Color(0xFF0B0D0C);

  /// Card / sheet surface.
  static const Color surface = Color(0xFF151816);

  /// Raised surface (inputs, selected chips).
  static const Color surfaceRaised = Color(0xFF1E2220);

  /// Hairline borders and dividers.
  static const Color border = Color(0xFF2C332F);

  /// Primary text.
  static const Color textPrimary = Color(0xFFF2F0E9);

  /// Secondary text.
  static const Color textSecondary = Color(0xFFB8BDB4);

  /// Muted/tertiary text.
  static const Color textMuted = Color(0xFF8A9187);

  /// The single accent: muted brass. Used sparingly (next anchor,
  /// primary action, selected state).
  static const Color accent = Color(0xFFC9A86A);

  /// Text on top of [accent].
  static const Color onAccent = Color(0xFF14110A);

  /// Danger / broken streak / rejection.
  static const Color danger = Color(0xFFD97B6C);

  /// Completed / allowed.
  static const Color success = Color(0xFF8FB996);
}

/// Spacing tokens (logical pixels).
abstract final class AppSpacing {
  /// 4 — tight inline gaps.
  static const double xs = 4;

  /// 8 — small gaps.
  static const double sm = 8;

  /// 12 — compact padding.
  static const double md = 12;

  /// 16 — standard padding.
  static const double lg = 16;

  /// 24 — section gaps.
  static const double xl = 24;

  /// 32 — large section gaps.
  static const double xxl = 32;

  /// 48 — screen-level breathing room.
  static const double huge = 48;
}

/// Corner-radius tokens. Deliberately restrained.
abstract final class AppRadii {
  /// Small controls.
  static const double sm = 6;

  /// Cards and inputs.
  static const double md = 10;

  /// Sheets and dialogs.
  static const double lg = 14;
}

/// Type scale. Large, calm, high contrast; no decorative fonts.
abstract final class AppType {
  /// Screen titles.
  static const TextStyle title = TextStyle(
    fontSize: 28,
    fontWeight: FontWeight.w700,
    height: 1.15,
    color: AppColors.textPrimary,
  );

  /// Section headers.
  static const TextStyle sectionHeader = TextStyle(
    fontSize: 13,
    fontWeight: FontWeight.w700,
    letterSpacing: 1.6,
    color: AppColors.textSecondary,
  );

  /// Primary body text.
  static const TextStyle body = TextStyle(
    fontSize: 16,
    height: 1.45,
    color: AppColors.textPrimary,
  );

  /// Secondary body text.
  static const TextStyle bodySecondary = TextStyle(
    fontSize: 14,
    height: 1.45,
    color: AppColors.textSecondary,
  );

  /// Small muted captions.
  static const TextStyle caption = TextStyle(
    fontSize: 12,
    height: 1.4,
    color: AppColors.textMuted,
  );

  /// Large numerals (day count, streak, times).
  static const TextStyle numeral = TextStyle(
    fontSize: 40,
    fontWeight: FontWeight.w700,
    height: 1.05,
    color: AppColors.textPrimary,
  );

  /// Anchor / rule times.
  static const TextStyle time = TextStyle(
    fontSize: 17,
    fontWeight: FontWeight.w600,
    color: AppColors.textPrimary,
    fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
  );

  /// Button labels.
  static const TextStyle button = TextStyle(
    fontSize: 16,
    fontWeight: FontWeight.w700,
    color: AppColors.onAccent,
  );
}

/// The one app theme, built entirely from the tokens above.
ThemeData buildAppTheme() {
  const ColorScheme scheme = ColorScheme.dark(
    primary: AppColors.accent,
    onPrimary: AppColors.onAccent,
    surface: AppColors.surface,
    onSurface: AppColors.textPrimary,
    error: AppColors.danger,
  );
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: scheme,
    scaffoldBackgroundColor: AppColors.background,
    appBarTheme: const AppBarTheme(
      backgroundColor: AppColors.background,
      foregroundColor: AppColors.textPrimary,
      elevation: 0,
      centerTitle: false,
    ),
    navigationBarTheme: const NavigationBarThemeData(
      backgroundColor: AppColors.surface,
      indicatorColor: AppColors.surfaceRaised,
      labelTextStyle: WidgetStatePropertyAll<TextStyle>(AppType.caption),
    ),
    dividerTheme: const DividerThemeData(
      color: AppColors.border,
      thickness: 1,
      space: 1,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppColors.surface,
      hintStyle: AppType.bodySecondary,
      labelStyle: AppType.bodySecondary,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadii.md),
        borderSide: const BorderSide(color: AppColors.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadii.md),
        borderSide: const BorderSide(color: AppColors.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadii.md),
        borderSide: const BorderSide(color: AppColors.accent),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: AppColors.surface,
      selectedColor: AppColors.surfaceRaised,
      side: const BorderSide(color: AppColors.border),
      labelStyle: AppType.body,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.sm),
      ),
    ),
    sliderTheme: const SliderThemeData(
      activeTrackColor: AppColors.accent,
      inactiveTrackColor: AppColors.border,
      thumbColor: AppColors.accent,
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith<Color>(
        (Set<WidgetState> states) {
          return states.contains(WidgetState.selected)
              ? AppColors.onAccent
              : AppColors.textMuted;
        },
      ),
      trackColor: WidgetStateProperty.resolveWith<Color>(
        (Set<WidgetState> states) {
          return states.contains(WidgetState.selected)
              ? AppColors.accent
              : AppColors.surfaceRaised;
        },
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.lg),
      ),
    ),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: AppColors.surfaceRaised,
      contentTextStyle: AppType.body,
      behavior: SnackBarBehavior.floating,
    ),
  );
}
