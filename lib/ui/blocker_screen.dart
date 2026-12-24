/// Blocker status: native permissions (shared [PermissionSetup]),
/// policy sync, enforced rules, and the safety whitelist.
library;

import 'package:flutter/material.dart';

import '../data/contract_store.dart';
import '../domain/contract.dart';
import '../foundation/tokens.dart';
import '../foundation/widgets.dart';
import 'permission_setup.dart';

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

  Future<void> _sync() async {
    setState(() => _busy = true);
    try {
      await widget.platform.syncPolicy(widget.contract);
      if (!mounted) {
        return;
      }
      showAppMessage(
        context,
        'Policy version ${widget.contract.version} synced.',
      );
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
      value: granted ? 'Accepted' : 'Permission needed',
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
    final List<String> revoked =
        status?.revokedCorePermissions ?? const <String>[];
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
        if (revoked.isNotEmpty) ...<Widget>[
          const SizedBox(height: AppSpacing.lg),
          ErrorBanner(
            'Permission revoked: ${revoked.join(', ')}. Your contract '
            'is still signed and the 90 days keep running — re-enable '
            'below to restore enforcement. The revocation is logged.',
          ),
        ],
        if (_error != null) ...<Widget>[
          const SizedBox(height: AppSpacing.lg),
          ErrorBanner(_error!),
        ],
        const SectionHeader('Enforcement state'),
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
                  'Policy synced to native layer',
                  status.policySynced,
                ),
                _statusRow('Blocking active now', status.blockingActive),
                _statusRow('Exact alarms', status.exactAlarmEnabled),
                _statusRow(
                  'Notifications permission',
                  status.notificationsEnabled,
                ),
              ],
            ],
          ),
        ),
        const SectionHeader('Permissions'),
        PermissionSetup(platform: widget.platform),
        const SizedBox(height: AppSpacing.md),
        PrimaryButton(
          label: 'Sync policy to blocker',
          busy: _busy,
          onPressed: _sync,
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
                label: 'Gaming apps',
                value: '${contract.gamingApps.length}',
              ),
              RuleRow(
                label: 'Gaming caps',
                value:
                    '${formatDurationMinutes(contract.gamingLimitMinutes)}/day · '
                    '${formatDurationMinutes(contract.gamingWeeklyLimitMinutes)}/week',
              ),
              RuleRow(
                label: 'Short-video block',
                value: contract.blockShortVideo ? 'On' : 'Off',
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
        const SizedBox(height: AppSpacing.huge),
      ],
    );
  }
}
