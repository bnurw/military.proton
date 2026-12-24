/// In-app lock overlay info: which anchor / deep-work block is active,
/// remaining anchored time, and the Emergency Call shortcut.
///
/// The native shield (Android slice) is the enforcement surface over
/// other apps; this screen is the same information inside the app.
/// Nothing here can dismiss, pause, or shorten a lock.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../data/contract_store.dart';
import '../domain/contract.dart';
import '../foundation/constants.dart';
import '../foundation/custom_icons.dart';
import '../foundation/tokens.dart';
import '../foundation/widgets.dart';

/// Calm dark lock information screen.
class LockOverlayScreen extends StatefulWidget {
  /// Creates the lock overlay screen.
  const LockOverlayScreen({
    required this.contract,
    required this.platform,
    required this.activeLabel,
    required this.remaining,
    required this.serverVerified,
    super.key,
  });

  /// The signed contract.
  final DisciplineContract contract;

  /// Native bridge (dialer shortcut).
  final BlockerPlatform platform;

  /// Active lock label, e.g. `Morning lock`, `Deep work`, `Custom lock`.
  final String activeLabel;

  /// Remaining locked time at build; ticks down locally each second.
  final Duration remaining;

  /// Whether [remaining] derives from verified (optional) time.
  final bool serverVerified;

  @override
  State<LockOverlayScreen> createState() => _LockOverlayScreenState();
}

class _LockOverlayScreenState extends State<LockOverlayScreen> {
  late Duration _remaining;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _remaining = widget.remaining;
    _timer = Timer.periodic(const Duration(seconds: 1), (Timer timer) {
      if (!mounted) {
        return;
      }
      setState(() {
        _remaining = _remaining - const Duration(seconds: 1);
        if (_remaining <= Duration.zero) {
          _remaining = Duration.zero;
          timer.cancel();
        }
      });
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final DisciplineContract contract = widget.contract;
    // Lock holds: back cannot leave while time remains (Nur).
    // Home/recents are OS-level; native shield re-covers blocked
    // apps when Accessibility is on. Emergency call always works.
    return PopScope(
      canPop: _remaining <= Duration.zero,
      child: Scaffold(
        backgroundColor: AppColors.background,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.xl),
            child: LayoutBuilder(
              builder: (BuildContext context, BoxConstraints constraints) {
                // Scrolls instead of overflowing at large text scale
                // or with two emergency contacts.
                return SingleChildScrollView(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: constraints.maxHeight,
                    ),
                    child: IntrinsicHeight(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          const Spacer(),
                          // Symbol first: the custom lock, same dark
                          // circle as the signing moment.
                          Container(
                            width: 92,
                            height: 92,
                            decoration: const BoxDecoration(
                              shape: BoxShape.circle,
                              color: AppColors.accent,
                            ),
                            child: const Center(
                              child: CustomIcon(
                                CustomIconName.lock,
                                size: 44,
                                color: AppColors.onAccent,
                              ),
                            ),
                          ),
                          const SizedBox(height: AppSpacing.xl),
                          Text(
                            appName,
                            style: AppType.bodySecondary.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: AppSpacing.md),
                          Text(widget.activeLabel, style: AppType.title),
                          const SizedBox(height: AppSpacing.lg),
                          CountdownText(
                            remaining: _remaining,
                            label: widget.serverVerified
                                ? 'Remaining. Verified time.'
                                : 'Remaining. Local time. Lock holds.',
                          ),
                          const SizedBox(height: AppSpacing.lg),
                          const Text(
                            'This lock ends when the window ends. It cannot '
                            'be dismissed, paused, or shortened.',
                            style: AppType.bodySecondary,
                          ),
                          const Spacer(),
                          const SizedBox(height: AppSpacing.xl),
                          // One emergency path: the chosen contacts, or
                          // the plain dialer when none were chosen. No
                          // duplicate generic button under the contacts.
                          if (contract.emergencyContacts.isNotEmpty)
                            for (final String contact
                                in contract.emergencyContacts)
                              Padding(
                                padding: const EdgeInsets.only(
                                  bottom: AppSpacing.md,
                                ),
                                child: SecondaryButton(
                                  label: 'Emergency call: $contact',
                                  onPressed: () {
                                    widget.platform.openDialer(contact);
                                  },
                                ),
                              )
                          else
                            PrimaryButton(
                              label: 'Emergency call',
                              onPressed: () {
                                widget.platform.openDialer();
                              },
                            ),
                          const SizedBox(height: AppSpacing.md),
                          const Text(whitelistSummary, style: AppType.caption),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
