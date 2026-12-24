/// Shared reusable widgets — the single widget foundation.
///
/// Every screen composes these instead of building its own headers, rows,
/// buttons, fields, or pickers. Change a widget here and onboarding,
/// Today, Contract, and Blocker all change together. All styling comes
/// from `tokens.dart`; no screen hard-codes colors or sizes.
library;

import 'package:flutter/material.dart';

import '../domain/contract.dart';
import 'tokens.dart';

/// Uppercase section header with consistent spacing.
class SectionHeader extends StatelessWidget {
  /// Creates a section header.
  const SectionHeader(this.text, {super.key});

  /// Header text (rendered uppercase).
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(
        top: AppSpacing.xl,
        bottom: AppSpacing.md,
      ),
      child: Text(text.toUpperCase(), style: AppType.sectionHeader),
    );
  }
}

/// A bordered surface card grouping related rows.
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
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: AppColors.border),
      ),
      child: child,
    );
  }
}

/// One label/value rule row, used for contract rules, blocker status,
/// anchor rows, and review summaries everywhere.
class RuleRow extends StatelessWidget {
  /// Creates a rule row.
  const RuleRow({
    required this.label,
    required this.value,
    super.key,
    this.valueColor,
    this.trailing,
  });

  /// Left-hand label.
  final String label;

  /// Right-hand value text.
  final String value;

  /// Optional value color (defaults to primary text).
  final Color? valueColor;

  /// Optional trailing widget after the value (e.g. a status icon).
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(child: Text(label, style: AppType.bodySecondary)),
          const SizedBox(width: AppSpacing.lg),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: valueColor == null
                  ? AppType.body
                  : AppType.body.copyWith(color: valueColor),
            ),
          ),
          if (trailing != null) ...<Widget>[
            const SizedBox(width: AppSpacing.sm),
            trailing!,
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
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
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
  });

  /// Button label.
  final String label;

  /// Tap handler, or null when disabled.
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.textPrimary,
          side: const BorderSide(color: AppColors.border),
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.md),
          ),
        ),
        child: Text(
          label,
          style: AppType.body.copyWith(fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}

/// The one text field, with label, hint, and optional helper text.
class AppTextField extends StatelessWidget {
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

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: TextField(
        controller: controller,
        maxLines: maxLines,
        keyboardType: keyboardType,
        onChanged: onChanged,
        style: AppType.body,
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          helperText: helperText,
          helperStyle: AppType.caption,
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
    final int minute = normaliseMinute(minuteOfDay);
    final TimeOfDay? picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: minute ~/ 60, minute: minute % 60),
      builder: (BuildContext context, Widget? child) {
        return MediaQuery(
          data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
          child: child ?? const SizedBox.shrink(),
        );
      },
    );
    if (picked != null) {
      onChanged(picked.hour * 60 + picked.minute);
    }
  }

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => _pick(context),
      borderRadius: BorderRadius.circular(AppRadii.md),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
        child: Row(
          children: <Widget>[
            Expanded(child: Text(label, style: AppType.bodySecondary)),
            Text(formatMinute(minuteOfDay), style: AppType.time),
            const SizedBox(width: AppSpacing.sm),
            const Icon(
              Icons.schedule,
              size: AppSpacing.lg,
              color: AppColors.textMuted,
            ),
          ],
        ),
      ),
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
  });

  /// Row label.
  final String label;

  /// Optional explanation under the label.
  final String? subtitle;

  /// Current value.
  final bool value;

  /// Change callback; null disables the toggle (locked state).
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(label, style: AppType.body),
                if (subtitle != null)
                  Text(subtitle!, style: AppType.caption),
              ],
            ),
          ),
          Switch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}

/// A calm inline error / rejection banner. No animation, no drama.
class ErrorBanner extends StatelessWidget {
  /// Creates an error banner showing [message].
  const ErrorBanner(this.message, {super.key});

  /// Message text.
  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: AppColors.danger),
      ),
      child: Text(
        message,
        style: AppType.body.copyWith(color: AppColors.danger),
      ),
    );
  }
}

/// Shows a plain snackbar message using the shared theme.
void showAppMessage(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(message)),
  );
}
