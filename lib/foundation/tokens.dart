/// Single design foundation for the whole app: colors, spacing, radii,
/// and the type scale live here and nowhere else.
///
/// Screens must not hard-code colors or sizes; they compose these tokens
/// (directly or through the shared widgets in `widgets.dart`). Change a
/// token here and every screen changes with it.
///
/// Design language (owner direction 2026-12-24): white and black,
/// flat. White ground, hairline rules instead of shadows, black text
/// and actions, neutral grey only for secondary text and dividers.
/// Ledger/instrument feel: precise alignment, tabular numerals,
/// sentence-case labels. No gradients, no decoration; danger, success
/// and granted-blue appear only where they carry meaning.
library;

import 'package:flutter/material.dart';

/// Color tokens.
abstract final class AppColors {
  /// App background: near-white.
  static const Color background = Color(0xFFFFFFFF);

  /// Card / sheet surface: white.
  static const Color surface = Color(0xFFFFFFFF);

  /// Raised surface (inputs, selected chips, progress track).
  static const Color surfaceRaised = Color(0xFFF2F2F2);

  /// Hairline borders and dividers: light grey.
  static const Color border = Color(0xFFE4E4E4);

  /// Primary text: near-black.
  static const Color textPrimary = Color(0xFF000000);

  /// Secondary text: grey, readable on white.
  static const Color textSecondary = Color(0xFF4D4D4D);

  /// Muted/tertiary text.
  static const Color textMuted = Color(0xFF6B6B6B);

  /// The single accent: black (owner asked white/black). Used for
  /// primary actions, selected state, progress.
  static const Color accent = Color(0xFF000000);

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

  /// Soft pastel accents (Nur: light, sweet, brain-catching),
  /// own palette, dark text on top keeps readability.
  static const Color pastelBlue = Color(0xFFDCE9FF);
  static const Color pastelPink = Color(0xFFFFE3EC);
  static const Color pastelLavender = Color(0xFFE9E4FF);
  static const Color pastelMint = Color(0xFFDFF5E6);
  static const Color pastelPeach = Color(0xFFFFEBD9);
  static const Color pastelYellow = Color(0xFFFFF3C4);
  static const Color pastelSky = Color(0xFFD9F2FF);

  /// Section hues: distinct pastel per section, dark icon/text
  /// on top (contrast safe). One colour everywhere is not good
  /// (Nur): combination always better.
  static const List<Color> sectionHues = <Color>[
    pastelBlue,
    pastelPink,
    pastelMint,
    pastelLavender,
    pastelPeach,
    pastelYellow,
    pastelSky,
  ];

  static Color hueFor(String title) =>
      sectionHues[title.hashCode.abs() % sectionHues.length];
  static const Color success = Color(0xFF1E7A34);

  /// Light danger tint for error banners on white.
  static const Color dangerSurface = Color(0xFFFDECEA);

  /// Shadow color. Kept for the rare floating surface; the design
  /// is flat, so cards and banners use hairlines, not shadows.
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

/// Corner-radius tokens: tight and instrument-like. Radius grows
/// with the surface; only chips are pills (owner rule).
abstract final class AppRadii {
  /// Small controls and grid cells.
  static const double sm = 6;

  /// Inputs and buttons.
  static const double md = 10;

  /// Cards.
  static const double lg = 12;

  /// Sheets and dialogs.
  static const double xl = 16;

  /// Pill chips.
  static const double pill = 999;
}

/// Type scale. Large, calm, high contrast; no decorative fonts.
abstract final class AppType {
  /// Screen titles.
  static const TextStyle title = TextStyle(
    fontSize: 28,
    fontWeight: FontWeight.w700,
    height: 1.15,
    letterSpacing: -0.5,
    color: AppColors.textPrimary,
  );

  /// Section headers. Sentence case, semibold, no tracked-out
  /// capitals: the hairline above the section does the separating.
  static const TextStyle sectionHeader = TextStyle(
    fontSize: 15,
    fontWeight: FontWeight.w600,
    height: 1.3,
    color: AppColors.textPrimary,
  );

  /// Bold section title (numbered/icon headers, Nur: main headings
  /// must be bold and eye-catching).
  static const TextStyle sectionTitle = TextStyle(
    fontSize: 17,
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
    letterSpacing: -1,
    color: AppColors.textPrimary,
    fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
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
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: AppColors.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      // Selected tab sits in a soft pastel pill (Nur), black
      // symbol + label; unselected is grey.
      indicatorColor: AppColors.pastelBlue,
      indicatorShape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.pill),
      ),
      height: 68,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      labelTextStyle: WidgetStateProperty.resolveWith<TextStyle>((
        Set<WidgetState> states,
      ) {
        final bool selected = states.contains(WidgetState.selected);
        return AppType.caption.copyWith(
          fontSize: 12,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          color: selected ? AppColors.textPrimary : AppColors.textMuted,
        );
      }),
    ),
    dividerTheme: const DividerThemeData(
      color: AppColors.border,
      thickness: 0.7,
      space: 0.7,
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
        borderSide: const BorderSide(width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadii.md),
        borderSide: const BorderSide(color: AppColors.danger),
      ),
      contentPadding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: 14,
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: AppColors.surface,
      selectedColor: AppColors.selectedFill,
      // No tick in a chip, ever (owner rule): fill alone marks it.
      showCheckmark: false,
      checkmarkColor: AppColors.onAccent,
      side: const BorderSide(color: AppColors.border),
      labelStyle: AppType.body.copyWith(
        fontSize: 15,
        fontWeight: FontWeight.w600,
      ),
      secondaryLabelStyle: AppType.body.copyWith(
        fontSize: 15,
        fontWeight: FontWeight.w600,
        color: AppColors.onAccent,
      ),
      // 15px label + 12px vertical padding keeps chips >= 44 tall.
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.md,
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
      trackHeight: 4,
      thumbShape: RoundSliderThumbShape(enabledThumbRadius: 11),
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
