/// Scroll plan UI (Nur): animated hero, plan cards, stats row.
/// Layout ideas from reference screenshots, own white/black
/// style, no copied brand or colours. Reduced motion respected.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../data/contract_store.dart';
import '../domain/contract.dart';
import '../foundation/custom_icons.dart';
import '../foundation/tokens.dart';

/// "Block the scroll. Keep the app." with animated rings:
/// a barred short-video circle and an allowed video/chat circle,
/// pulsing rings moving between them. Still when reduced motion.
class AnimatedScrollHero extends StatefulWidget {
  const AnimatedScrollHero({super.key});

  @override
  State<AnimatedScrollHero> createState() => _AnimatedScrollHeroState();
}

class _AnimatedScrollHeroState extends State<AnimatedScrollHero>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 3),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.stop();
      _controller.value = 0.5;
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Widget _circle({
    required double t,
    required bool blocked,
    required String label,
    required CustomIconName icon,
  }) {
    final double pulse = 1 + 0.08 * math.sin(t * math.pi * 2);
    final Color color = blocked ? AppColors.danger : AppColors.acceptedBlue;
    return Column(
      children: <Widget>[
        SizedBox(
          width: 96,
          height: 96,
          child: Stack(
            alignment: Alignment.center,
            children: <Widget>[
              Transform.scale(
                scale: pulse,
                child: Container(
                  width: 88,
                  height: 88,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: color.withValues(alpha: 0.35),
                      width: 2,
                    ),
                  ),
                ),
              ),
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: blocked ? AppColors.pastelPink : AppColors.pastelMint,
                  border: Border.all(color: color, width: 2),
                ),
                child: Stack(
                  alignment: Alignment.center,
                  children: <Widget>[
                    CustomIcon(icon, size: 28, color: AppColors.textPrimary),
                    if (blocked)
                      Transform.rotate(
                        angle: -0.7,
                        child: Container(
                          width: 52,
                          height: 3,
                          color: AppColors.danger,
                        ),
                      ),
                  ],
                ),
              ),
              Positioned(
                bottom: 0,
                child: CircleAvatar(
                  radius: 11,
                  backgroundColor: color,
                  child: Icon(
                    blocked ? Icons.close : Icons.check,
                    size: 14,
                    color: AppColors.onAccent,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(label, style: AppType.bodySecondary),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label:
          'Block the scroll. Keep the app. Shorts and Reels '
          'blocked, long video and chats allowed.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Text(
            'Block the scroll.\nKeep the app.',
            style: TextStyle(
              fontSize: 30,
              height: 1.15,
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          AnimatedBuilder(
            animation: _controller,
            builder: (BuildContext context, Widget? child) {
              final double t = _controller.value;
              return Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: <Widget>[
                  _circle(
                    t: t,
                    blocked: true,
                    label: 'Shorts',
                    icon: CustomIconName.eye,
                  ),
                  _circle(
                    t: t + 0.5,
                    blocked: false,
                    label: 'Videos',
                    icon: CustomIconName.timer,
                  ),
                  _circle(
                    t: t,
                    blocked: true,
                    label: 'Reels',
                    icon: CustomIconName.eye,
                  ),
                  _circle(
                    t: t + 0.5,
                    blocked: false,
                    label: 'Chats',
                    icon: CustomIconName.phone,
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

/// Three plan cards in a row, animated selection. Plans below
/// [minRank] are shown locked (tighten-only after signing).
class ScrollPlanCards extends StatelessWidget {
  const ScrollPlanCards({
    required this.selected,
    required this.onTap,
    super.key,
    this.minRank = 0,
  });

  final ScrollPlan selected;
  final ValueChanged<ScrollPlan> onTap;
  final int minRank;

  @override
  Widget build(BuildContext context) {
    final bool reduced = MediaQuery.disableAnimationsOf(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        for (final ScrollPlan plan in ScrollPlan.values) ...<Widget>[
          if (plan != ScrollPlan.values.first)
            const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: _PlanCard(
              plan: plan,
              selected: plan == selected,
              locked: plan.rank < minRank,
              reduced: reduced,
              onTap: plan.rank < minRank ? null : () => onTap(plan),
            ),
          ),
        ],
      ],
    );
  }
}

Color _pastel(ScrollPlan plan) => switch (plan) {
  ScrollPlan.curious => AppColors.pastelBlue,
  ScrollPlan.oneReel => AppColors.pastelLavender,
  ScrollPlan.blockAll => AppColors.pastelPink,
};

class _PlanCard extends StatelessWidget {
  const _PlanCard({
    required this.plan,
    required this.selected,
    required this.locked,
    required this.reduced,
    required this.onTap,
  });

  final ScrollPlan plan;
  final bool selected;
  final bool locked;
  final bool reduced;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final CustomIconName icon = switch (plan) {
      ScrollPlan.curious => CustomIconName.eye,
      ScrollPlan.oneReel => CustomIconName.timer,
      ScrollPlan.blockAll => CustomIconName.lock,
    };
    return Semantics(
      button: true,
      selected: selected,
      label:
          '${plan.label}. ${plan.description}'
          '${locked ? ' Locked, plan only gets stricter.' : ''}',
      child: AnimatedScale(
        scale: selected && !reduced ? 1.04 : 1,
        duration: reduced ? Duration.zero : const Duration(milliseconds: 220),
        curve: Curves.easeOut,
        child: AnimatedContainer(
          duration: reduced ? Duration.zero : const Duration(milliseconds: 220),
          constraints: const BoxConstraints(minHeight: 132),
          decoration: BoxDecoration(
            color: selected ? _pastel(plan) : AppColors.surface,
            borderRadius: BorderRadius.circular(AppRadii.md),
            border: Border.all(
              color: selected ? AppColors.textPrimary : AppColors.border,
              width: selected ? 2 : 1,
            ),
          ),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(AppRadii.md),
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    CustomIcon(
                      locked ? CustomIconName.lock : icon,
                      size: 26,
                      color: locked
                          ? AppColors.textMuted
                          : AppColors.textPrimary,
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    Text(
                      plan.label,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      plan.description,
                      style: const TextStyle(
                        fontSize: 12,
                        height: 1.35,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Sessions / Blocked / Scroll time, count-up animated.
class ScrollStatsRow extends StatelessWidget {
  const ScrollStatsRow({required this.stats, super.key});

  final ScrollStats? stats;

  @override
  Widget build(BuildContext context) {
    final bool reduced = MediaQuery.disableAnimationsOf(context);
    final ScrollStats s =
        stats ??
        const ScrollStats(
          sessions: 0,
          blocked: 0,
          scrollSeconds: 0,
          plan: 'blockAll',
        );
    Widget cell(String value, String label, CustomIconName icon) {
      return Expanded(
        child: Column(
          children: <Widget>[
            CustomIcon(icon, size: 20, color: AppColors.textPrimary),
            const SizedBox(height: 4),
            Text(
              value,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
            Text(label, style: AppType.caption),
          ],
        ),
      );
    }

    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: reduced ? Duration.zero : const Duration(milliseconds: 750),
      curve: Curves.easeOut,
      builder: (BuildContext context, double t, Widget? child) {
        final int seconds = (s.scrollSeconds * t).round();
        final String time =
            '${(seconds ~/ 60).toString().padLeft(2, '0')}:'
            '${(seconds % 60).toString().padLeft(2, '0')}';
        return Container(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
          decoration: const BoxDecoration(
            color: AppColors.pastelBlue,
            borderRadius: BorderRadius.all(Radius.circular(12)),
            border: Border(
              top: BorderSide(color: AppColors.border, width: 0.7),
              bottom: BorderSide(color: AppColors.border, width: 0.7),
            ),
          ),
          child: Row(
            children: <Widget>[
              cell(
                '${(s.sessions * t).round()}',
                'Sessions',
                CustomIconName.timer,
              ),
              cell(
                '${(s.blocked * t).round()}',
                'Blocked',
                CustomIconName.lock,
              ),
              cell(time, 'Scroll time', CustomIconName.eye),
            ],
          ),
        );
      },
    );
  }
}
