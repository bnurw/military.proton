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

/// Hard permissions that get a drawn visual guide on their detail
/// page. The rest are one obvious switch and stay text-only.
enum _DiagramKind {
  accessibility,
  notificationAccess,
  usageAccess,
  overlay,
  deviceAdmin,
  exactAlarms,
  notifications,
  battery,
}

/// One guided permission row definition.
class _PermissionStep {
  const _PermissionStep({
    required this.label,
    required this.why,
    required this.withoutIt,
    required this.privacy,
    required this.icon,
    required this.granted,
    required this.request,
    required this.steps,
    this.essential = false,
    this.diagram,
  });

  final String label;
  final CustomIconName icon;

  /// Why the lock needs this permission, in plain words.
  final String why;

  /// Exactly what cannot work without it. No vague warnings.
  final String withoutIt;

  /// What it can and cannot see. The trust line, per permission.
  final String privacy;

  /// Essential permissions come first, one by one: without
  /// these the lock cannot work at all.
  final bool essential;
  final bool Function(BlockerStatus status) granted;
  final Future<void> Function(BlockerPlatform platform) request;

  /// Step-by-step how to turn this permission on (Nur: each
  /// permission has its own page explaining exactly this).
  final List<String> steps;

  /// Drawn settings diagram shown above [steps], when this
  /// permission is one of the hard ones to find.
  final _DiagramKind? diagram;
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

  /// Restricted-settings gate (Nur): the main permission first.
  /// Android exposes no API to read "Allow restricted settings",
  /// so the gate opens on the user's own "I allowed it" tap
  /// (persisted), or when Accessibility / Notification access is
  /// already granted, which proves restricted settings were
  /// allowed. Until then every permission below is greyed and
  /// tapping it does nothing.
  bool _restrictedConfirmed = false;

  bool get _gateOpen {
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      return true;
    }
    final BlockerStatus? status = _status;
    return _restrictedConfirmed ||
        (status != null &&
            (status.accessibilityEnabled || status.notificationAccessEnabled));
  }

  /// Labels currently being rechecked after the user returns from
  /// settings: that card spins ("Checking…") for a moment, then
  /// shows the real result (Nur).
  final Set<String> _checking = <String>{};

  static final List<_PermissionStep> _steps = <_PermissionStep>[
    _PermissionStep(
      label: 'Accessibility blocker',
      icon: CustomIconName.eye,
      diagram: _DiagramKind.accessibility,
      why: 'Watches which app is open. In locked time it puts the lock screen over blocked apps.',
      essential: true,
      withoutIt: 'Blocked apps, Reels/Shorts and locked-time shields cannot be enforced. The lock would be only words.',
      privacy: 'It checks which app and which surface (Reels, Shorts, a blocked site) is open. It does not read your messages, passwords or photos.',
      granted: (BlockerStatus s) => s.accessibilityEnabled,
      request: (BlockerPlatform p) => p.requestAccessibility(),
      steps: <String>[
        'Tap Open settings below.',
        'Find "Military Proton blocker" in the list and tap it.',
        'Turn the switch On and tap Allow.',
        'Come back here. The red lock turns blue.',
      ],
    ),
    _PermissionStep(
      label: 'Notification access',
      icon: CustomIconName.bellOff,
      diagram: _DiagramKind.notificationAccess,
      why: 'Keeps notifications silent in locked time. Emergency, alarm and bank codes always come through.',
      essential: true,
      withoutIt: 'Notifications keep buzzing through prayer and locked time. Nothing can keep them silent.',
      privacy: 'Silent-time notifications are kept encrypted on this phone so you can review them later. Emergency, alarm and bank-code notifications are never stored.',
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
      diagram: _DiagramKind.usageAccess,
      why: 'Counts how long each game runs, so your daily and weekly gaming limit is exact.',
      essential: true,
      withoutIt: 'Gaming and social time cannot be counted, so those caps lock shut instead of guessing.',
      privacy: 'It counts minutes per app on this phone. It does not see what you do inside any app.',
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
      diagram: _DiagramKind.overlay,
      why: 'Lets the calm lock screen appear on top of a blocked app, '
          'and the small reel-counter eye sit at the side of feed apps.',
      withoutIt: 'The calm lock screen, break reminders, gaming grace box '
          'and reel-counter eye cannot appear over other apps. '
          'Reels are still counted in Analytics.',
      privacy: 'It only draws Military Proton screens. It cannot see or touch other apps.',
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
      diagram: _DiagramKind.deviceAdmin,
      why: 'While this is on, the app cannot be uninstalled. Turning it off is a deliberate trip to Settings, not a weak-moment tap. Emergency use is never affected.',
      withoutIt: 'A weak moment could uninstall the app and end the contract early.',
      privacy: 'It only stops uninstall while it is on. It cannot wipe, lock or read your phone.',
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
      diagram: _DiagramKind.exactAlarms,
      why: 'Starts and ends every lock window at the exact minute, even when the phone sleeps.',
      withoutIt: 'Lock windows may start or end late while the phone sleeps.',
      privacy: 'It only sets Military Proton lock times. No other alarms are touched.',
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
      diagram: _DiagramKind.notifications,
      why: 'Warns you a little before lock time starts, so nothing surprises you.',
      withoutIt: 'No warning before lock time starts. Locks can surprise you mid-task.',
      privacy: 'Military Proton only sends its own lock warnings. Nothing is sent anywhere.',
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
      diagram: _DiagramKind.battery,
      why: 'Keeps the lock working after a restart and stops battery saving from killing it.',
      withoutIt: 'Battery saving may kill the blocker after a restart, and locks stop working silently.',
      privacy: 'It only keeps Military Proton awake. It does not change other apps.',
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
    _loadGate();
    _refresh();
  }

  Future<void> _loadGate() async {
    final bool confirmed = await widget.platform
        .loadRestrictedSettingsConfirmed();
    if (mounted && confirmed) {
      setState(() => _restrictedConfirmed = true);
    }
  }

  Future<void> _openAppInfo() async {
    setState(() => _busy = true);
    try {
      await widget.platform.openAppInfo();
    } on ContractStoreException catch (error) {
      if (mounted) {
        showAppMessage(context, error.message);
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _confirmRestricted() async {
    setState(() => _restrictedConfirmed = true);
    await widget.platform.saveRestrictedSettingsConfirmed();
    await _refresh();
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

  Widget _permissionCard(
    _PermissionStep step,
    BlockerStatus status, {
    bool isNext = false,
  }) {
    final bool granted = step.granted(status);
    final bool checking = _checking.contains(step.label);
    final bool locked = !_gateOpen;
    // Flat row, Imishong Settings style: plain icon, label +
    // grey description, status icon right, hairline divider.
    // Before the restricted-settings gate opens the row is
    // washed white/grey and tapping does nothing (Nur).
    return Opacity(
      opacity: locked ? 0.42 : 1,
      child: InkWell(
        onTap: (_busy || locked) ? null : () => _openDetail(step),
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
                    Row(
                      children: <Widget>[
                        Flexible(
                          child: Text(
                            step.label,
                            style: AppType.body.copyWith(
                              fontWeight: FontWeight.w600,
                              fontSize: 16.5,
                            ),
                          ),
                        ),
                        if (isNext && !granted) ...<Widget>[
                          const SizedBox(width: AppSpacing.sm),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.pastelYellow,
                              borderRadius: BorderRadius.circular(
                                AppRadii.pill,
                              ),
                            ),
                            child: const Text(
                              'Do this next',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                                color: AppColors.textPrimary,
                              ),
                            ),
                          ),
                        ] else if (step.essential && !granted) ...<Widget>[
                          const SizedBox(width: AppSpacing.sm),
                          const Text(
                            'Essential',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: AppColors.danger,
                            ),
                          ),
                        ],
                      ],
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
              // Circle AND word: blue On, red Off, spinner Checking.
              // Colour alone never carries the meaning (Nur). The
              // whole row is the tap target; the chevron says so.
              Column(
                children: <Widget>[
                  if (checking)
                    const SizedBox(
                      width: 48,
                      height: 48,
                      child: Padding(
                        padding: EdgeInsets.all(10),
                        child: CircularProgressIndicator(
                          strokeWidth: 3,
                          color: AppColors.accent,
                        ),
                      ),
                    )
                  else if (granted)
                    TweenAnimationBuilder<double>(
                      tween: Tween<double>(begin: 0.6, end: 1),
                      duration: const Duration(milliseconds: 350),
                      curve: Curves.easeOutBack,
                      builder: (
                        BuildContext context,
                        double scale,
                        Widget? child,
                      ) => Transform.scale(scale: scale, child: child),
                      child: const CircleAvatar(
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
                    const CircleAvatar(
                      radius: 24,
                      backgroundColor: AppColors.danger,
                      child: CustomIcon(
                        CustomIconName.lock,
                        color: AppColors.onAccent,
                      ),
                    ),
                  const SizedBox(height: 4),
                  Text(
                    checking
                        ? 'Checking'
                        : locked
                        ? 'Locked'
                        : (granted ? 'On' : 'Off'),
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: checking
                          ? AppColors.textSecondary
                          : granted
                          ? AppColors.acceptedBlue
                          : AppColors.danger,
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 2),
              const Padding(
                padding: EdgeInsets.only(top: 14),
                child: CustomIcon(
                  CustomIconName.chevronRight,
                  size: 18,
                  color: AppColors.textMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// First section (Nur): the main permission. Animated drawn
  /// guide, numbered steps, Open App info, then the user's own
  /// confirmation unlocks everything below. Once open it
  /// collapses to one done row.
  Widget _restrictedGateSection() {
    if (_gateOpen) {
      return const Padding(
        padding: EdgeInsets.only(bottom: AppSpacing.lg),
        child: Row(
          children: <Widget>[
            CircleAvatar(
              radius: 24,
              backgroundColor: AppColors.acceptedBlue,
              child: CustomIcon(
                CustomIconName.shieldCheck,
                size: 24,
                color: AppColors.onAccent,
              ),
            ),
            SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    'Restricted settings allowed',
                    style: TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  SizedBox(height: 3),
                  Text(
                    'Main permission done. The permissions below '
                    'now work.',
                    style: TextStyle(
                      fontSize: 13.5,
                      height: 1.45,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const Text(
          'First: allow restricted settings',
          style: AppType.sectionTitle,
        ),
        const SizedBox(height: 2),
        const Text(
          'This is the main permission. New apps need it before '
          'the others can turn on, so the list below stays locked '
          'until this is done.',
          style: AppType.sectionSubtitle,
        ),
        const SizedBox(height: AppSpacing.lg),
        const _RestrictedSettingsGuide(),
        const SizedBox(height: AppSpacing.lg),
        for (final (int, String) step in <(int, String)>[
          (1, 'Tap Open App info below.'),
          (2, 'Tap the three dots at the top right.'),
          (3, 'Tap "Allow restricted settings" and confirm.'),
          (4, 'Come back here and tap "I allowed it".'),
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.md),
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
                    '${step.$1}',
                    style: const TextStyle(
                      color: AppColors.onAccent,
                      fontWeight: FontWeight.w700,
                      fontSize: 14,
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(step.$2, style: AppType.body),
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: AppSpacing.sm),
        PrimaryButton(
          label: 'Open App info',
          busy: _busy,
          onPressed: _busy ? null : _openAppInfo,
        ),
        const SizedBox(height: AppSpacing.sm),
        SecondaryButton(
          label: 'I allowed it',
          onPressed: _busy ? null : _confirmRestricted,
        ),
        const SizedBox(height: AppSpacing.xl),
        const Divider(height: 0.7, thickness: 0.7),
        const SizedBox(height: AppSpacing.lg),
      ],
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
    _PermissionStep? nextStep;
    if (status != null) {
      for (final _PermissionStep step in _steps) {
        if (!step.granted(status)) {
          nextStep = step;
          break;
        }
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (defaultTargetPlatform != TargetPlatform.iOS)
          _restrictedGateSection(),
        // Trust first (Nur): why so many permissions, what is
        // never seen, and that emergency is always free. One
        // by one, essential first — never a wall of switches.
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(AppSpacing.lg),
          decoration: BoxDecoration(
            color: AppColors.pastelMint,
            borderRadius: BorderRadius.circular(AppRadii.xl),
            border: Border.all(color: AppColors.border),
          ),
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                'Your phone, your rules',
                style: TextStyle(
                  fontSize: 16.5,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                ),
              ),
              SizedBox(height: AppSpacing.sm),
              Text(
                'Android needs one permission per lock job, so '
                'there are a few. Do them one by one, essential '
                'first. You turn each one on yourself in system '
                'settings; the app cannot grant itself anything.',
                style: TextStyle(
                  fontSize: 13.5,
                  height: 1.5,
                  color: AppColors.textSecondary,
                ),
              ),
              SizedBox(height: AppSpacing.sm),
              Text(
                'Everything stays on this phone, encrypted. '
                'Military Proton does not read your messages, '
                'passwords or photos, and sends nothing to a '
                'server. Emergency calls, alarms and bank codes '
                'are never blocked.',
                style: TextStyle(
                  fontSize: 13.5,
                  height: 1.5,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
        Text(
          _gateOpen
              ? 'Tap a permission. Its page shows exactly how to '
                    'turn it on.'
              : 'Locked until restricted settings are allowed '
                    'above.',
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
                child: Text(
                  'Permissions on',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
              Text(
                '$accepted of ${_steps.length} on',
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
          // Progress you can see: bar, count, and the one next
          // step. Essential first, then protection, then comfort.
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadii.pill),
            child: TweenAnimationBuilder<double>(
              tween: Tween<double>(
                begin: 0,
                end: _steps.isEmpty ? 0 : accepted / _steps.length,
              ),
              duration: const Duration(milliseconds: 450),
              curve: Curves.easeOutCubic,
              builder:
                  (BuildContext context, double value, Widget? child) =>
                      LinearProgressIndicator(
                        value: value,
                        minHeight: 10,
                        backgroundColor: AppColors.surfaceRaised,
                        color: AppColors.acceptedBlue,
                      ),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            nextStep == null
                ? 'All permissions are on. Your lock is fully armed.'
                : 'Next: ${nextStep.label}. '
                      '${nextStep.essential ? 'Essential: without it the lock cannot work.' : 'One tap, then come back here.'}',
            style: AppType.bodySecondary.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          const Divider(height: 0.7, thickness: 0.7),
          for (int i = 0; i < _steps.length; i++) ...<Widget>[
            if (i == 0 ||
                i == 3 ||
                i == 6)
              Padding(
                padding: const EdgeInsets.only(
                  top: AppSpacing.lg,
                  bottom: AppSpacing.xs,
                ),
                child: Text(
                  i == 0
                      ? 'Essential first'
                      : i == 3
                      ? 'Then protection'
                      : 'Then comfort',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
            _permissionCard(
              _steps[i],
              status,
              isNext: _gateOpen && _steps[i] == nextStep,
            ),
          ],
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
        const SizedBox(height: AppSpacing.lg),
        const Text(
          'Safety: never blocked',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: 2),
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

  /// Explanation dialog first (Nur, reference layout idea):
  /// why, drawn guide, numbered steps, privacy — then Proceed
  /// opens system settings. Cancel changes nothing.
  Future<void> _explainThenOpen() async {
    if (_granted == true) {
      await _openSettings();
      return;
    }
    final _PermissionStep step = widget.step;
    final bool? proceed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return Dialog(
          backgroundColor: AppColors.pastelBlue,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(28),
          ),
          insetPadding: const EdgeInsets.all(AppSpacing.lg),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(dialogContext).height * 0.86,
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(AppSpacing.xl),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    step.label,
                    style: const TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.w800,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Text(
                    'Military Proton needs this. ${step.why} '
                    'Without it: ${step.withoutIt}',
                    style: const TextStyle(
                      fontSize: 15,
                      height: 1.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  Container(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(AppRadii.xl),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: step.diagram == null
                        ? const SizedBox.shrink()
                        : _PermissionDiagram(step.diagram!),
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  for (int i = 0; i < step.steps.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                      child: Text(
                        '${i + 1}. ${step.steps[i]}',
                        style: TextStyle(
                          fontSize: 15,
                          height: 1.45,
                          fontWeight: i == 0
                              ? FontWeight.w800
                              : FontWeight.w600,
                          color: i == 0
                              ? AppColors.acceptedBlue
                              : AppColors.textPrimary,
                        ),
                      ),
                    ),
                  const SizedBox(height: AppSpacing.md),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const CustomIcon(CustomIconName.lock, size: 18),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Text(
                          step.privacy,
                          style: const TextStyle(
                            fontSize: 13.5,
                            height: 1.45,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  const Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      CustomIcon(CustomIconName.shield, size: 18),
                      SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Text(
                          'Emergency calls, alarms and bank codes '
                          'are never blocked.',
                          style: TextStyle(
                            fontSize: 13.5,
                            height: 1.45,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: <Widget>[
                      TextButton(
                        onPressed: () => Navigator.of(dialogContext).pop(false),
                        child: const Text('Cancel'),
                      ),
                      const SizedBox(width: AppSpacing.md),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.textPrimary,
                          foregroundColor: AppColors.onAccent,
                          minimumSize: const Size(120, 48),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(AppRadii.pill),
                          ),
                        ),
                        onPressed: () => Navigator.of(dialogContext).pop(true),
                        child: const Text('Proceed'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    if (proceed == true && mounted) {
      await _openSettings();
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
                  // Circle and word together, like the list rows.
                  Column(
                    children: <Widget>[
                      if (_checking || _granted == null)
                        const SizedBox(
                          width: 48,
                          height: 48,
                          child: Padding(
                            padding: EdgeInsets.all(10),
                            child: CircularProgressIndicator(
                              strokeWidth: 3,
                              color: AppColors.accent,
                            ),
                          ),
                        )
                      else if (_granted == true)
                        const CircleAvatar(
                          radius: 24,
                          backgroundColor: AppColors.acceptedBlue,
                          child: CustomIcon(
                            CustomIconName.shieldCheck,
                            size: 24,
                            color: AppColors.onAccent,
                          ),
                        )
                      else
                        const CircleAvatar(
                          radius: 24,
                          backgroundColor: AppColors.danger,
                          child: CustomIcon(
                            CustomIconName.lock,
                            color: AppColors.onAccent,
                          ),
                        ),
                      const SizedBox(height: 4),
                      Text(
                        (_checking || _granted == null)
                            ? 'Checking'
                            : (_granted == true ? 'On' : 'Off'),
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: (_checking || _granted == null)
                              ? AppColors.textSecondary
                              : _granted == true
                              ? AppColors.acceptedBlue
                              : AppColors.danger,
                        ),
                      ),
                    ],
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
                  if (step.diagram != null) ...<Widget>[
                    _PermissionDiagram(step.diagram!),
                    const SizedBox(height: AppSpacing.xl),
                  ],
                  const Text('Why', style: AppType.sectionTitle),
                  const SizedBox(height: AppSpacing.sm),
                  Text(step.why, style: AppType.body),
                  const SizedBox(height: AppSpacing.lg),
                  const Text('Without it', style: AppType.sectionTitle),
                  const SizedBox(height: AppSpacing.sm),
                  Text(step.withoutIt, style: AppType.body),
                  const SizedBox(height: AppSpacing.lg),
                  const Text(
                    'Privacy',
                    style: AppType.sectionTitle,
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    '${step.privacy} Everything stays on this '
                    'phone, encrypted. Emergency calls, alarms '
                    'and bank codes are never blocked.',
                    style: AppType.body,
                  ),
                  const SizedBox(height: AppSpacing.xl),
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
                    onPressed: _busy ? null : _explainThenOpen,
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

/// In-app drawn guide for a hard permission: a flat white/black
/// phone showing the settings screen, the exact row ringed in
/// black, its switch already On, and a hand-drawn arrow saying
/// where to tap. Drawn with widgets and one [CustomPainter]; no
/// images, no emoji, custom icons only. It sits above the numbered
/// steps, which stay the written source of truth.
class _PermissionDiagram extends StatelessWidget {
  const _PermissionDiagram(this.kind);

  final _DiagramKind kind;

  @override
  Widget build(BuildContext context) {
    final (String semantics, Widget drawing) = switch (kind) {
      _DiagramKind.accessibility => (
        'Diagram. In Accessibility, turn the Military Proton '
            'blocker switch On and tap Allow.',
        _singlePhone(
          title: 'Accessibility',
          captionWord: 'Then',
          caption: 'Turn the switch On and tap Allow.',
          rows: const <Widget>[
            _DiagramRow(
              icon: CustomIconName.eye,
              label: 'Other app',
              trailing: _DiagramToggle(on: false),
            ),
            _DiagramRow(
              icon: CustomIconName.eye,
              label: 'Military Proton blocker',
              highlighted: true,
              trailing: _DiagramToggle(on: true),
            ),
            _TapHere(),
            _DiagramRow(
              icon: CustomIconName.eye,
              label: 'Another app',
              trailing: _DiagramToggle(on: false),
            ),
          ],
        ),
      ),
      _DiagramKind.notificationAccess => (
        'Diagram. In Notification access, find Military Proton and '
            'turn its switch On.',
        _singlePhone(
          title: 'Notification access',
          captionWord: 'Find',
          caption: 'Military Proton in the list, then turn it On.',
          rows: const <Widget>[
            _DiagramRow(
              icon: CustomIconName.bell,
              label: 'Messages',
              trailing: _DiagramToggle(on: false),
            ),
            _DiagramRow(
              icon: CustomIconName.bellOff,
              label: 'Military Proton',
              highlighted: true,
              trailing: _DiagramToggle(on: true),
            ),
            _TapHere(),
            _DiagramRow(
              icon: CustomIconName.layers,
              label: 'Photos',
              trailing: _DiagramToggle(on: false),
            ),
          ],
        ),
      ),
      _DiagramKind.usageAccess => (
        'Diagram. In Usage access, find Military Proton and turn '
            'Allow usage access On.',
        _singlePhone(
          title: 'Usage access',
          captionWord: 'Find',
          caption: 'Military Proton in the list, then turn it On.',
          rows: const <Widget>[
            _DiagramRow(
              icon: CustomIconName.gamepad,
              label: 'Game',
              trailing: _DiagramToggle(on: false),
            ),
            _DiagramRow(
              icon: CustomIconName.chart,
              label: 'Military Proton',
              sublabel: 'Allow usage access',
              highlighted: true,
              trailing: _DiagramToggle(on: true),
            ),
            _TapHere(),
            _DiagramRow(
              icon: CustomIconName.clock,
              label: 'Browser',
              trailing: _DiagramToggle(on: false),
            ),
          ],
        ),
      ),
      _DiagramKind.overlay => (
        'Diagram. In Display over other apps, find Military Proton and turn it On.',
        _singlePhone(
          title: 'Display over other apps',
          captionWord: 'Find',
          caption: 'Military Proton in the list, then turn it On.',
          rows: const <Widget>[
            _DiagramRow(
              icon: CustomIconName.eye,
              label: 'Other app',
              trailing: _DiagramToggle(on: false),
            ),
            _DiagramRow(
              icon: CustomIconName.layers,
              label: 'Military Proton',
              sublabel: 'Allow display over other apps',
              highlighted: true,
              trailing: _DiagramToggle(on: true),
            ),
            _TapHere(),
            _DiagramRow(
              icon: CustomIconName.clock,
              label: 'Another app',
              trailing: _DiagramToggle(on: false),
            ),
          ],
        ),
      ),
      _DiagramKind.deviceAdmin => (
        'Diagram. On the Device admin screen, read it, then tap the '
            'black Activate button at the bottom.',
        _singlePhone(
          title: 'Device admin',
          captionWord: 'Then',
          caption: 'Read the screen, then tap Activate.',
          rows: const <Widget>[
            SizedBox(height: AppSpacing.sm),
            Center(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.fromBorderSide(BorderSide(width: 1.8)),
                ),
                child: Padding(
                  padding: EdgeInsets.all(12),
                  child: CustomIcon(CustomIconName.shield, size: 30),
                ),
              ),
            ),
            SizedBox(height: AppSpacing.md),
            Center(
              child: Text(
                'Military Proton',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
            ),
            SizedBox(height: AppSpacing.md),
            _TextLine(widthFactor: 0.92),
            SizedBox(height: 7),
            _TextLine(widthFactor: 0.78),
            SizedBox(height: 7),
            _TextLine(widthFactor: 0.55),
            SizedBox(height: AppSpacing.lg),
            _DiagramButton(label: 'Cancel', filled: false),
            SizedBox(height: AppSpacing.sm),
            _DiagramButton(label: 'Activate', filled: true, ringed: true),
            _TapHere(),
          ],
        ),
      ),
      _DiagramKind.exactAlarms => (
        'Diagram. In Alarms and reminders, find Military Proton and turn it On.',
        _singlePhone(
          title: 'Alarms and reminders',
          captionWord: 'Find',
          caption: 'Military Proton in the list, then turn it On.',
          rows: const <Widget>[
            _DiagramRow(
              icon: CustomIconName.eye,
              label: 'Other app',
              trailing: _DiagramToggle(on: false),
            ),
            _DiagramRow(
              icon: CustomIconName.alarm,
              label: 'Military Proton',
              sublabel: 'Allow setting alarms',
              highlighted: true,
              trailing: _DiagramToggle(on: true),
            ),
            _TapHere(),
            _DiagramRow(
              icon: CustomIconName.clock,
              label: 'Another app',
              trailing: _DiagramToggle(on: false),
            ),
          ],
        ),
      ),
      _DiagramKind.notifications => (
        'Diagram. In Notifications, find Military Proton and turn it On.',
        _singlePhone(
          title: 'Notifications',
          captionWord: 'Find',
          caption: 'Military Proton in the list, then turn it On.',
          rows: const <Widget>[
            _DiagramRow(
              icon: CustomIconName.eye,
              label: 'Other app',
              trailing: _DiagramToggle(on: false),
            ),
            _DiagramRow(
              icon: CustomIconName.bell,
              label: 'Military Proton',
              sublabel: 'Allow notifications',
              highlighted: true,
              trailing: _DiagramToggle(on: true),
            ),
            _TapHere(),
            _DiagramRow(
              icon: CustomIconName.clock,
              label: 'Another app',
              trailing: _DiagramToggle(on: false),
            ),
          ],
        ),
      ),
      _DiagramKind.battery => (
        'Diagram. In Battery, choose Don\'t optimize or '
            'Unrestricted for Military Proton, then tap Done.',
        _singlePhone(
          title: 'Battery',
          captionWord: 'Choose',
          caption: 'Don\'t optimize or Unrestricted, then Done.',
          rows: const <Widget>[
            _DiagramRow(
              icon: CustomIconName.battery,
              label: 'Military Proton',
              sublabel: 'Battery use',
            ),
            SizedBox(height: AppSpacing.md),
            _DiagramOption(label: 'Optimized', selected: false),
            SizedBox(height: AppSpacing.sm),
            _DiagramOption(
              label: 'Don\'t optimize / Unrestricted',
              selected: true,
              highlighted: true,
            ),
            _TapHere(),
            SizedBox(height: AppSpacing.md),
            _DiagramButton(label: 'Done', filled: true),
          ],
        ),
      ),
    };
    return Semantics(
      label: semantics,
      child: ExcludeSemantics(child: drawing),
    );
  }

  Widget _singlePhone({
    required String title,
    required String captionWord,
    required String caption,
    required List<Widget> rows,
  }) {
    return Center(
      child: SizedBox(
        width: 238,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _DiagramPhone(title: title, children: rows),
            _DiagramCaption(word: captionWord, text: caption),
          ],
        ),
      ),
    );
  }
}

/// The phone itself: black outline, white screen, speaker slit,
/// settings title. Flat; the outline is the only frame.
class _DiagramPhone extends StatelessWidget {
  const _DiagramPhone({
    required this.title,
    required this.children,
    this.trailing,
  });

  final String title;
  final List<Widget> children;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(width: 2),
        borderRadius: BorderRadius.circular(26),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Center(
            child: Container(
              width: 44,
              height: 5,
              decoration: BoxDecoration(
                color: AppColors.textPrimary,
                borderRadius: BorderRadius.circular(AppRadii.pill),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              if (trailing != null) trailing!,
            ],
          ),
          const SizedBox(height: 10),
          ...children,
        ],
      ),
    );
  }
}

/// One settings row inside the drawn phone. The row to tap is
/// ringed in black on a light grey fill; the rest stay quiet
/// behind a hairline.
class _DiagramRow extends StatelessWidget {
  const _DiagramRow({
    required this.label,
    this.icon,
    this.sublabel,
    this.highlighted = false,
    this.trailing,
  });

  final String label;
  final CustomIconName? icon;
  final String? sublabel;
  final bool highlighted;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
      decoration: highlighted
          ? BoxDecoration(
              color: AppColors.surfaceRaised,
              border: Border.all(width: 1.8),
              borderRadius: BorderRadius.circular(AppRadii.sm),
            )
          : const BoxDecoration(
              border: Border(
                bottom: BorderSide(color: AppColors.border, width: 0.7),
              ),
            ),
      child: Row(
        children: <Widget>[
          if (icon != null) ...<Widget>[
            CustomIcon(
              icon!,
              size: 18,
              color: highlighted ? AppColors.textPrimary : AppColors.textMuted,
            ),
            const SizedBox(width: AppSpacing.sm),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.3,
                    fontWeight: highlighted ? FontWeight.w700 : FontWeight.w500,
                    color: highlighted
                        ? AppColors.textPrimary
                        : AppColors.textSecondary,
                  ),
                ),
                if (sublabel != null)
                  Text(
                    sublabel!,
                    style: const TextStyle(
                      fontSize: 10,
                      height: 1.3,
                      color: AppColors.textMuted,
                    ),
                  ),
              ],
            ),
          ),
          if (trailing != null) ...<Widget>[
            const SizedBox(width: 6),
            trailing!,
          ],
        ],
      ),
    );
  }
}

/// A drawn switch, shown already On for the target row so the
/// finished state is what the eye remembers.
class _DiagramToggle extends StatelessWidget {
  const _DiagramToggle({required this.on});

  final bool on;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 36,
      height: 21,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: on ? AppColors.accent : AppColors.border,
        borderRadius: BorderRadius.circular(AppRadii.pill),
      ),
      child: Align(
        alignment: on ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          width: 17,
          height: 17,
          decoration: BoxDecoration(
            color: AppColors.onAccent,
            shape: BoxShape.circle,
            border: on
                ? null
                : Border.all(color: AppColors.textMuted, width: 0.7),
          ),
        ),
      ),
    );
  }
}

/// The three-dot menu button, ringed because that is the tap
/// people miss.
class _RingedDots extends StatelessWidget {
  const _RingedDots();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
      decoration: BoxDecoration(
        border: Border.all(width: 1.8),
        borderRadius: BorderRadius.circular(AppRadii.pill),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          for (int i = 0; i < 3; i++) ...<Widget>[
            if (i > 0) const SizedBox(height: 2.5),
            Container(
              width: 3.5,
              height: 3.5,
              decoration: const BoxDecoration(
                color: AppColors.textPrimary,
                shape: BoxShape.circle,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// A radio choice inside the drawn phone (battery options).
class _DiagramOption extends StatelessWidget {
  const _DiagramOption({
    required this.label,
    required this.selected,
    this.highlighted = false,
  });

  final String label;
  final bool selected;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
      decoration: highlighted
          ? BoxDecoration(
              color: AppColors.surfaceRaised,
              border: Border.all(width: 1.8),
              borderRadius: BorderRadius.circular(AppRadii.sm),
            )
          : const BoxDecoration(
              border: Border(
                bottom: BorderSide(color: AppColors.border, width: 0.7),
              ),
            ),
      child: Row(
        children: <Widget>[
          Container(
            width: 18,
            height: 18,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: selected ? AppColors.textPrimary : AppColors.textMuted,
                width: 1.8,
              ),
            ),
            child: selected
                ? Center(
                    child: Container(
                      width: 9,
                      height: 9,
                      decoration: const BoxDecoration(
                        color: AppColors.textPrimary,
                        shape: BoxShape.circle,
                      ),
                    ),
                  )
                : null,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.3,
                fontWeight: highlighted ? FontWeight.w700 : FontWeight.w500,
                color: highlighted
                    ? AppColors.textPrimary
                    : AppColors.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A drawn settings button. [ringed] adds an outer black ring
/// around the filled button that must be tapped.
class _DiagramButton extends StatelessWidget {
  const _DiagramButton({
    required this.label,
    required this.filled,
    this.ringed = false,
  });

  final String label;
  final bool filled;
  final bool ringed;

  @override
  Widget build(BuildContext context) {
    final Widget button = Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: filled ? AppColors.accent : AppColors.surface,
        border: filled ? null : Border.all(color: AppColors.border, width: 0.7),
        borderRadius: BorderRadius.circular(AppRadii.sm),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: filled ? AppColors.onAccent : AppColors.textSecondary,
        ),
      ),
    );
    if (!ringed) {
      return button;
    }
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        border: Border.all(width: 1.8),
        borderRadius: BorderRadius.circular(AppRadii.md),
      ),
      child: button,
    );
  }
}

/// A grey bar standing in for a line of system text the user
/// reads on the real screen (device admin explanation).
class _TextLine extends StatelessWidget {
  const _TextLine({required this.widthFactor});

  final double widthFactor;

  @override
  Widget build(BuildContext context) {
    return FractionallySizedBox(
      alignment: Alignment.centerLeft,
      widthFactor: widthFactor,
      child: Container(
        height: 6,
        decoration: BoxDecoration(
          color: AppColors.border,
          borderRadius: BorderRadius.circular(AppRadii.pill),
        ),
      ),
    );
  }
}

/// Hand-drawn arrow plus words, under the ringed row or button:
/// this is the tap.
class _TapHere extends StatelessWidget {
  const _TapHere();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.only(top: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: <Widget>[
          CustomPaint(size: Size(30, 22), painter: _TapArrowPainter()),
          SizedBox(width: 4),
          Text(
            'Tap here',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

/// Curved arrow sweeping up to the ringed target.
class _TapArrowPainter extends CustomPainter {
  const _TapArrowPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final Paint stroke = Paint()
      ..color = AppColors.textPrimary
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final Path curve = Path()
      ..moveTo(3, size.height - 2)
      ..quadraticBezierTo(size.width - 6, size.height - 2, size.width - 5, 5);
    canvas.drawPath(curve, stroke);
    final Path head = Path()
      ..moveTo(size.width - 13, 4)
      ..lineTo(size.width - 5, 4)
      ..lineTo(size.width - 5, 12);
    canvas.drawPath(head, stroke);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// One-line caption under a drawn phone: a small black word chip
/// (First / Then / Find / Choose) and what it means.
class _DiagramCaption extends StatelessWidget {
  const _DiagramCaption({required this.word, required this.text});

  final String word;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(
              color: AppColors.selectedFill,
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              word,
              style: const TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                color: AppColors.onAccent,
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                text,
                style: const TextStyle(
                  fontSize: 11.5,
                  height: 1.35,
                  color: AppColors.textSecondary,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Animated drawn guide for the restricted-settings gate (Nur):
/// three stages loop in one phone — App info with the three dots
/// ringed, the menu with "Allow restricted settings" ringed, then
/// the blue done check. Drawn in-app, no images; reduced motion
/// shows the menu stage still.
class _RestrictedSettingsGuide extends StatefulWidget {
  const _RestrictedSettingsGuide();

  @override
  State<_RestrictedSettingsGuide> createState() =>
      _RestrictedSettingsGuideState();
}

class _RestrictedSettingsGuideState extends State<_RestrictedSettingsGuide>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 4800),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Widget _stage(int stage) {
    return switch (stage) {
      0 => const _DiagramPhone(
        title: 'App info',
        trailing: _RingedDots(),
        children: <Widget>[
          _DiagramRow(
            icon: CustomIconName.shieldPlain,
            label: 'Military Proton',
          ),
          _DiagramRow(label: 'Notifications'),
          _DiagramRow(label: 'Permissions'),
          _TapHere(),
        ],
      ),
      1 => const _DiagramPhone(
        title: 'App info',
        trailing: _RingedDots(),
        children: <Widget>[
          _DiagramRow(
            icon: CustomIconName.shieldPlain,
            label: 'Military Proton',
          ),
          SizedBox(height: AppSpacing.md),
          Padding(
            padding: EdgeInsets.only(left: 22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                _DiagramRow(label: 'Uninstall'),
                _DiagramRow(
                  label: 'Allow restricted settings',
                  highlighted: true,
                ),
                _TapHere(),
              ],
            ),
          ),
        ],
      ),
      _ => const _DiagramPhone(
        title: 'App info',
        children: <Widget>[
          SizedBox(height: AppSpacing.lg),
          Center(
            child: CircleAvatar(
              radius: 30,
              backgroundColor: AppColors.acceptedBlue,
              child: CustomIcon(
                CustomIconName.shieldCheck,
                size: 30,
                color: AppColors.onAccent,
              ),
            ),
          ),
          SizedBox(height: AppSpacing.md),
          Center(
            child: Text(
              'Restricted settings allowed',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
            ),
          ),
          SizedBox(height: AppSpacing.sm),
          Center(
            child: Text(
              'Now the permissions below unlock.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11.5, color: AppColors.textSecondary),
            ),
          ),
          SizedBox(height: AppSpacing.lg),
        ],
      ),
    };
  }

  static const List<String> _captions = <String>[
    'In App info, tap the three dots at the top.',
    'Tap "Allow restricted settings" and confirm.',
    'Done. Come back and tap "I allowed it".',
  ];

  @override
  Widget build(BuildContext context) {
    final bool reduced = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      label:
          'Animated guide. In App info tap the three dots, then '
          'Allow restricted settings, then come back and tap '
          'I allowed it.',
      child: ExcludeSemantics(
        child: Center(
          child: SizedBox(
            width: 238,
            child: AnimatedBuilder(
              animation: _controller,
              builder: (BuildContext context, Widget? child) {
                final int stage = reduced
                    ? 1
                    : (_controller.value * 3).floor().clamp(0, 2);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 350),
                      child: KeyedSubtree(
                        key: ValueKey<int>(stage),
                        child: _stage(stage),
                      ),
                    ),
                    _DiagramCaption(
                      word: '${stage + 1} of 3',
                      text: _captions[stage],
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    Row(
                      children: <Widget>[
                        for (int i = 0; i < 3; i++) ...<Widget>[
                          if (i > 0) const SizedBox(width: 6),
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 250),
                            width: i == stage ? 22 : 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: i == stage
                                  ? AppColors.textPrimary
                                  : AppColors.border,
                              borderRadius: BorderRadius.circular(
                                AppRadii.pill,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
