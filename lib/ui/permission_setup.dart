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
    required this.steps,
  });

  final String label;
  final CustomIconName icon;
  final String why;
  final bool Function(BlockerStatus status) granted;
  final Future<void> Function(BlockerPlatform platform) request;

  /// Step-by-step how to turn this permission on (Nur: each
  /// permission has its own page explaining exactly this).
  final List<String> steps;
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
      steps: <String>[
        'First: Settings, then Apps, then Military Proton. Tap the three dots at the top and tap "Allow restricted settings". New apps need this first.',
        'Then tap Open settings below.',
        'Find "Military Proton blocker" in the list and tap it.',
        'Turn the switch On and tap Allow.',
        'Come back here. The red lock turns blue.',
      ],
    ),
    _PermissionStep(
      label: 'Notification access',
      icon: CustomIconName.bellOff,
      why: 'Keeps notifications silent in locked time. Emergency, alarm and bank codes always come through.',
      granted: (BlockerStatus s) => s.notificationAccessEnabled,
      request: (BlockerPlatform p) => p.requestNotificationAccess(),
      steps: <String>[
        'Tap Open settings below.',
        'Find "Military Proton" in the list and tap it.',
        'Turn "Allow notification access" On and tap Allow.',
        'Come back here. The red lock turns blue.',
      ],
    ),
    _PermissionStep(
      label: 'Usage access',
      icon: CustomIconName.chart,
      why: 'Counts how long each game runs, so your daily and weekly gaming limit is exact.',
      granted: (BlockerStatus s) => s.usageAccessEnabled,
      request: (BlockerPlatform p) => p.requestUsageAccess(),
      steps: <String>[
        'Tap Open settings below.',
        'Find "Military Proton" in the list and tap it.',
        'Turn "Allow usage access" On.',
        'Come back here. The red lock turns blue.',
      ],
    ),
    _PermissionStep(
      label: 'Overlay permission',
      icon: CustomIconName.layers,
      why: 'Lets the calm lock screen appear on top of a blocked app.',
      granted: (BlockerStatus s) => s.overlayEnabled,
      request: (BlockerPlatform p) => p.requestOverlay(),
      steps: <String>[
        'Tap Open settings below.',
        'Find "Military Proton" in the list and tap it.',
        'Turn "Allow display over other apps" On.',
        'Come back here. The red lock turns blue.',
      ],
    ),
    _PermissionStep(
      label: 'Device admin (uninstall guard)',
      icon: CustomIconName.shield,
      why: 'Stops the app being uninstalled in a weak moment. Emergency use is never affected.',
      granted: (BlockerStatus s) => s.deviceAdminEnabled,
      request: (BlockerPlatform p) => p.requestDeviceAdmin(),
      steps: <String>[
        'Tap Open settings below.',
        'Read the screen, then tap Activate.',
        'Come back here. The red lock turns blue.',
      ],
    ),
    _PermissionStep(
      label: 'Exact alarms',
      icon: CustomIconName.alarm,
      why: 'Starts and ends every lock window at the exact minute, even when the phone sleeps.',
      granted: (BlockerStatus s) => s.exactAlarmEnabled,
      request: (BlockerPlatform p) => p.requestExactAlarm(),
      steps: <String>[
        'Tap Open settings below.',
        'Find "Military Proton" in the list and tap it.',
        'Turn "Allow setting alarms and reminders" On.',
        'Come back here. The red lock turns blue.',
      ],
    ),
    _PermissionStep(
      label: 'Notifications',
      icon: CustomIconName.bell,
      why: 'Warns you a little before lock time starts, so nothing surprises you.',
      granted: (BlockerStatus s) => s.notificationsEnabled,
      request: (BlockerPlatform p) => p.requestNotifications(),
      steps: <String>[
        'Tap Open settings below.',
        'Tap Allow when the phone asks.',
        'If no question appears, turn "Allow notifications" On.',
        'Come back here. The red lock turns blue.',
      ],
    ),
    _PermissionStep(
      label: 'Battery exemption',
      icon: CustomIconName.battery,
      why: 'Keeps the lock working after a restart and stops battery saving from killing it.',
      granted: (BlockerStatus s) => s.batteryExempt,
      request: (BlockerPlatform p) => p.requestBatteryExemption(),
      steps: <String>[
        'Tap Open settings below.',
        'Choose "Don\'t optimize" or Unrestricted, then tap Allow or Done.',
        'Come back here. The red lock turns blue.',
      ],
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

  Future<void> _presentPicker(String purpose) async {
    setState(() => _busy = true);
    try {
      final bool presented = await widget.platform.presentFamilyActivityPicker(
        purpose: purpose,
      );
      if (mounted && !presented) {
        showAppMessage(
          context,
          'App picker is iOS only. On Android, blocked and gaming '
          'apps are chosen during setup.',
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
    // Essential permissions (Nur): without these the lock cannot
    // work at all. Name exactly what is missing before any skip.
    final BlockerStatus? status = _status;
    final List<String> missingEssential = <String>[
      if (status == null || !status.accessibilityEnabled)
        'Accessibility blocker',
      if (status == null || !status.notificationAccessEnabled)
        'Notification access',
      if (status == null || !status.usageAccessEnabled) 'Usage access',
    ];
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.md),
          ),
          title: const Text(
            'Skip permission setup?',
            style: AppType.sectionTitle,
          ),
          content: Text(
            missingEssential.isEmpty
                ? 'Your contract is already signed. Skipping does not '
                      'pause or weaken it: the 90 days keep running, '
                      'and missed anchors still break the streak. '
                      'You can finish setup any time from the '
                      'Blocker tab.'
                : 'Without ${missingEssential.join(', ')} the lock '
                      'will NOT work: blocked apps, Reels and '
                      'notification silence cannot be enforced. '
                      'Your contract is already signed and the '
                      '90 days keep running. You can finish setup '
                      'any time from the Blocker tab.',
            style: AppType.body,
          ),
          actions: <Widget>[
            TextButton(
              style: TextButton.styleFrom(minimumSize: const Size(64, 48)),
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Stay and set up'),
            ),
            TextButton(
              style: TextButton.styleFrom(minimumSize: const Size(64, 48)),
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
    // Flat row, Imishong Settings style: plain icon, label +
    // grey description, status icon right, hairline divider.
    return InkWell(
      onTap: _busy ? null : () => _openDetail(step),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 18),
        decoration: const BoxDecoration(
          border: Border(
            bottom: BorderSide(color: AppColors.border, width: 0.7),
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Tooltip(
              message: step.label,
              child: Padding(
                padding: const EdgeInsets.only(top: 1),
                child: CustomIcon(
                  step.icon,
                  size: 26,
                  color: granted
                      ? AppColors.textPrimary
                      : AppColors.textSecondary,
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.lg),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    step.label,
                    style: AppType.body.copyWith(
                      fontWeight: FontWeight.w600,
                      fontSize: 16.5,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    step.why,
                    style: AppType.bodySecondary.copyWith(
                      fontSize: 13.5,
                      height: 1.45,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            // Icon only (Nur): red circle = tap for permission,
            // spinning = checking, green check = accepted.
            // Long press shows the word.
            if (checking)
              const Tooltip(
                message: 'Checking…',
                child: SizedBox(
                  width: 48,
                  height: 48,
                  child: Padding(
                    padding: EdgeInsets.all(10),
                    child: CircularProgressIndicator(
                      strokeWidth: 3,
                      color: AppColors.accent,
                    ),
                  ),
                ),
              )
            else if (granted)
              TweenAnimationBuilder<double>(
                tween: Tween<double>(begin: 0.6, end: 1),
                duration: const Duration(milliseconds: 350),
                curve: Curves.easeOutBack,
                builder: (BuildContext context, double scale, Widget? child) =>
                    Transform.scale(scale: scale, child: child),
                child: const Tooltip(
                  message: 'Accepted',
                  child: CircleAvatar(
                    radius: 24,
                    backgroundColor: AppColors.acceptedBlue,
                    child: CustomIcon(
                      CustomIconName.shieldCheck,
                      size: 24,
                      color: AppColors.onAccent,
                    ),
                  ),
                ),
              )
            else
              // No nested tap target: the whole row opens the detail page.
              const Tooltip(
                message: 'Permission',
                child: CircleAvatar(
                  radius: 24,
                  backgroundColor: AppColors.danger,
                  child: CustomIcon(
                    CustomIconName.lock,
                    color: AppColors.onAccent,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  void _openDetail(_PermissionStep step) {
    Navigator.of(context)
        .push(
          MaterialPageRoute<void>(
            builder: (BuildContext context) =>
                _PermissionDetailPage(step: step, platform: widget.platform),
          ),
        )
        .then((_) => _refresh());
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
          'Tap a permission. Its page shows exactly how to turn it on.',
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
              const Expanded(
                child: Text('Accepted', style: AppType.bodySecondary),
              ),
              Text(
                '$accepted of ${_steps.length}',
                style: AppType.body.copyWith(
                  fontWeight: FontWeight.w700,
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          const Divider(height: 0.7, thickness: 0.7),
          for (final _PermissionStep step in _steps)
            _permissionCard(step, status),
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
          // One way out: finishing with permissions missing goes
          // through the explicit skip warning (no duplicate Skip
          // button bypassing it).
          PrimaryButton(
            label: widget.finishLabel,
            busy: _busy,
            onPressed: accepted == _steps.length
                ? widget.onFinish
                : _skipWithWarning,
          ),
        ],
      ],
    );
  }
}

/// One permission's own page (Nur): why it is needed, numbered
/// steps for exactly this permission, Open settings button, and
/// live status (red lock / checking spinner / blue check).
class _PermissionDetailPage extends StatefulWidget {
  const _PermissionDetailPage({required this.step, required this.platform});

  final _PermissionStep step;
  final BlockerPlatform platform;

  @override
  State<_PermissionDetailPage> createState() => _PermissionDetailPageState();
}

class _PermissionDetailPageState extends State<_PermissionDetailPage>
    with WidgetsBindingObserver {
  bool? _granted;
  bool _checking = false;
  bool _busy = false;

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
      if (fromResume && _checking) {
        await Future<void>.delayed(const Duration(milliseconds: 1200));
        if (!mounted) {
          return;
        }
      }
      setState(() {
        _granted = widget.step.granted(status);
        _checking = false;
      });
    } on ContractStoreException {
      if (mounted) {
        setState(() => _checking = false);
      }
    }
  }

  Future<void> _openSettings() async {
    setState(() {
      _busy = true;
      _checking = true;
    });
    try {
      await widget.step.request(widget.platform);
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

  @override
  Widget build(BuildContext context) {
    final _PermissionStep step = widget.step;
    // Same header shape as the onboarding section pages (page inside
    // page): back circle, symbol, title + why, status at the right.
    // No giant title, and the why is not repeated below.
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.xl,
                AppSpacing.md,
                AppSpacing.xl,
                AppSpacing.sm,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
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
                          child: CustomIcon(CustomIconName.arrowLeft),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Tooltip(
                      message: step.label,
                      child: CustomIcon(
                        step.icon,
                        size: 26,
                        color: _granted == true
                            ? AppColors.textPrimary
                            : AppColors.textSecondary,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(step.label, style: AppType.sectionTitle),
                          const SizedBox(height: 2),
                          Text(step.why, style: AppType.sectionSubtitle),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  // Unknown yet (_granted null) spins; never flash a
                  // false red lock before the first status read.
                  if (_checking || _granted == null)
                    const Tooltip(
                      message: 'Checking…',
                      child: SizedBox(
                        width: 48,
                        height: 48,
                        child: Padding(
                          padding: EdgeInsets.all(10),
                          child: CircularProgressIndicator(
                            strokeWidth: 3,
                            color: AppColors.accent,
                          ),
                        ),
                      ),
                    )
                  else if (_granted == true)
                    const Tooltip(
                      message: 'Accepted',
                      child: CircleAvatar(
                        radius: 24,
                        backgroundColor: AppColors.acceptedBlue,
                        child: CustomIcon(
                          CustomIconName.shieldCheck,
                          size: 24,
                          color: AppColors.onAccent,
                        ),
                      ),
                    )
                  else
                    const Tooltip(
                      message: 'Permission',
                      child: CircleAvatar(
                        radius: 24,
                        backgroundColor: AppColors.danger,
                        child: CustomIcon(
                          CustomIconName.lock,
                          color: AppColors.onAccent,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.xl,
                  AppSpacing.lg,
                  AppSpacing.xl,
                  AppSpacing.xl,
                ),
                children: <Widget>[
                  const Text('How to turn it on', style: AppType.sectionTitle),
                  const SizedBox(height: AppSpacing.lg),
                  for (int i = 0; i < step.steps.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: AppSpacing.lg),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Container(
                            width: 30,
                            height: 30,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: AppColors.selectedFill,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              '${i + 1}',
                              style: const TextStyle(
                                color: AppColors.onAccent,
                                fontWeight: FontWeight.w700,
                                fontSize: 14,
                                fontFeatures: <FontFeature>[
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: AppSpacing.md),
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(step.steps[i], style: AppType.body),
                            ),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: AppSpacing.md),
                  PrimaryButton(
                    label: 'Open settings',
                    busy: _busy,
                    onPressed: _busy ? null : _openSettings,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
