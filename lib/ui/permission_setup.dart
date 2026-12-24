/// Guided OS permission setup — onboarding Step 4 and the Blocker tab
/// share this one widget (single foundation).
///
/// Permissions are granted by the user in system settings; the app
/// never grants itself anything. Skipping is possible only behind an
/// explicit warning: the contract is already signed and restrictions
/// apply the moment permissions land.
library;

import 'package:flutter/material.dart';

import '../data/contract_store.dart';
import '../foundation/constants.dart';
import '../foundation/tokens.dart';
import '../foundation/widgets.dart';

/// One guided permission row definition.
class _PermissionStep {
  const _PermissionStep({
    required this.label,
    required this.why,
    required this.granted,
    required this.request,
  });

  final String label;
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

  static final List<_PermissionStep> _steps = <_PermissionStep>[
    _PermissionStep(
      label: 'Accessibility blocker',
      why: 'Sees the foreground app and shows the lock screen during '
          'anchors, deep work, and after gaming caps.',
      granted: (BlockerStatus s) => s.accessibilityEnabled,
      request: (BlockerPlatform p) => p.requestAccessibility(),
    ),
    _PermissionStep(
      label: 'Notification access',
      why: 'Silences non-whitelisted notifications during locked '
          'windows. Emergency, alarm, and OTP categories always pass.',
      granted: (BlockerStatus s) => s.notificationAccessEnabled,
      request: (BlockerPlatform p) => p.requestNotificationAccess(),
    ),
    _PermissionStep(
      label: 'Usage access',
      why: 'Measures exact foreground time so gaming caps are honest.',
      granted: (BlockerStatus s) => s.usageAccessEnabled,
      request: (BlockerPlatform p) => p.requestUsageAccess(),
    ),
    _PermissionStep(
      label: 'Overlay permission',
      why: 'Draws the calm lock screen over blocked apps.',
      granted: (BlockerStatus s) => s.overlayEnabled,
      request: (BlockerPlatform p) => p.requestOverlay(),
    ),
    _PermissionStep(
      label: 'Device admin (uninstall guard)',
      why: 'Deters impulsive uninstalls: the app must be deactivated '
          'as admin before it can be removed. Emergency use is never '
          'affected.',
      granted: (BlockerStatus s) => s.deviceAdminEnabled,
      request: (BlockerPlatform p) => p.requestDeviceAdmin(),
    ),
    _PermissionStep(
      label: 'Exact alarms',
      why: 'Fires lock-window boundaries on time, even in doze.',
      granted: (BlockerStatus s) => s.exactAlarmEnabled,
      request: (BlockerPlatform p) => p.requestExactAlarm(),
    ),
    _PermissionStep(
      label: 'Notifications',
      why: 'Lets the app warn before a lock window starts.',
      granted: (BlockerStatus s) => s.notificationsEnabled,
      request: (BlockerPlatform p) => p.requestNotifications(),
    ),
    _PermissionStep(
      label: 'Battery exemption',
      why: 'Keeps enforcement alive across reboots and battery saving.',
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
      _refresh();
    }
  }

  Future<void> _refresh() async {
    try {
      final BlockerStatus status = await widget.platform.getStatus();
      if (!mounted) {
        return;
      }
      setState(() {
        _status = status;
        _error = null;
      });
    } on ContractStoreException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() => _error = error.message);
    }
  }

  Future<void> _request(_PermissionStep step) async {
    setState(() => _busy = true);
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

  @override
  Widget build(BuildContext context) {
    final BlockerStatus? status = _status;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const Text(
          'Grant each permission in system settings, then return here. '
          'Status rechecks automatically.',
          style: AppType.bodySecondary,
        ),
        if (_error != null) ...<Widget>[
          const SizedBox(height: AppSpacing.md),
          ErrorBanner(_error!),
        ],
        const SizedBox(height: AppSpacing.md),
        if (status == null)
          const Center(
            child: CircularProgressIndicator(color: AppColors.accent),
          )
        else
          for (final _PermissionStep step in _steps)
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  RuleRow(
                    label: step.label,
                    value: step.granted(status) ? 'Granted' : 'Not granted',
                    valueColor: step.granted(status)
                        ? AppColors.success
                        : AppColors.danger,
                    trailing: Icon(
                      step.granted(status)
                          ? Icons.check_circle_outline
                          : Icons.error_outline,
                      color: step.granted(status)
                          ? AppColors.success
                          : AppColors.danger,
                      size: AppSpacing.xl,
                    ),
                  ),
                  Text(step.why, style: AppType.caption),
                  if (!step.granted(status)) ...<Widget>[
                    const SizedBox(height: AppSpacing.sm),
                    SecondaryButton(
                      label: 'Open settings: ${step.label}',
                      onPressed: _busy ? null : () => _request(step),
                    ),
                  ],
                ],
              ),
            ),
        const SizedBox(height: AppSpacing.md),
        // iOS Screen Time selection: blocked/gaming apps are chosen
        // in Apple's FamilyActivityPicker, not by package name.
        // Android returns false (graceful no-op) — there, onboarding
        // package selection is the mechanism. While signed, native
        // unions previously locked tokens back in (OS-03).
        SecondaryButton(
          label: 'Choose blocked apps (iOS Screen Time)',
          onPressed: _busy
              ? null
              : () => _presentPicker('blocked'),
        ),
        const SizedBox(height: AppSpacing.sm),
        SecondaryButton(
          label: 'Choose gaming apps (iOS Screen Time)',
          onPressed: _busy ? null : () => _presentPicker('gaming'),
        ),
        const SizedBox(height: AppSpacing.md),
        const Text(whitelistSummary, style: AppType.bodySecondary),
        if (widget.onFinish != null) ...<Widget>[
          const SizedBox(height: AppSpacing.lg),
          PrimaryButton(
            label: widget.finishLabel,
            busy: _busy,
            onPressed: widget.onFinish,
          ),
          const SizedBox(height: AppSpacing.md),
          SecondaryButton(
            label: 'Skip for now',
            onPressed: _busy ? null : _skipWithWarning,
          ),
        ],
      ],
    );
  }
}
