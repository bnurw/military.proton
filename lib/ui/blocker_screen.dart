/// Blocker status: native permissions, policy sync, and the safety
/// whitelist. Permission requests open system settings; the app never
/// grants itself anything.
library;

import 'package:flutter/material.dart';

import '../data/contract_store.dart';
import '../domain/contract.dart';
import '../foundation/constants.dart';
import '../foundation/tokens.dart';
import '../foundation/widgets.dart';

/// Native blocker status and permission controls.
class BlockerScreen extends StatefulWidget {
  /// Creates the blocker screen.
  const BlockerScreen({
    required this.contract,
    required this.platform,
    super.key,
  });

  /// The signed contract being enforced.
  final DisciplineContract contract;

  /// Native blocker bridge.
  final BlockerPlatform platform;

  @override
  State<BlockerScreen> createState() => _BlockerScreenState();
}

class _BlockerScreenState extends State<BlockerScreen>
    with WidgetsBindingObserver {
  BlockerStatus? _status;
  String? _error;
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
    // Returning from system settings: permissions may have changed.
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

  Future<void> _run(Future<void> Function() action, String doneMessage) async {
    setState(() => _busy = true);
    try {
      await action();
      if (!mounted) {
        return;
      }
      showAppMessage(context, doneMessage);
    } on ContractStoreException catch (error) {
      if (!mounted) {
        return;
      }
      showAppMessage(context, error.message);
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
    await _refresh();
  }

  Widget _statusRow(String label, bool granted) {
    return RuleRow(
      label: label,
      value: granted ? 'Granted' : 'Not granted',
      valueColor: granted ? AppColors.success : AppColors.danger,
      trailing: Icon(
        granted ? Icons.check_circle_outline : Icons.error_outline,
        color: granted ? AppColors.success : AppColors.danger,
        size: AppSpacing.xl,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final BlockerStatus? status = _status;
    final DisciplineContract contract = widget.contract;
    return ListView(
      padding: const EdgeInsets.all(AppSpacing.lg),
      children: <Widget>[
        const Text('Blocker', style: AppType.title),
        const SizedBox(height: AppSpacing.sm),
        const Text(
          'Blocking is enforced by the native layer, even when this '
          'app is closed.',
          style: AppType.bodySecondary,
        ),
        if (_error != null) ...<Widget>[
          const SizedBox(height: AppSpacing.lg),
          ErrorBanner(_error!),
        ],
        const SectionHeader('Permissions'),
        AppCard(
          child: Column(
            children: <Widget>[
              if (status == null)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: AppSpacing.lg),
                  child: CircularProgressIndicator(color: AppColors.accent),
                )
              else ...<Widget>[
                _statusRow(
                  'Accessibility blocker service',
                  status.accessibilityEnabled,
                ),
                _statusRow(
                  'Notification access',
                  status.notificationAccessEnabled,
                ),
                _statusRow('Usage access', status.usageAccessEnabled),
                _statusRow('Overlay permission', status.overlayEnabled),
                _statusRow('Exact alarms', status.exactAlarmEnabled),
                _statusRow(
                  'Notifications permission',
                  status.notificationsEnabled,
                ),
                _statusRow('Policy synced to native layer', status.policySynced),
                _statusRow('Blocking active now', status.blockingActive),
              ],
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        SecondaryButton(
          label: 'Enable accessibility blocker',
          onPressed: _busy
              ? null
              : () => _run(
                    widget.platform.requestAccessibility,
                    'Opening accessibility settings.',
                  ),
        ),
        const SizedBox(height: AppSpacing.md),
        SecondaryButton(
          label: 'Grant notification access',
          onPressed: _busy
              ? null
              : () => _run(
                    widget.platform.requestNotificationAccess,
                    'Opening notification access settings.',
                  ),
        ),
        const SizedBox(height: AppSpacing.md),
        SecondaryButton(
          label: 'Grant usage access',
          onPressed: _busy
              ? null
              : () => _run(
                    widget.platform.requestUsageAccess,
                    'Opening usage access settings.',
                  ),
        ),
        const SizedBox(height: AppSpacing.md),
        SecondaryButton(
          label: 'Grant overlay permission',
          onPressed: _busy
              ? null
              : () => _run(
                    widget.platform.requestOverlay,
                    'Opening overlay settings.',
                  ),
        ),
        const SizedBox(height: AppSpacing.md),
        PrimaryButton(
          label: 'Sync policy to blocker',
          busy: _busy,
          onPressed: () => _run(
            () => widget.platform.syncPolicy(contract),
            'Policy version ${contract.version} synced.',
          ),
        ),
        const SectionHeader('Enforced rules'),
        AppCard(
          child: Column(
            children: <Widget>[
              RuleRow(
                label: 'Blocked apps',
                value: '${contract.blockedApps.length}',
              ),
              RuleRow(
                label: 'Gaming limit',
                value: '${contract.gamingLimitMinutes} min/day',
              ),
              for (final BlockWindow window
                  in contract.notificationBlockWindows)
                RuleRow(
                  label: window.label.isEmpty
                      ? 'Notification window'
                      : window.label,
                  value: blockWindowLabel(window),
                ),
            ],
          ),
        ),
        const SectionHeader('Safety whitelist'),
        const AppCard(
          child: Text(whitelistSummary, style: AppType.body),
        ),
        const SizedBox(height: AppSpacing.huge),
      ],
    );
  }
}
