/// Single design foundation for the whole app: colors, spacing, radii,
/// and the type scale live here and nowhere else.
///
/// Screens must not hard-code colors or sizes; they compose these tokens
/// (directly or through the shared widgets in `widgets.dart`). Change a
/// token here and every screen changes with it.
///
/// Design language (owner direction 2026-12-24): light, clear, calm.
/// Near-white background, white cards with soft shadows, black primary
/// text, grey secondary text, black primary actions. No gradients, no
/// confetti colors; danger/success stay muted but readable on white.
library;

import 'package:flutter/material.dart';

/// Color tokens.
abstract final class AppColors {
  /// App background: near-white.
  static const Color background = Color(0xFFF7F7F5);

  /// Card / sheet surface: white.
  static const Color surface = Color(0xFFFFFFFF);

  /// Raised surface (inputs, selected chips, progress track).
  static const Color surfaceRaised = Color(0xFFF0F0EC);

  /// Hairline borders and dividers: light grey.
  static const Color border = Color(0xFFE3E3DE);

  /// Primary text: near-black.
  static const Color textPrimary = Color(0xFF111111);

  /// Secondary text: grey, readable on white.
  static const Color textSecondary = Color(0xFF5C5C58);

  /// Muted/tertiary text.
  static const Color textMuted = Color(0xFF8A8A84);

  /// The single accent: black (owner asked white/black). Used for
  /// primary actions, selected state, progress.
  static const Color accent = Color(0xFF111111);

  /// Text on top of [accent]: white.
  static const Color onAccent = Color(0xFFFFFFFF);

  /// Danger / broken streak / rejection: deep red, readable on white.
  static const Color danger = Color(0xFFB3261E);

  /// Completed / allowed: deep green, readable on white.
  /// Granted/accepted blue (Nur): permission icon turns blue.
  /// Selected chip fill: deep charcoal, softer than pure black
  /// (owner: pure black marking looked too harsh).
  static const Color selectedFill = Color(0xFF23232B);
  static const Color acceptedBlue = Color(0xFF1565C0);
  static const Color success = Color(0xFF1E7A34);

  /// Light danger tint for error banners on white.
  static const Color dangerSurface = Color(0xFFFDECEA);

  /// Soft card shadow color.
  static const Color shadow = Color(0x14000000);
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

/// Corner-radius tokens: soft, rounded, friendly.
abstract final class AppRadii {
  /// Small controls.
  static const double sm = 10;

  /// Inputs and buttons.
  static const double md = 14;

  /// Cards.
  static const double lg = 18;

  /// Sheets and dialogs.
  static const double xl = 22;

  /// Pill chips.
  static const double pill = 999;
}

/// Type scale. Large, calm, high contrast; no decorative fonts.
abstract final class AppType {
  /// Screen titles.
  static const TextStyle title = TextStyle(
    fontSize: 30,
    fontWeight: FontWeight.w700,
    height: 1.15,
    color: AppColors.textPrimary,
  );

  /// Section headers.
  static const TextStyle sectionHeader = TextStyle(
    fontSize: 13,
    fontWeight: FontWeight.w700,
    letterSpacing: 1.6,
    color: AppColors.textMuted,
  );

  /// Bold section title (numbered/icon headers, Nur: main headings
  /// must be bold and eye-catching).
  static const TextStyle sectionTitle = TextStyle(
    fontSize: 18,
    fontWeight: FontWeight.w700,
    height: 1.25,
    color: AppColors.textPrimary,
  );

  /// One-line plain explanation under a section title.
  static const TextStyle sectionSubtitle = TextStyle(
    fontSize: 13,
    height: 1.4,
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
  const ColorScheme scheme = ColorScheme.light(
    primary: AppColors.accent,
    error: AppColors.danger,
  );
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.light,
    colorScheme: scheme,
    scaffoldBackgroundColor: AppColors.background,
    appBarTheme: const AppBarTheme(
      backgroundColor: AppColors.background,
      foregroundColor: AppColors.textPrimary,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        fontSize: 20,
        fontWeight: FontWeight.w800,
        color: AppColors.textPrimary,
      ),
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
      hintStyle: AppType.bodySecondary.copyWith(color: AppColors.textMuted),
      floatingLabelStyle: AppType.bodySecondary,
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
        borderSide: const BorderSide(color: AppColors.accent, width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadii.md),
        borderSide: const BorderSide(color: AppColors.danger),
      ),
      contentPadding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.lg,
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: AppColors.surface,
      selectedColor: AppColors.accent,
      checkmarkColor: AppColors.onAccent,
      side: const BorderSide(color: AppColors.border),
      labelStyle: AppType.body,
      secondaryLabelStyle: AppType.body.copyWith(color: AppColors.onAccent),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.pill),
      ),
    ),
    sliderTheme: const SliderThemeData(
      activeTrackColor: AppColors.accent,
      inactiveTrackColor: AppColors.border,
      thumbColor: AppColors.accent,
      overlayColor: AppColors.surfaceRaised,
      valueIndicatorColor: AppColors.accent,
      valueIndicatorTextStyle: TextStyle(
        color: AppColors.onAccent,
        fontWeight: FontWeight.w700,
      ),
      trackHeight: 6,
      thumbShape: RoundSliderThumbShape(enabledThumbRadius: 12),
      overlayShape: RoundSliderOverlayShape(overlayRadius: 22),
      tickMarkShape: RoundSliderTickMarkShape(tickMarkRadius: 2),
      activeTickMarkColor: AppColors.onAccent,
      inactiveTickMarkColor: AppColors.textMuted,
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith<Color>((
        Set<WidgetState> states,
      ) {
        return AppColors.surface;
      }),
      trackColor: WidgetStateProperty.resolveWith<Color>((
        Set<WidgetState> states,
      ) {
        return states.contains(WidgetState.selected)
            ? AppColors.accent
            : AppColors.border;
      }),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.xl),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: AppColors.accent,
      contentTextStyle: AppType.body.copyWith(color: AppColors.onAccent),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.md),
      ),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith<Color>((
        Set<WidgetState> states,
      ) {
        return states.contains(WidgetState.selected)
            ? AppColors.accent
            : AppColors.surface;
      }),
      checkColor: const WidgetStatePropertyAll<Color>(AppColors.onAccent),
      side: const BorderSide(color: AppColors.textMuted),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
    ),
  );
}
