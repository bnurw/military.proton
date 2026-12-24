/// Blocker status: native permissions (shared [PermissionSetup]),
/// policy sync, enforced rules, and the safety whitelist.
library;

import 'package:flutter/material.dart';

import '../data/contract_store.dart';
import '../domain/contract.dart';
import '../foundation/custom_icons.dart';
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

  Widget _statusRow(
    CustomIconName icon,
    String title,
    String subtitle,
    bool on, {
    bool last = false,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 18),
      decoration: BoxDecoration(
        border: last
            ? null
            : const Border(
                bottom: BorderSide(color: AppColors.border, width: 0.7),
              ),
      ),
      child: Row(
        children: <Widget>[
          Tooltip(
            message: title,
            child: CustomIcon(
              icon,
              size: 26,
              color: on ? AppColors.textPrimary : AppColors.textMuted,
            ),
          ),
          const SizedBox(width: AppSpacing.lg),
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
                Text(
                  subtitle,
                  style: AppType.bodySecondary.copyWith(
                    fontSize: 13.5,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          // Symbol only, same 48 circle as the permission rows below;
          // the word lives in the tooltip (long-press).
          Tooltip(
            message: on ? 'On' : 'Off',
            child: CircleAvatar(
              radius: 24,
              backgroundColor: on ? AppColors.acceptedBlue : AppColors.danger,
              child: on
                  ? const CustomIcon(
                      CustomIconName.shieldCheck,
                      size: 24,
                      color: AppColors.onAccent,
                    )
                  : const CustomIcon(
                      CustomIconName.lock,
                      color: AppColors.onAccent,
                    ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final BlockerStatus? status = _status;
    final DisciplineContract contract = widget.contract;
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.lg,
        AppSpacing.lg,
        AppSpacing.lg,
      ),
      children: <Widget>[
        const Text('Blocker', style: AppType.title),
        const SizedBox(height: AppSpacing.sm),
        const Text(
          'Blocking is enforced by the native layer, even when this '
          'app is closed.',
          style: AppType.bodySecondary,
        ),
        // No revoked-permission banner here: the shell slim row
        // already shows it once (Nur: same warning twice).
        if (_error != null) ...<Widget>[
          const SizedBox(height: AppSpacing.lg),
          ErrorBanner(_error!),
        ],
        const SectionHeader(
          'Enforcement state',
          icon: CustomIconName.shieldCheck,
          subtitle: 'Live from the phone blocker.',
        ),
        if (status == null)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: AppSpacing.lg),
            child: Center(
              child: CircularProgressIndicator(color: AppColors.accent),
            ),
          )
        else ...<Widget>[
          _statusRow(
            CustomIconName.shieldCheck,
            'Policy synced',
            'Rules are inside the phone blocker',
            status.policySynced,
          ),
          _statusRow(
            CustomIconName.lock,
            'Blocking active now',
            'Blocked apps stay blocked in locked time',
            status.blockingActive,
            last: true,
          ),
          // Exact alarms / Notifications live once, under
          // Permissions below — not repeated here.
        ],
        const SectionHeader(
          'Permissions',
          icon: CustomIconName.lock,
          subtitle: 'Blue is granted. Red needs action.',
        ),
        PermissionSetup(platform: widget.platform),
        const SizedBox(height: AppSpacing.md),
        PrimaryButton(
          label: 'Sync policy to blocker',
          busy: _busy,
          onPressed: _sync,
        ),
        const SectionHeader(
          'Enforced rules',
          icon: CustomIconName.shieldPlain,
          subtitle: 'From your signed contract.',
        ),
        Column(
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
                  '${formatDurationMinutes(contract.gamingLimitMinutes)} '
                  'a day, '
                  '${formatDurationMinutes(contract.gamingWeeklyLimitMinutes)} '
                  'a week',
            ),
            RuleRow(
              label: 'Short-video block',
              value: contract.blockShortVideo ? 'On' : 'Off',
            ),
            for (final BlockWindow window in contract.notificationBlockWindows)
              RuleRow(
                label: window.label.isEmpty
                    ? 'Notification window'
                    : window.label,
                value: blockWindowLabel(window),
              ),
          ],
        ),
        const SizedBox(height: AppSpacing.huge),
      ],
    );
  }
}
