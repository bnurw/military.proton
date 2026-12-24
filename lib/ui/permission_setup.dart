/// Guided OS permission setup — onboarding Step 4 and the Blocker tab
/// share this one widget (single foundation).
///
/// Permissions are granted by the user in system settings; the app
/// never grants itself anything. Skipping is possible only behind an
/// explicit warning: the contract is already signed and restrictions
/// apply the moment permissions land.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../data/contract_store.dart';
import '../foundation/constants.dart';
import '../foundation/custom_icons.dart';
import '../foundation/tokens.dart';
import '../foundation/widgets.dart';

/// One guided permission row definition.
class _PermissionStep {
  const _PermissionStep({
    required this.label,
    required this.why,
    required this.icon,
    required this.granted,
    required this.request,
  });

  final String label;
  final CustomIconName icon;
  final String why;
  final bool Function(BlockerStatus status) granted;
  final Future<void> Function(BlockerPlatform platform) request;
}

/// Guided permission setup with live status and recheck on resume.
class PermissionSetup extends StatefulWidget {
  /// Creates the permission setup.
  const PermissionSetup({
    required this.platform,
    super.key,
    this.onFinish,
    this.finishLabel = 'Enter Military Proton',
  });

  /// Native blocker bridge.
  final BlockerPlatform platform;

  /// Called when the user finishes (or explicitly skips with warning).
  /// Null renders the setup as a status section without a finish button.
  final VoidCallback? onFinish;

  /// Finish button label.
  final String finishLabel;

  @override
  State<PermissionSetup> createState() => _PermissionSetupState();
}

class _PermissionSetupState extends State<PermissionSetup>
    with WidgetsBindingObserver {
  BlockerStatus? _status;
  String? _error;
  bool _busy = false;

  /// Labels currently being rechecked after the user returns from
  /// settings: that card spins ("Checking…") for a moment, then
  /// shows the real result (Nur).
  final Set<String> _checking = <String>{};

  static final List<_PermissionStep> _steps = <_PermissionStep>[
    _PermissionStep(
      label: 'Accessibility blocker',
      icon: CustomIconName.eye,
      why: 'Watches which app is open. In locked time it puts the lock screen over blocked apps.',
      granted: (BlockerStatus s) => s.accessibilityEnabled,
      request: (BlockerPlatform p) => p.requestAccessibility(),
    ),
    _PermissionStep(
      label: 'Notification access',
      icon: CustomIconName.bellOff,
      why: 'Keeps notifications silent in locked time. Emergency, alarm and bank codes always come through.',
      granted: (BlockerStatus s) => s.notificationAccessEnabled,
      request: (BlockerPlatform p) => p.requestNotificationAccess(),
    ),
    _PermissionStep(
      label: 'Usage access',
      icon: CustomIconName.chart,
      why: 'Counts how long each game runs, so your daily and weekly gaming limit is exact.',
      granted: (BlockerStatus s) => s.usageAccessEnabled,
      request: (BlockerPlatform p) => p.requestUsageAccess(),
    ),
    _PermissionStep(
      label: 'Overlay permission',
      icon: CustomIconName.layers,
      why: 'Lets the calm lock screen appear on top of a blocked app.',
      granted: (BlockerStatus s) => s.overlayEnabled,
      request: (BlockerPlatform p) => p.requestOverlay(),
    ),
    _PermissionStep(
      label: 'Device admin (uninstall guard)',
      icon: CustomIconName.shield,
      why: 'Stops the app being uninstalled in a weak moment. Emergency use is never affected.',
      granted: (BlockerStatus s) => s.deviceAdminEnabled,
      request: (BlockerPlatform p) => p.requestDeviceAdmin(),
    ),
    _PermissionStep(
      label: 'Exact alarms',
      icon: CustomIconName.alarm,
      why: 'Starts and ends every lock window at the exact minute, even when the phone sleeps.',
      granted: (BlockerStatus s) => s.exactAlarmEnabled,
      request: (BlockerPlatform p) => p.requestExactAlarm(),
    ),
    _PermissionStep(
      label: 'Notifications',
      icon: CustomIconName.bell,
      why: 'Warns you a little before lock time starts, so nothing surprises you.',
      granted: (BlockerStatus s) => s.notificationsEnabled,
      request: (BlockerPlatform p) => p.requestNotifications(),
    ),
    _PermissionStep(
      label: 'Battery exemption',
      icon: CustomIconName.battery,
      why: 'Keeps the lock working after a restart and stops battery saving from killing it.',
      granted: (BlockerStatus s) => s.batteryExempt,
      request: (BlockerPlatform p) => p.requestBatteryExemption(),
    ),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refresh(fromResume: true);
    }
  }

  Future<void> _refresh({bool fromResume = false}) async {
    try {
      final BlockerStatus status = await widget.platform.getStatus();
      if (!mounted) {
        return;
      }
      if (fromResume && _checking.isNotEmpty) {
        // The tapped section spins a moment while we check, then
        // flips to the real result.
        await Future<void>.delayed(const Duration(milliseconds: 1200));
        if (!mounted) {
          return;
        }
      }
      setState(() {
        _status = status;
        _error = null;
        _checking.clear();
      });
    } on ContractStoreException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _error = error.message;
        _checking.clear();
      });
    }
  }

  Future<void> _request(_PermissionStep step) async {
    setState(() {
      _busy = true;
      _checking.add(step.label);
    });
    try {
      await step.request(widget.platform);
    } on ContractStoreException catch (error) {
      if (mounted) {
        showAppMessage(context, error.message);
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
    await _refresh();
  }

  Future<void> _presentPicker(String purpose) async {
    setState(() => _busy = true);
    try {
      final bool presented = await widget.platform
          .presentFamilyActivityPicker(purpose: purpose);
      if (mounted && !presented) {
        showAppMessage(
          context,
          'App picker is iOS-only. On Android, blocked and gaming '
          'apps are selected by package name during setup.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
    await _refresh();
  }

  Future<void> _skipWithWarning() async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: const Text('Skip permission setup?'),
          content: const Text(
            'Your contract is already signed. Skipping does not pause '
            'or weaken it: blocking starts the moment permissions are '
            'granted, the 90 days keep running, and missed anchors '
            'still break the streak. You can finish setup any time '
            'from the Blocker tab.',
            style: AppType.body,
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Stay and set up'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Skip anyway'),
            ),
          ],
        );
      },
    );
    if (confirmed == true) {
      widget.onFinish?.call();
    }
  }

  Widget _permissionCard(_PermissionStep step, BlockerStatus status) {
    final bool granted = step.granted(status);
    final bool checking = _checking.contains(step.label);
    return AppCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Tooltip(
            message: step.label,
            triggerMode: TooltipTriggerMode.longPress,
            child: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: AppColors.surfaceRaised,
                borderRadius: BorderRadius.circular(AppRadii.md),
                border: Border.all(color: AppColors.border),
              ),
              child: Center(child: CustomIcon(step.icon, size: 22)),
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  step.label,
                  style: AppType.body.copyWith(
                    fontWeight: FontWeight.w700,
                    fontSize: 16,
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  step.why,
                  style: AppType.bodySecondary.copyWith(
                    fontSize: 14,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                if (checking)
                  const Row(
                    children: <Widget>[
                      SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.4,
                          color: AppColors.accent,
                        ),
                      ),
                      SizedBox(width: AppSpacing.sm),
                      Text('Checking…', style: AppType.bodySecondary),
                    ],
                  )
                else if (granted)
                  TweenAnimationBuilder<double>(
                    tween: Tween<double>(begin: 0.6, end: 1),
                    duration: const Duration(milliseconds: 350),
                    curve: Curves.easeOutBack,
                    builder: (BuildContext context, double scale, Widget? child) =>
                        Transform.scale(
                      scale: scale,
                      alignment: Alignment.centerLeft,
                      child: child,
                    ),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.md,
                        vertical: AppSpacing.sm,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.success,
                        borderRadius: BorderRadius.circular(AppRadii.pill),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(
                            Icons.check,
                            size: 16,
                            color: AppColors.onAccent,
                          ),
                          SizedBox(width: AppSpacing.xs),
                          Text(
                            'Accepted',
                            style: TextStyle(
                              color: AppColors.onAccent,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  FilledButton(
                    onPressed: _busy ? null : () => _request(step),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.danger,
                      foregroundColor: AppColors.onAccent,
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.xl,
                        vertical: AppSpacing.md,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppRadii.pill),
                      ),
                    ),
                    child: const Text(
                      'Permission',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final BlockerStatus? status = _status;
    final int accepted = status == null
        ? 0
        : _steps.where((_PermissionStep step) => step.granted(status)).length;
    final bool isIos = defaultTargetPlatform == TargetPlatform.iOS;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const Text(
          'Tap the red Permission button, allow it in settings, '
          'then come back here.',
          style: AppType.bodySecondary,
        ),
        if (_error != null) ...<Widget>[
          const SizedBox(height: AppSpacing.md),
          ErrorBanner(_error!),
        ],
        const SizedBox(height: AppSpacing.lg),
        if (status == null)
          const Center(
            child: CircularProgressIndicator(color: AppColors.accent),
          )
        else ...<Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadii.pill),
                  child: LinearProgressIndicator(
                    value: _steps.isEmpty ? 0 : accepted / _steps.length,
                    minHeight: 8,
                    backgroundColor: AppColors.surfaceRaised,
                    color: accepted == _steps.length
                        ? AppColors.success
                        : AppColors.accent,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Text(
                '$accepted of ${_steps.length} accepted',
                style: AppType.body.copyWith(fontWeight: FontWeight.w700),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
          for (final _PermissionStep step in _steps)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.lg),
              child: _permissionCard(step, status),
            ),
        ],
        if (isIos) ...<Widget>[
          const SizedBox(height: AppSpacing.md),
          // iOS Screen Time selection only; never shown on Android.
          SecondaryButton(
            label: 'Choose blocked apps (iOS Screen Time)',
            onPressed: _busy ? null : () => _presentPicker('blocked'),
          ),
          const SizedBox(height: AppSpacing.sm),
          SecondaryButton(
            label: 'Choose gaming apps (iOS Screen Time)',
            onPressed: _busy ? null : () => _presentPicker('gaming'),
          ),
        ],
        const SizedBox(height: AppSpacing.md),
        const Text(whitelistSummary, style: AppType.bodySecondary),
        if (widget.onFinish != null) ...<Widget>[
          const SizedBox(height: AppSpacing.lg),
          PrimaryButton(
            label: widget.finishLabel,
            busy: _busy,
            onPressed: widget.onFinish,
          ),
          Center(
            child: TextButton(
              onPressed: _busy ? null : _skipWithWarning,
              child: const Text(
                'Skip for now',
                style: AppType.bodySecondary,
              ),
            ),
          ),
        ],
      ],
    );
  }
}
