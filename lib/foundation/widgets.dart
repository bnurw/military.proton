/// Shared reusable widgets — the single widget foundation.
///
/// Every screen composes these instead of building its own headers, rows,
/// buttons, fields, or pickers. Change a widget here and onboarding,
/// Today, Contract, and Blocker all change together. All styling comes
/// from `tokens.dart`; no screen hard-codes colors or sizes.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../domain/contract.dart';
import '../domain/progress.dart';
import 'custom_icons.dart';
import 'tokens.dart';

/// Section header. Plain form: sentence-case semibold label under a
/// hairline rule, ledger style. With [number]/[icon]/[subtitle]:
/// symbol first, then bold title and a one-line plain explanation,
/// so each section is obvious at a glance (Nur).
class SectionHeader extends StatelessWidget {
  /// Creates a section header.
  const SectionHeader(
    this.text, {
    super.key,
    this.number,
    this.icon,
    this.subtitle,
    this.locked = false,
  });

  /// Header text, sentence case as passed.
  final String text;

  /// Optional step number, shown as a tabular figure before the title.
  final int? number;

  /// Optional icon shown in a light rounded tile.
  final CustomIconName? icon;

  /// Optional one-line plain-English explanation.
  final String? subtitle;

  /// Shows a small lock symbol after the title (locks at signing).
  final bool locked;

  @override
  Widget build(BuildContext context) {
    if (number == null && icon == null && subtitle == null) {
      return Container(
        margin: const EdgeInsets.only(top: AppSpacing.xl),
        padding: const EdgeInsets.only(
          top: AppSpacing.lg,
          bottom: AppSpacing.sm,
        ),
        decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: AppColors.border, width: 0.7)),
        ),
        child: Text(text, style: AppType.sectionHeader),
      );
    }
    // Hairline above every section, symbol top-aligned with the
    // title: the eye can always tell where one section ends and
    // the next begins (Nur).
    return Container(
      margin: const EdgeInsets.only(top: AppSpacing.xl),
      padding: const EdgeInsets.only(top: AppSpacing.lg, bottom: AppSpacing.md),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: AppColors.border, width: 0.7)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (number != null) ...<Widget>[
            SizedBox(
              width: 28,
              child: Text(
                '$number.',
                style: AppType.sectionTitle.copyWith(
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
              ),
            ),
          ],
          if (icon != null) ...<Widget>[
            Tooltip(
              message: text,
              // Plain outline icon, no tile (Imishong Settings style).
              child: Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.hueFor(text),
                  shape: BoxShape.circle,
                ),
                child: CustomIcon(icon!, size: 22),
              ),
            ),
            const SizedBox(width: AppSpacing.md),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Flexible(child: Text(text, style: AppType.sectionTitle)),
                    if (locked) ...<Widget>[
                      const SizedBox(width: 6),
                      const CustomIcon(CustomIconName.lock, size: 17),
                    ],
                  ],
                ),
                if (subtitle != null) ...<Widget>[
                  const SizedBox(height: 2),
                  Text(subtitle!, style: AppType.sectionSubtitle),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// One settings list row (Imishong Tunes / Instagram style, Nur):
/// plain custom symbol at the left, title, small grey current-value
/// subtitle under it, chevron at the right, hairline divider below.
/// Tapping opens that section's own page; the list itself stays
/// clean — details live inside the page, never crammed here.
class SettingsRow extends StatelessWidget {
  /// Creates a settings row.
  const SettingsRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    super.key,
    this.locked = false,
    this.last = false,
    this.actionLabel = 'Open',
  });

  /// Section symbol, plain outline, no tile.
  final CustomIconName icon;

  /// Row title.
  final String title;

  /// Short current-value summary, grey, one line.
  final String subtitle;

  /// Opens the section page.
  final VoidCallback onTap;

  /// Shows a small lock symbol after the title.
  final bool locked;

  /// Last row: no hairline divider under it.
  final bool last;

  /// The tap action in words, drawn before the chevron so nobody
  /// has to guess that the row opens something (Nur): Open, Start,
  /// View, Manage.
  final String actionLabel;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 14),
          decoration: BoxDecoration(
            border: last
                ? null
                : const Border(
                    bottom: BorderSide(color: AppColors.border, width: 0.7),
                  ),
          ),
          child: Row(
            children: <Widget>[
              Tooltip(
                message: title,
                child: Container(
                  width: 40,
                  height: 40,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: AppColors.hueFor(title),
                    shape: BoxShape.circle,
                  ),
                  child: CustomIcon(icon, size: 22),
                ),
              ),
              const SizedBox(width: AppSpacing.lg),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Flexible(
                          child: Text(
                            title,
                            style: AppType.body.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (locked) ...<Widget>[
                          const SizedBox(width: 6),
                          const CustomIcon(CustomIconName.lock, size: 16),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.bodySecondary.copyWith(
                        fontSize: 13,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Text(
                actionLabel,
                style: AppType.bodySecondary.copyWith(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 2),
              const CustomIcon(
                CustomIconName.chevronRight,
                size: 18,
                color: AppColors.textMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One section's own page (page inside page, Nur): back-arrow
/// circle, symbol + title + grey subtitle header, then the full
/// details in a flat scrolling list. The list page stays clean;
/// everything detailed lives inside here.
class DetailPage extends StatelessWidget {
  /// Creates a detail page.
  const DetailPage({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.children,
    super.key,
  });

  /// Section symbol, plain outline, no tile.
  final CustomIconName icon;

  /// Page title.
  final String title;

  /// One-line plain explanation under the title.
  final String subtitle;

  /// Full details, flat rows with hairlines.
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.md,
                AppSpacing.xl,
                AppSpacing.sm,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  // Back in words, not a bare arrow circle (Nur).
                  Material(
                    color: AppColors.surface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppRadii.pill),
                      side: const BorderSide(color: AppColors.border),
                    ),
                    child: InkWell(
                      onTap: () => Navigator.of(context).pop(),
                      borderRadius: BorderRadius.circular(AppRadii.pill),
                      child: const SizedBox(
                        height: 44,
                        child: Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: AppSpacing.md,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              CustomIcon(CustomIconName.arrowLeft, size: 18),
                              SizedBox(width: 4),
                              Text(
                                'Back',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Tooltip(
                      message: title,
                      child: CustomIcon(icon, size: 24),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(title, style: AppType.sectionTitle),
                          const SizedBox(height: 2),
                          Text(subtitle, style: AppType.sectionSubtitle),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: AppSpacing.xl),
              child: Divider(
                height: 0.7,
                thickness: 0.7,
                color: AppColors.border,
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.xl,
                  AppSpacing.sm,
                  AppSpacing.xl,
                  AppSpacing.huge,
                ),
                children: children,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A flat bordered surface grouping related rows. Hairline only,
/// no shadow: separation comes from the rule, not elevation.
class AppCard extends StatelessWidget {
  /// Creates a card around [child].
  const AppCard({required this.child, super.key, this.padding});

  /// Card content.
  final Widget child;

  /// Inner padding; defaults to [AppSpacing.lg].
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding ?? const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadii.lg),
        border: Border.all(color: AppColors.border),
      ),
      child: child,
    );
  }
}

/// One label/value rule row, used for contract rules, blocker status,
/// anchor rows, and review summaries everywhere.
///
/// Label sits small on top-left, value below it full-width and
/// left-aligned (Nur: a right-aligned narrow value column left half
/// the card empty and broke long text mid-word). A hairline divider
/// separates rows.
class RuleRow extends StatelessWidget {
  /// Creates a rule row.
  const RuleRow({
    required this.label,
    required this.value,
    super.key,
    this.valueColor,
    this.trailing,
    this.note,
  });

  /// Small label above the value.
  final String label;

  /// Value text, full width below the label.
  final String value;

  /// Optional value color (defaults to primary text).
  final Color? valueColor;

  /// Optional trailing widget beside the value (e.g. a status icon).
  final Widget? trailing;

  /// Optional grey explanation under the value: what this rule
  /// does, in plain words (Nur).
  final String? note;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.border, width: 0.7)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label,
            style: AppType.bodySecondary.copyWith(
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 2),
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  value,
                  style: AppType.body.copyWith(
                    fontWeight: FontWeight.w600,
                    color: valueColor,
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
              ),
              if (trailing != null) ...<Widget>[
                const SizedBox(width: AppSpacing.sm),
                trailing!,
              ],
            ],
          ),
          if (note != null) ...<Widget>[
            const SizedBox(height: 2),
            Text(
              note!,
              style: AppType.bodySecondary.copyWith(fontSize: 13, height: 1.4),
            ),
          ],
        ],
      ),
    );
  }
}

/// The one primary action button.
class PrimaryButton extends StatelessWidget {
  /// Creates a primary button. A null [onPressed] disables it.
  const PrimaryButton({
    required this.label,
    required this.onPressed,
    super.key,
    this.busy = false,
  });

  /// Button label.
  final String label;

  /// Tap handler, or null when disabled.
  final VoidCallback? onPressed;

  /// Shows a small progress indicator instead of the label.
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: FilledButton(
        onPressed: busy ? null : onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.accent,
          foregroundColor: AppColors.onAccent,
          disabledBackgroundColor: AppColors.surfaceRaised,
          disabledForegroundColor: AppColors.textMuted,
          minimumSize: const Size.fromHeight(52),
          padding: const EdgeInsets.symmetric(vertical: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.md),
          ),
        ),
        child: busy
            ? const SizedBox(
                width: AppSpacing.lg,
                height: AppSpacing.lg,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: AppColors.onAccent,
                ),
              )
            : Text(label, style: AppType.button),
      ),
    );
  }
}

/// The one secondary (outline) button.
class SecondaryButton extends StatelessWidget {
  /// Creates a secondary button.
  const SecondaryButton({
    required this.label,
    required this.onPressed,
    super.key,
    this.busy = false,
  });

  /// Button label.
  final String label;

  /// Tap handler, or null when disabled.
  final VoidCallback? onPressed;

  /// Shows a spinning progress indicator beside the label and
  /// disables the button while work is running.
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton(
        onPressed: busy ? null : onPressed,
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.textPrimary,
          backgroundColor: AppColors.surface,
          side: const BorderSide(color: AppColors.border),
          minimumSize: const Size.fromHeight(52),
          padding: const EdgeInsets.symmetric(vertical: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.md),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (busy) ...<Widget>[
              const SizedBox(
                width: AppSpacing.lg,
                height: AppSpacing.lg,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: AppSpacing.md),
            ],
            Text(
              label,
              style: AppType.body.copyWith(fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
  }
}

/// The one text field, with label, hint, and optional helper text.
class AppTextField extends StatefulWidget {
  /// Creates a text field bound to [controller].
  const AppTextField({
    required this.controller,
    required this.label,
    super.key,
    this.hint,
    this.helperText,
    this.maxLines = 1,
    this.keyboardType,
    this.onChanged,
    this.obscureText = false,
    this.maxLength,
  });

  /// Text controller owned by the caller.
  final TextEditingController controller;

  /// Field label.
  final String label;

  /// Placeholder hint.
  final String? hint;

  /// Helper text under the field.
  final String? helperText;

  /// Maximum visible lines.
  final int maxLines;

  /// Keyboard type.
  final TextInputType? keyboardType;

  /// Change callback.
  final ValueChanged<String>? onChanged;

  /// Whether to obscure input (passwords).
  final bool obscureText;

  /// Hard character limit, enforced while typing/pasting. The
  /// counter stays hidden.
  final int? maxLength;

  @override
  State<AppTextField> createState() => _AppTextFieldState();
}

class _AppTextFieldState extends State<AppTextField> {
  final FocusNode _focusNode = FocusNode();
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(() {
      if (mounted && _focused != _focusNode.hasFocus) {
        setState(() => _focused = _focusNode.hasFocus);
      }
    });
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Compact at rest (Nur); while writing, multi-line fields grow
    // a little so 2-3 lines stay visible. Inner text is smaller.
    final bool multiLine = widget.maxLines > 1;
    final int minLines = multiLine ? (_focused ? 3 : 1) : 1;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: AnimatedSize(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeInOut,
        alignment: Alignment.topCenter,
        child: TextField(
          controller: widget.controller,
          focusNode: _focusNode,
          minLines: minLines,
          maxLines: widget.maxLines,
          keyboardType: widget.keyboardType,
          obscureText: widget.obscureText,
          maxLength: widget.maxLength,
          onChanged: widget.onChanged,
          style: AppType.body.copyWith(fontSize: 15, height: 1.35),
          decoration: InputDecoration(
            labelText: widget.label,
            hintText: widget.hint,
            hintStyle: AppType.bodySecondary.copyWith(fontSize: 15),
            helperText: widget.helperText,
            helperMaxLines: 2,
            helperStyle: AppType.caption,
            counterText: '',
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 13,
            ),
          ),
        ),
      ),
    );
  }
}

/// A tappable row showing a time (minute of day) that opens the system
/// time picker. Used for notification windows and deep-work starts in
/// onboarding, and anywhere else a minute-of-day is chosen.
class TimePickerRow extends StatelessWidget {
  /// Creates a time picker row.
  const TimePickerRow({
    required this.label,
    required this.minuteOfDay,
    required this.onChanged,
    super.key,
  });

  /// Row label, e.g. "Block from".
  final String label;

  /// Current value, minutes of day.
  final int minuteOfDay;

  /// Called with the newly picked minute of day.
  final ValueChanged<int> onChanged;

  Future<void> _pick(BuildContext context) async {
    final int? picked = await showDialog<int>(
      context: context,
      builder: (BuildContext context) =>
          _CompactTimeDialog(initialMinute: normaliseMinute(minuteOfDay)),
    );
    if (picked != null) {
      onChanged(picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => _pick(context),
      borderRadius: BorderRadius.circular(AppRadii.md),
      child: Container(
        constraints: const BoxConstraints(minHeight: 56),
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(label, style: AppType.body),
                  const Text(
                    'Tap the time to change it',
                    style: AppType.caption,
                  ),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: 10,
              ),
              decoration: BoxDecoration(
                color: AppColors.surfaceRaised,
                borderRadius: BorderRadius.circular(AppRadii.md),
                border: Border.all(color: AppColors.border),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  const CustomIcon(CustomIconName.clock, size: 18),
                  const SizedBox(width: AppSpacing.sm),
                  Text(formatMinute12(minuteOfDay), style: AppType.time),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// formatMinute12 / formatDurationMinutes live in domain/contract.dart
// (single source of truth for user-facing time text).

/// Small time picker (Nur): no giant dial, no "Select time" header,
/// no huge numbers. Three short wheels — hour, minute, AM/PM — with
/// a modest preview and Cancel / Set. Hour first, then minute
/// in the same place.
class _CompactTimeDialog extends StatefulWidget {
  const _CompactTimeDialog({required this.initialMinute});

  final int initialMinute;

  @override
  State<_CompactTimeDialog> createState() => _CompactTimeDialogState();
}

class _CompactTimeDialogState extends State<_CompactTimeDialog> {
  late int _hour12;
  late int _minute;
  late bool _pm;

  /// Two steps in the same small box (Nur): hour first, then minute
  /// replaces it in the same place.
  bool _pickingMinute = false;

  @override
  void initState() {
    super.initState();
    final int hour24 = widget.initialMinute ~/ 60;
    _hour12 = hour24 % 12 == 0 ? 12 : hour24 % 12;
    _minute = widget.initialMinute % 60;
    _pm = hour24 >= 12;
  }

  int get _minuteOfDay {
    final int hour24 = (_hour12 % 12) + (_pm ? 12 : 0);
    return hour24 * 60 + _minute;
  }

  /// Round clock face (Nur): numbers around a circle, tap one.
  /// Hour first, then minute on the same face.
  Widget _clockFace() {
    const double size = 248;
    const double radius = 94;
    final List<int> values = _pickingMinute
        ? <int>[for (int m = 0; m < 60; m += 5) m]
        : <int>[12, for (int h = 1; h <= 11; h++) h];
    final int selectedValue = _pickingMinute ? _minute : _hour12;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: AppColors.surfaceRaised,
        shape: BoxShape.circle,
        border: Border.all(color: AppColors.border),
      ),
      child: Stack(
        alignment: Alignment.center,
        children: <Widget>[
          Container(
            width: 8,
            height: 8,
            decoration: const BoxDecoration(
              color: AppColors.accent,
              shape: BoxShape.circle,
            ),
          ),
          for (int i = 0; i < values.length; i++)
            Transform.translate(
              offset: Offset(
                radius *
                    math.cos((i / values.length) * 2 * math.pi - math.pi / 2),
                radius *
                    math.sin((i / values.length) * 2 * math.pi - math.pi / 2),
              ),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: () {
                  setState(() {
                    if (_pickingMinute) {
                      _minute = values[i];
                    } else {
                      _hour12 = values[i];
                      _pickingMinute = true;
                    }
                  });
                },
                child: Container(
                  width: 44,
                  height: 44,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: selectedValue == values[i]
                        ? AppColors.selectedFill
                        : Colors.transparent,
                    shape: BoxShape.circle,
                  ),
                  child: Text(
                    _pickingMinute
                        ? values[i].toString().padLeft(2, '0')
                        : '${values[i]}',
                    style: AppType.body.copyWith(
                      fontWeight: FontWeight.w600,
                      fontFeatures: const <FontFeature>[
                        FontFeature.tabularFigures(),
                      ],
                      color: selectedValue == values[i]
                          ? AppColors.onAccent
                          : AppColors.textPrimary,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      contentPadding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(formatMinute12(_minuteOfDay), style: AppType.title),
          const SizedBox(height: AppSpacing.xs),
          Text(_pickingMinute ? 'Minute' : 'Hour', style: AppType.caption),
          const SizedBox(height: AppSpacing.md),
          _clockFace(),
          if (!_pickingMinute) ...<Widget>[
            const SizedBox(height: AppSpacing.md),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                for (final bool pm in <bool>[false, true])
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: ChoiceChip(
                      label: Text(pm ? 'PM' : 'AM'),
                      selected: _pm == pm,
                      showCheckmark: false,
                      onSelected: (_) => setState(() => _pm = pm),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
      actions: <Widget>[
        if (_pickingMinute)
          TextButton(
            onPressed: () => setState(() => _pickingMinute = false),
            child: const Text('Back'),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_minuteOfDay),
          child: const Text('Set'),
        ),
      ],
    );
  }
}

/// A start/end pair of [TimePickerRow]s editing one [BlockWindow].
/// The one window-picker used by onboarding and tightening flows.
class WindowPickerRow extends StatelessWidget {
  /// Creates a window picker for [window].
  const WindowPickerRow({
    required this.window,
    required this.onChanged,
    super.key,
    this.startLabel = 'Block from',
    this.endLabel = 'Block until',
  });

  /// Current window value.
  final BlockWindow window;

  /// Called with the edited window.
  final ValueChanged<BlockWindow> onChanged;

  /// Label for the start picker.
  final String startLabel;

  /// Label for the end picker.
  final String endLabel;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        TimePickerRow(
          label: startLabel,
          minuteOfDay: window.startMinute,
          onChanged: (int minute) {
            onChanged(
              BlockWindow(
                startMinute: minute,
                endMinute: window.endMinute,
                label: window.label,
              ),
            );
          },
        ),
        TimePickerRow(
          label: endLabel,
          minuteOfDay: window.endMinute,
          onChanged: (int minute) {
            onChanged(
              BlockWindow(
                startMinute: window.startMinute,
                endMinute: minute,
                label: window.label,
              ),
            );
          },
        ),
        Text(blockWindowLabel(window), style: AppType.caption),
      ],
    );
  }
}

/// A labelled on/off row built on the shared switch theme.
class ToggleRow extends StatelessWidget {
  /// Creates a toggle row.
  const ToggleRow({
    required this.label,
    required this.value,
    required this.onChanged,
    super.key,
    this.subtitle,
    this.icon,
    this.offIcon,
  });

  /// Row label.
  final String label;

  /// Optional explanation under the label.
  final String? subtitle;

  /// Symbol shown plain at the left when on (Nur: symbol first, so
  /// people understand without reading). Black when on, grey when off.
  final CustomIconName? icon;

  /// Symbol when off, e.g. open lock. Defaults to [icon].
  final CustomIconName? offIcon;

  /// Current value.
  final bool value;

  /// Change callback; null disables the toggle (locked state).
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    // Whole row toggles, not just the switch: one 56px target.
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onChanged == null ? null : () => onChanged!(!value),
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
          decoration: const BoxDecoration(
            border: Border(
              bottom: BorderSide(color: AppColors.border, width: 0.7),
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              if (icon != null) ...<Widget>[
                Tooltip(
                  message: label,
                  // Plain outline icon, no tile (Imishong Settings
                  // style): black when on, grey when off.
                  child: Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: CustomIcon(
                      value ? icon! : (offIcon ?? icon!),
                      size: 24,
                      color: value
                          ? AppColors.textPrimary
                          : AppColors.textSecondary,
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.lg),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      label,
                      style: AppType.body.copyWith(fontWeight: FontWeight.w600),
                    ),
                    if (subtitle != null) ...<Widget>[
                      const SizedBox(height: 2),
                      Text(
                        subtitle!,
                        style: AppType.bodySecondary.copyWith(
                          fontSize: 13,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Switch(value: value, onChanged: onChanged),
            ],
          ),
        ),
      ),
    );
  }
}

/// Fixed-position selectable chips in an equal-width grid.
///
/// Nur's rule: tapping a chip must never move the other chips. No
/// checkmark appears, cell width/height never change — selected is
/// black fill + white text, unselected is white + border. Used for
/// faith, calculation method, social presets, and strictness.
class FixedSelectGrid extends StatelessWidget {
  /// Creates a fixed chip grid.
  const FixedSelectGrid({
    required this.labels,
    required this.selected,
    required this.onTap,
    super.key,
    this.columns = 2,
  });

  /// Chip labels, in display order.
  final List<String> labels;

  /// Selected flag per label (same length as [labels]).
  final List<bool> selected;

  /// Called with the tapped chip index.
  final ValueChanged<int> onTap;

  /// Equal-width columns.
  final int columns;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        const double gap = AppSpacing.sm;
        final double cellWidth =
            (constraints.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: <Widget>[
            for (int i = 0; i < labels.length; i++)
              SizedBox(
                width: cellWidth,
                height: 48,
                child: Semantics(
                  button: true,
                  selected: selected[i],
                  label: labels[i],
                  child: Material(
                    color: selected[i]
                        ? AppColors.selectedFill
                        : AppColors.surface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppRadii.pill),
                      side: BorderSide(
                        color: selected[i]
                            ? AppColors.selectedFill
                            : AppColors.border,
                        width: 1.5,
                      ),
                    ),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(AppRadii.pill),
                      onTap: () => onTap(i),
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.sm,
                          ),
                          child: Text(
                            labels[i],
                            maxLines: 1,
                            textAlign: TextAlign.center,
                            overflow: TextOverflow.ellipsis,
                            style: AppType.body.copyWith(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: selected[i]
                                  ? AppColors.onAccent
                                  : AppColors.textPrimary,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// The add button: plus symbol AND the action in words, full
/// width, so nobody has to guess what a bare plus adds (Nur).
/// Outline, not black fill: adding is a secondary action beside
/// the screen's main button.
class PlusAddButton extends StatelessWidget {
  /// Creates a round plus button. Null [onPressed] disables it.
  const PlusAddButton({
    required this.label,
    required this.onPressed,
    super.key,
  });

  /// Action in words, drawn beside the plus, e.g. "Add custom app".
  final String label;

  /// Tap handler, or null when disabled.
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final bool enabled = onPressed != null;
    final Color foreground = enabled
        ? AppColors.textPrimary
        : AppColors.textMuted;
    return Semantics(
      button: true,
      label: label,
      enabled: enabled,
      child: Material(
        color: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.md),
          side: BorderSide(
            color: enabled ? AppColors.textPrimary : AppColors.border,
            width: 1.5,
          ),
        ),
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(AppRadii.md),
          child: SizedBox(
            width: double.infinity,
            height: 52,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                CustomIcon(CustomIconName.plus, size: 20, color: foreground),
                const SizedBox(width: AppSpacing.sm),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.body.copyWith(
                      fontWeight: FontWeight.w700,
                      color: foreground,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Slider with a big clear value, so it is obvious what the bar controls and what the current value is.
class ValueSliderRow extends StatelessWidget {
  /// Creates a value slider row.
  const ValueSliderRow({
    required this.label,
    required this.valueText,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.step,
    required this.onChanged,
    super.key,
    this.subtitle,
  });

  /// What this slider controls.
  final String label;

  /// Optional plain-language explanation under the label.
  final String? subtitle;

  /// Big current value, e.g. "30 min".
  final String valueText;

  /// Current value.
  final double value;

  /// Minimum value.
  final double min;

  /// Maximum value.
  final double max;

  /// Slider divisions (snap points).
  final int divisions;

  /// Amount one - / + tap moves the value.
  final double step;

  /// Change callback with the new value.
  final ValueChanged<double> onChanged;

  void _move(double delta) {
    final double next = (value + delta).clamp(min, max).toDouble();
    if (next != value) {
      onChanged(next);
    }
  }

  Widget _stepButton(bool isPlus, double delta, bool enabled) {
    final Color color = enabled ? AppColors.textPrimary : AppColors.textMuted;
    return IconButton(
      onPressed: enabled ? () => _move(delta) : null,
      tooltip: isPlus ? 'Increase' : 'Decrease',
      icon: isPlus
          ? CustomIcon(CustomIconName.plus, size: 20, color: color)
          : Container(width: 16, height: 2, color: color),
      style: IconButton.styleFrom(
        backgroundColor: AppColors.surface,
        side: const BorderSide(color: AppColors.border),
        shape: const CircleBorder(),
        minimumSize: const Size(44, 44),
        padding: EdgeInsets.zero,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    label,
                    style: AppType.body.copyWith(fontWeight: FontWeight.w600),
                  ),
                  if (subtitle != null) ...<Widget>[
                    const SizedBox(height: 2),
                    Text(subtitle!, style: AppType.caption),
                  ],
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Text(valueText, style: AppType.time.copyWith(fontSize: 22)),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        Row(
          children: <Widget>[
            _stepButton(false, -step, value > min),
            Expanded(
              child: Slider(
                value: value.clamp(min, max).toDouble(),
                min: min,
                max: max,
                divisions: divisions,
                label: valueText,
                onChanged: onChanged,
              ),
            ),
            _stepButton(true, step, value < max),
          ],
        ),
      ],
    );
  }
}

/// A calm inline error / rejection banner. No animation, no drama.
class ErrorBanner extends StatelessWidget {
  /// Creates a flat error banner. No shadow, no pill.
  const ErrorBanner(this.message, {super.key});

  /// Message text.
  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.md,
      ),
      decoration: BoxDecoration(
        color: AppColors.selectedFill,
        borderRadius: BorderRadius.circular(AppRadii.md),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const Icon(Icons.error_outline, size: 18, color: Color(0xFFFF8A80)),
          const SizedBox(width: AppSpacing.sm),
          Flexible(
            child: Text(
              message,
              style: const TextStyle(
                color: AppColors.onAccent,
                fontSize: 14,
                height: 1.35,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Shows a plain snackbar message using the shared theme.
void showAppMessage(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}

/// A calm cap meter: label, used/cap text, and a thin progress bar.
/// Over-cap renders in danger color; there is no animation.
class CapMeter extends StatelessWidget {
  /// Creates a cap meter.
  const CapMeter({
    required this.label,
    required this.usedMinutes,
    required this.capMinutes,
    super.key,
    this.note,
  });

  /// Meter label, e.g. "Gaming today".
  final String label;

  /// Minutes used.
  final int usedMinutes;

  /// Cap in minutes; 0 means fully blocked.
  final int capMinutes;

  /// Optional grey explanation under the bar.
  final String? note;

  @override
  Widget build(BuildContext context) {
    final bool overCap = capMinutes <= 0
        ? usedMinutes > 0
        : usedMinutes >= capMinutes;
    // Smooth count-up + bar fill when data arrives (Nur): no sudden jump.
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: usedMinutes.toDouble()),
      duration: const Duration(milliseconds: 900),
      curve: Curves.easeOutCubic,
      builder: (BuildContext context, double animated, Widget? child) {
        final int shown = animated.round();
        final double fraction = capMinutes <= 0
            ? (animated > 0 ? 1 : 0)
            : (animated / capMinutes).clamp(0, 1).toDouble();
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      label,
                      style: AppType.body.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                  Text(
                    capMinutes <= 0
                        ? '${formatDurationMinutes(shown)}, blocked'
                        : '${formatDurationMinutes(shown)} / '
                              '${formatDurationMinutes(capMinutes)}',
                    style: AppType.body.copyWith(
                      fontSize: 14,
                      color: overCap ? AppColors.danger : AppColors.textPrimary,
                      fontWeight: FontWeight.w600,
                      fontFeatures: const <FontFeature>[
                        FontFeature.tabularFigures(),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(
                  value: fraction,
                  minHeight: 4,
                  backgroundColor: AppColors.surfaceRaised,
                  color: overCap ? AppColors.danger : AppColors.accent,
                ),
              ),
              if (note != null) ...<Widget>[
                const SizedBox(height: AppSpacing.xs),
                Text(
                  note!,
                  style: AppType.bodySecondary.copyWith(fontSize: 13),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

/// One cell of the 90-day progress matrix. Completed is solid success,
/// missed is danger outline, today is accent, future is muted border.
/// No icons, no confetti — the record speaks plainly.
class ProgressGridCell extends StatelessWidget {
  /// Creates a progress cell for [cell].
  const ProgressGridCell({required this.cell, super.key});

  /// The day this cell represents.
  final ProgressCell cell;

  @override
  Widget build(BuildContext context) {
    final (
      Color background,
      Color foreground,
      Color border,
    ) = switch (cell.state) {
      // Nur's three shades: dark = completed, white = missed
      // (nothing filled), light grey = future. Today is blue.
      ProgressCellState.completed => (
        AppColors.accent,
        AppColors.onAccent,
        AppColors.accent,
      ),
      ProgressCellState.missed => (
        AppColors.surface,
        AppColors.danger,
        AppColors.danger,
      ),
      ProgressCellState.today => (
        AppColors.acceptedBlue,
        AppColors.onAccent,
        AppColors.acceptedBlue,
      ),
      ProgressCellState.lockedFuture => (
        AppColors.surfaceRaised,
        AppColors.textMuted,
        AppColors.border,
      ),
    };
    return Container(
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(AppRadii.sm),
        border: Border.all(color: border),
      ),
      child: Text(
        '${cell.dayNumber}',
        style: AppType.caption.copyWith(
          color: foreground,
          fontWeight: FontWeight.w700,
          fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

/// Phase progress bar (Phase 1–3, 30 days each) with honest counts.
class PhaseProgressBar extends StatelessWidget {
  /// Creates a phase progress bar.
  const PhaseProgressBar({required this.progress, super.key});

  /// Phase progress to render.
  final PhaseProgress progress;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  'Phase ${progress.phase} '
                  '(days ${(progress.phase - 1) * 30 + 1}–'
                  '${progress.phase * 30})',
                  style: AppType.bodySecondary,
                ),
              ),
              Text(
                '${progress.completedDays} / 30 completed',
                style: AppType.body.copyWith(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          LinearProgressIndicator(
            value: progress.fraction.clamp(0, 1).toDouble(),
            minHeight: 4,
            backgroundColor: AppColors.surfaceRaised,
            color: AppColors.accent,
          ),
        ],
      ),
    );
  }
}

/// Large calm countdown text (`HH:MM:SS`) for the next anchor / active
/// deep-work block. The caller ticks; this only formats.
class CountdownText extends StatelessWidget {
  /// Creates a countdown for [remaining].
  const CountdownText({required this.remaining, super.key, this.label});

  /// Time remaining (negative clamps to zero).
  final Duration remaining;

  /// Optional caption under the numerals.
  final String? label;

  @override
  Widget build(BuildContext context) {
    final Duration value = remaining.isNegative ? Duration.zero : remaining;
    final String hours = value.inHours.toString().padLeft(2, '0');
    final String minutes = (value.inMinutes % 60).toString().padLeft(2, '0');
    final String seconds = (value.inSeconds % 60).toString().padLeft(2, '0');
    // Label first, then the big value: the eye reads what the
    // number means before the number itself (Nur).
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (label != null) ...<Widget>[
          Text(
            label!,
            style: AppType.bodySecondary.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 2),
        ],
        Text('$hours:$minutes:$seconds', style: AppType.numeral),
      ],
    );
  }
}
