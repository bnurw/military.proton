/// About Military Proton (Nur): what the app is for, how it works,
/// honest limits, version. Opened from the 'i' button on Today.
///
/// The header blurs as the page scrolls (BackdropFilter strength
/// grows with scroll offset) and the small title fades in.
library;

import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../foundation/constants.dart';
import '../foundation/custom_icons.dart';
import '../foundation/tokens.dart';
import '../foundation/widgets.dart';

/// About page: logo, purpose, how it works, honest limits.
class AboutScreen extends StatefulWidget {
  /// Creates the About page.
  const AboutScreen({super.key});

  @override
  State<AboutScreen> createState() => _AboutScreenState();
}

class _AboutScreenState extends State<AboutScreen> {
  final ScrollController _scroll = ScrollController();
  double _offset = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      final double next = _scroll.hasClients ? _scroll.offset : 0;
      if ((next - _offset).abs() > 0.5) {
        setState(() => _offset = next);
      }
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Widget _row(CustomIconName icon, String title, String body) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.border, width: 0.7)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Tooltip(message: title, child: CustomIcon(icon, size: 26)),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  title,
                  style: AppType.body.copyWith(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(body, style: AppType.bodySecondary.copyWith(height: 1.45)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // 0 at top -> 1 after 120px of scroll: drives blur + title fade.
    final double t = (_offset / 120).clamp(0, 1).toDouble();
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Stack(
          children: <Widget>[
            ListView(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.xl,
                72,
                AppSpacing.xl,
                AppSpacing.huge,
              ),
              children: <Widget>[
                Center(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(28),
                    child: Image.asset(
                      'assets/app_logo.png',
                      width: 112,
                      height: 112,
                      fit: BoxFit.cover,
                      errorBuilder:
                          (
                            BuildContext context,
                            Object error,
                            StackTrace? stack,
                          ) => Container(
                            width: 112,
                            height: 112,
                            color: AppColors.selectedFill,
                            child: const Center(
                              child: CustomIcon(
                                CustomIconName.shield,
                                size: 56,
                                color: AppColors.onAccent,
                              ),
                            ),
                          ),
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),
                const Center(child: Text(appName, style: AppType.title)),
                const SizedBox(height: AppSpacing.sm),
                const Text(
                  '90 days of military discipline. You sign once, '
                  'and the rules only ever get tighter — never weaker.',
                  textAlign: TextAlign.center,
                  style: AppType.bodySecondary,
                ),
                const SizedBox(height: AppSpacing.md),
                const Text(
                  'We have no hate for our users. '
                  'We hide nothing from you.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 15,
                    height: 1.45,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SectionHeader('What this app is for'),
                _row(
                  CustomIconName.flag,
                  '90-day contract',
                  'One goal, 90 days. Hard, then Medium, then Normal. '
                      'A missed day breaks the streak — no freeze, '
                      'no repair, no reset.',
                ),
                _row(
                  CustomIconName.tightenUp,
                  'One-way ratchet',
                  'After signing, rules can ONLY be tightened, NEVER '
                      'weakened or time-shifted. Add blocked apps, '
                      'extend windows, lower gaming time. Nothing '
                      'comes off.',
                ),
                _row(
                  CustomIconName.spark,
                  'Your faith, your anchors',
                  'Islam, Hinduism, Christianity, Buddhism or '
                      'Universal. Prayer and meditation times are '
                      'calculated for your place and locked.',
                ),
                _row(
                  CustomIconName.lock,
                  'Blocker',
                  'Blocked apps and Reels/Shorts stay blocked in '
                      'locked time. Notifications stay silent. '
                      'Gaming has a daily and weekly cap.',
                ),
                _row(
                  CustomIconName.timer,
                  'Custom lock',
                  'Lock everything for a time you choose. Only '
                      'emergency calls open. It cannot be cancelled '
                      'or shortened once started.',
                ),
                _row(
                  CustomIconName.shieldCheck,
                  'Offline and private',
                  'No account, no login, nothing leaves this phone. '
                      'Your contract is stored encrypted on this '
                      'device only.',
                ),
                _row(
                  CustomIconName.phone,
                  'Emergency always open',
                  'Calls, dialer, alarms, bank codes and your two '
                      'emergency contacts always work. Safety always '
                      'wins over the lock.',
                ),
                const SectionHeader('Honest limits'),
                _row(
                  CustomIconName.eye,
                  'What we cannot stop',
                  'Clearing storage or uninstalling removes the '
                      'contract — there is no copy anywhere else. '
                      'Safe Mode and a second user profile are '
                      'outside any app\'s control.',
                ),
                _row(
                  CustomIconName.bell,
                  'Permissions do the work',
                  'The lock needs Accessibility and Notification '
                      'access. Without them the contract still runs, '
                      'but blocking cannot hold.',
                ),
                const SizedBox(height: AppSpacing.xl),
                const Center(
                  child: Text(
                    '$appName · Version 1.0.0',
                    style: AppType.caption,
                  ),
                ),
              ],
            ),
            // Scroll-blur header (Nur): content blurs under it as
            // you scroll; small title fades in.
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: ClipRect(
                child: BackdropFilter(
                  filter: ui.ImageFilter.blur(sigmaX: 14 * t, sigmaY: 14 * t),
                  child: Container(
                    color: AppColors.background.withValues(
                      alpha: 0.55 + 0.35 * t,
                    ),
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.lg,
                      AppSpacing.md,
                      AppSpacing.xl,
                      AppSpacing.sm,
                    ),
                    child: Row(
                      children: <Widget>[
                        Material(
                          color: AppColors.surface,
                          shape: const CircleBorder(
                            side: BorderSide(color: AppColors.border),
                          ),
                          child: InkWell(
                            onTap: () => Navigator.of(context).pop(),
                            customBorder: const CircleBorder(),
                            child: const SizedBox(
                              width: 44,
                              height: 44,
                              child: Center(
                                child: CustomIcon(
                                  CustomIconName.arrowLeft,
                                  size: 22,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.md),
                        Opacity(
                          opacity: t,
                          child: const Text(
                            'About',
                            style: AppType.sectionTitle,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
