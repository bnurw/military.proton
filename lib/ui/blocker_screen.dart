/// Blocker tab, security (Nur regroup): enforcement status,
/// permissions, safety whitelist, policy sync, and delete local
/// data. Rules live in Locked, reports in Analytics, today in
/// Today — nothing duplicated here. Clean list, each section
/// its own page.
library;

import 'package:flutter/material.dart';

import '../data/contract_store.dart';
import '../domain/contract.dart';
import '../foundation/constants.dart';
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
    this.onDeleteAccount,
  });

  /// The signed contract being enforced.
  final DisciplineContract contract;

  /// Native blocker bridge.
  final BlockerPlatform platform;

  /// Account deletion handler (security/danger, Nur regroup).
  /// Returns error or null.
  final Future<String?> Function()? onDeleteAccount;

  @override
  State<BlockerScreen> createState() => _BlockerScreenState();
}

class _BlockerScreenState extends State<BlockerScreen>
    with WidgetsBindingObserver {
  BlockerStatus? _status;
  String? _error;
  bool _busy = false;
  final TextEditingController _deleteController = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    _deleteController.dispose();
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

  Future<void> _sync([BuildContext? pageContext]) async {
    setState(() => _busy = true);
    try {
      await widget.platform.syncPolicy(widget.contract);
      if (!mounted) {
        return;
      }
      if ((pageContext ?? context).mounted) {
        showAppMessage(
          pageContext ?? context,
          'Policy version ${widget.contract.version} synced.',
        );
      }
    } on ContractStoreException catch (error) {
      if (!mounted) {
        return;
      }
      if ((pageContext ?? context).mounted) {
        showAppMessage(pageContext ?? context, error.message);
      }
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
          // Circle AND the word under it: colour alone never has
          // to carry the meaning (Nur).
          Column(
            children: <Widget>[
              CircleAvatar(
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
              const SizedBox(height: 4),
              Text(
                on ? 'On' : 'Off',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: on ? AppColors.acceptedBlue : AppColors.danger,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _open({
    required CustomIconName icon,
    required String title,
    required String subtitle,
    required List<Widget> Function(BuildContext pageContext) children,
  }) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (BuildContext pageContext) => DetailPage(
          icon: icon,
          title: title,
          subtitle: subtitle,
          children: children(pageContext),
        ),
      ),
    );
  }

  String _appDisplayName(String packageName) {
    final List<String> segments = packageName
        .split('.')
        .where((String part) => part.isNotEmpty)
        .toList();
    if (segments.isEmpty) return 'Unknown app';
    const Set<String> generic = <String>{
      'android',
      'app',
      'apps',
      'client',
      'mobile',
    };
    String last = segments.last;
    if (generic.contains(last.toLowerCase()) && segments.length > 1) {
      last = segments[segments.length - 2];
    }
    final String spaced = last
        .replaceAll(RegExp('[_-]+'), ' ')
        .replaceAllMapped(RegExp('(?<=[a-z0-9])(?=[A-Z])'), (Match _) => ' ')
        .trim();
    if (spaced.isEmpty) return 'Unknown app';
    return spaced
        .split(' ')
        .map(
          (String word) => word.isEmpty
              ? word
              : '${word[0].toUpperCase()}${word.substring(1)}',
        )
        .join(' ');
  }

  List<Widget> _enforcementChildren(BuildContext pageContext) {
    final BlockerStatus? status = _status;
    return <Widget>[
      if (_error != null) ...<Widget>[
        ErrorBanner(_error!),
        const SizedBox(height: AppSpacing.lg),
      ],
      if (status == null)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: AppSpacing.lg),
          child: Column(
            children: <Widget>[
              CircularProgressIndicator(color: AppColors.accent),
              SizedBox(height: AppSpacing.md),
              Text(
                'Checking the blocker on this phone…',
                style: AppType.bodySecondary,
              ),
            ],
          ),
        )
      else ...<Widget>[
        _statusRow(
          CustomIconName.shieldCheck,
          'Policy synced',
          status.policySynced
              ? 'Your signed rules are inside the phone blocker.'
              : 'Your rules are not in the blocker yet. Tap Sync below.',
          status.policySynced,
        ),
        _statusRow(
          CustomIconName.lock,
          'Blocking active now',
          status.blockingActive
              ? 'Locked time is active. Blocked apps cannot open.'
              : 'No locked time is active right now.',
          status.blockingActive,
          last: true,
        ),
      ],
      const SizedBox(height: AppSpacing.lg),
      const Text(
        'Send your signed rules to the phone blocker again. '
        'Use this after turning a permission on.',
        style: AppType.bodySecondary,
      ),
      const SizedBox(height: AppSpacing.sm),
      PrimaryButton(
        label: 'Sync policy to blocker',
        busy: _busy,
        onPressed: () => _sync(pageContext),
      ),
    ];
  }

  List<Widget> _safetyChildren(BuildContext pageContext) {
    final DisciplineContract contract = widget.contract;
    final List<String> sorted = contract.whitelistApps.toList()
      ..sort(
        (String a, String b) =>
            _appDisplayName(a).compareTo(_appDisplayName(b)),
      );
    return <Widget>[
      const Text(whitelistSummary, style: AppType.bodySecondary),
      const SizedBox(height: AppSpacing.lg),
      if (sorted.isEmpty)
        const Text(
          'No extra apps are always allowed.',
          style: AppType.bodySecondary,
        ),
      for (final String app in sorted)
        RuleRow(label: 'Always allowed app', value: _appDisplayName(app)),
      const Padding(
        padding: EdgeInsets.only(top: AppSpacing.md),
        child: Text(
          'Always-allowed apps were chosen at signing and cannot '
          'change during the contract.',
          style: AppType.bodySecondary,
        ),
      ),
    ];
  }

  List<Widget> _deleteChildren(BuildContext pageContext) {
    return <Widget>[
      const Text(
        'There is no account and no server data: everything '
        'is stored encrypted on this phone. Deleting local '
        'data clears your session and records. Native '
        'enforcement lifts only when you uninstall the app, '
        'which also removes all local data. This is not a '
        'way to weaken rules while keeping the contract, and it '
        'cannot be undone. On-device enforcement ends when '
        'you uninstall the app after deletion.',
        style: AppType.bodySecondary,
      ),
      const SizedBox(height: AppSpacing.lg),
      AppTextField(
        controller: _deleteController,
        label: 'Type DELETE to confirm',
      ),
      const SizedBox(height: AppSpacing.md),
      SecondaryButton(
        label: 'Delete my local data permanently',
        busy: _busy,
        onPressed: _busy
            ? null
            : () async {
                if (_deleteController.text.trim() != deleteAccountPhrase) {
                  showAppMessage(
                    pageContext,
                    'Type DELETE to confirm local data deletion.',
                  );
                  return;
                }
                final NavigatorState navigator = Navigator.of(pageContext);
                setState(() => _busy = true);
                final String? failure = await widget.onDeleteAccount!();
                if (failure == null) {
                  navigator.popUntil((Route<dynamic> route) => route.isFirst);
                  return;
                }
                if (!mounted) {
                  return;
                }
                setState(() => _busy = false);
                if (pageContext.mounted) {
                  showAppMessage(pageContext, failure);
                }
              },
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final BlockerStatus? status = _status;
    final DisciplineContract contract = widget.contract;
    final String enforcementSubtitle = status == null
        ? 'Checking the blocker on this phone'
        : status.policySynced
        ? status.blockingActive
              ? 'Policy synced, blocking active now'
              : 'Policy synced, no locked time now'
        : 'Policy not synced yet, tap to sync';
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.xl,
        AppSpacing.md,
        AppSpacing.xl,
        AppSpacing.huge,
      ),
      children: <Widget>[
        const Text('Blocker', style: AppType.title),
        const SizedBox(height: AppSpacing.sm),
        const Text(
          'Security for this phone: permissions, enforcement and '
          'safety. Tap a section to open it.',
          style: AppType.bodySecondary,
        ),
        const SizedBox(height: AppSpacing.md),
        // No revoked-permission banner here: the shell slim row
        // already shows it once (Nur: same warning twice).
        SettingsRow(
          icon: CustomIconName.shieldCheck,
          title: 'Enforcement status',
          subtitle: enforcementSubtitle,
          onTap: () => _open(
            icon: CustomIconName.shieldCheck,
            title: 'Enforcement status',
            subtitle: 'Live from this phone. Blue means on, red means off.',
            children: _enforcementChildren,
          ),
        ),
        SettingsRow(
          icon: CustomIconName.lock,
          title: 'Permissions',
          subtitle: 'Tap a permission inside. Its page shows how to turn it on',
          onTap: () => _open(
            icon: CustomIconName.lock,
            title: 'Permissions',
            subtitle:
                'Tap a row. Its page shows exactly how to turn it on. '
                'Blue is on, red needs action.',
            children: (BuildContext pageContext) => <Widget>[
              PermissionSetup(platform: widget.platform),
            ],
          ),
        ),
        SettingsRow(
          icon: CustomIconName.shieldPlain,
          title: 'Safety: never blocked',
          subtitle: contract.whitelistApps.isEmpty
              ? 'Emergency, dialer, alarms and bank codes'
              : '${contract.whitelistApps.length} '
                    '${contract.whitelistApps.length == 1 ? 'app' : 'apps'} '
                    'always allowed, plus emergency and alarms',
          last: widget.onDeleteAccount == null,
          onTap: () => _open(
            icon: CustomIconName.shieldPlain,
            title: 'Safety: never blocked',
            subtitle: 'These always work, even in locked time.',
            children: _safetyChildren,
          ),
        ),
        if (widget.onDeleteAccount != null)
          SettingsRow(
            icon: CustomIconName.shieldPlain,
            title: 'Delete local data',
            subtitle: 'Permanent. Read first.',
            last: true,
            onTap: () => _open(
              icon: CustomIconName.shieldPlain,
              title: 'Delete local data',
              subtitle: 'Permanent. Read first.',
              children: _deleteChildren,
            ),
          ),
      ],
    );
  }
}
