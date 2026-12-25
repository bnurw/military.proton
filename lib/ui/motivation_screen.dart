/// Motivational page opened from the long-press app-icon
/// shortcuts (Nur): "Do not uninstall. This pain is temporary."
/// Flat white/black ledger style, no decoration.
library;

import 'package:flutter/material.dart';

import '../foundation/custom_icons.dart';
import '../foundation/tokens.dart';
import '../foundation/widgets.dart';

/// Stay-strong page: why not to uninstall, in plain English.
class MotivationScreen extends StatelessWidget {
  /// Creates the page.
  const MotivationScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const DetailPage(
      icon: CustomIconName.shield,
      title: 'Do not uninstall',
      subtitle: 'This pain is temporary.',
      children: <Widget>[
        _Line(
          'This app may help you.',
          'You signed this contract for your own good. '
              'The hard days are the point, not a mistake.',
        ),
        _Line(
          'Temporary pain, good result.',
          'What hurts you a little today can free you '
              'for the rest of your life. Stay until day 90.',
        ),
        _Line(
          'You are not trapped.',
          'Emergency calls always work. Your keys are still '
              'yours. One hard hour does not decide your life.',
        ),
      ],
    );
  }
}

class _Line extends StatelessWidget {
  const _Line(this.title, this.body);

  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.border, width: 0.7)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(title, style: AppType.sectionTitle),
          const SizedBox(height: AppSpacing.xs),
          Text(body, style: AppType.bodySecondary),
        ],
      ),
    );
  }
}
