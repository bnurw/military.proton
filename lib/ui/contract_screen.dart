/// The signed contract: read-only rules plus tighten-only actions.
///
/// This screen deliberately contains no weakening control of any kind —
/// no remove, no reduce, no pause, no reset. Every action builds a
/// candidate contract, runs it through the ratchet validator, and only
/// then hands it to the app root for persistence and backend sync.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../domain/contract.dart';
import '../domain/ratchet.dart';
import '../foundation/constants.dart';
import '../foundation/custom_icons.dart';
import '../foundation/tokens.dart';
import '../foundation/widgets.dart';

/// Callback that persists/syncs an already ratchet-validated tightening.
/// Returns an error message to display, or null on success.
typedef TightenCallback = Future<String?> Function(
  DisciplineContract candidate,
);

/// Read-only contract view with tighten-only actions.
class ContractScreen extends StatefulWidget {
  /// Creates the contract screen.
  const ContractScreen({
    required this.contract,
    required this.onTighten,
    super.key,
    this.auditExport,
    this.onDeleteAccount,
  });

  /// The current signed contract.
  final DisciplineContract contract;

  /// Tightening handler owned by the app root.
  final TightenCallback onTighten;

  /// Structured audit log JSON for export, when provided.
  final String Function()? auditExport;

  /// Account deletion handler (FA-10). Returns error or null.
  final Future<String?> Function()? onDeleteAccount;

  @override
  State<ContractScreen> createState() => _ContractScreenState();
}

class _ContractScreenState extends State<ContractScreen> {
  bool _busy = false;
  final TextEditingController _deleteController = TextEditingController();

  @override
  void dispose() {
    _deleteController.dispose();
    super.dispose();
  }

  DisciplineContract get _contract => widget.contract;

  /// Readable app name for a package: never the raw package name on
  /// screen. This screen receives no installed-apps list, so the
  /// name is derived from the last meaningful package segment.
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
        .replaceAll(RegExp(r'[_-]+'), ' ')
        .replaceAllMapped(RegExp(r'(?<=[a-z0-9])(?=[A-Z])'), (Match _) => ' ')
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

  Future<void> _submit(DisciplineContract candidate) async {
    final RatchetResult result = validateTightening(_contract, candidate);
    if (result.isRejected) {
      if (mounted) {
        showAppMessage(context, result.summary);
      }
      return;
    }
    setState(() => _busy = true);
    final String? failure = await widget.onTighten(candidate);
    if (!mounted) {
      return;
    }
    setState(() => _busy = false);
    showAppMessage(
      context,
      failure ?? 'Contract tightened. Version ${candidate.version}.',
    );
  }

  DisciplineContract _candidate({
    Set<String>? blockedApps,
    int? gamingLimitMinutes,
    Set<String>? gamingApps,
    int? gamingWeeklyLimitMinutes,
    bool? blockShortVideo,
    List<BlockWindow>? notificationBlockWindows,
    int? strictness,
    bool? seasonalObservance,
  }) {
    return _contract.copyWith(
      blockedApps: blockedApps,
      gamingLimitMinutes: gamingLimitMinutes,
      gamingApps: gamingApps,
      gamingWeeklyLimitMinutes: gamingWeeklyLimitMinutes,
      blockShortVideo: blockShortVideo,
      notificationBlockWindows: notificationBlockWindows,
      strictness: strictness,
      seasonalObservance: seasonalObservance,
      version: _contract.version + 1,
    );
  }

  Future<void> _addBlockedApp() => _addApp(gaming: false);

  Future<void> _addGamingApp() => _addApp(gaming: true);

  Future<void> _addApp({required bool gaming}) async {
    final TextEditingController controller = TextEditingController();
    final String? packageName = await showDialog<String>(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.md),
          ),
          title: Text(
            gaming ? 'Add gaming app' : 'Block another app',
            style: AppType.sectionTitle,
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text(
                'This cannot be undone during the contract.',
                style: AppType.bodySecondary,
              ),
              const SizedBox(height: AppSpacing.md),
              AppTextField(
                controller: controller,
                label: 'Package name',
                hint: 'com.example.game',
              ),
            ],
          ),
          actions: <Widget>[
            TextButton(
              style: TextButton.styleFrom(minimumSize: const Size(64, 48)),
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            TextButton(
              style: TextButton.styleFrom(minimumSize: const Size(64, 48)),
              onPressed: () {
                Navigator.of(context).pop(controller.text.trim());
              },
              child: Text(gaming ? 'Add it' : 'Block it'),
            ),
          ],
        );
      },
    );
    controller.dispose();
    if (packageName == null || packageName.isEmpty) {
      return;
    }
    final String normalised = packageName.toLowerCase();
    if (gaming) {
      if (_contract.isGamingApp(normalised)) {
        if (mounted) {
          showAppMessage(
            context,
            '${_appDisplayName(normalised)} is already a gaming app.',
          );
        }
        return;
      }
      await _submit(
        _candidate(gamingApps: <String>{..._contract.gamingApps, normalised}),
      );
      return;
    }
    if (_contract.isAppBlocked(normalised)) {
      if (mounted) {
        showAppMessage(
          context,
          '${_appDisplayName(normalised)} is already blocked.',
        );
      }
      return;
    }
    await _submit(
      _candidate(blockedApps: <String>{..._contract.blockedApps, normalised}),
    );
  }

  Future<void> _extendWindow(int index, {required bool extendStart}) async {
    final List<BlockWindow> windows = List<BlockWindow>.of(
      _contract.notificationBlockWindows,
    );
    final BlockWindow window = windows[index];
    final BlockWindow extended;
    if (extendStart) {
      if (window.startMinute == 0 && !window.isOvernight) {
        showAppMessage(context, 'This window already starts at midnight.');
        return;
      }
      extended = BlockWindow(
        startMinute: normaliseMinute(window.startMinute - 30),
        endMinute: window.endMinute,
        label: window.label,
      );
    } else {
      if (window.endMinute == minutesPerDay) {
        showAppMessage(context, 'This window already ends at midnight.');
        return;
      }
      extended = BlockWindow(
        startMinute: window.startMinute,
        endMinute: window.endMinute + 30 > minutesPerDay
            ? minutesPerDay
            : window.endMinute + 30,
        label: window.label,
      );
    }
    windows[index] = extended;
    await _submit(_candidate(notificationBlockWindows: windows));
  }

  Future<void> _lowerWeeklyGamingLimit() async {
    if (_contract.gamingWeeklyLimitMinutes == 0) {
      showAppMessage(context, 'Weekly gaming is already fully blocked.');
      return;
    }
    int selected = _contract.gamingWeeklyLimitMinutes;
    final int? chosen = await showDialog<int>(
      context: context,
      builder: (BuildContext context) {
        return StatefulBuilder(
          builder: (BuildContext context, StateSetter setDialogState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadii.md),
              ),
              title: const Text(
                'Lower weekly gaming limit',
                style: AppType.sectionTitle,
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    '${formatDurationMinutes(selected)} a week (now '
                    '${formatDurationMinutes(_contract.gamingWeeklyLimitMinutes)}). '
                    'It can never go back up.',
                    style: AppType.bodySecondary,
                  ),
                  Slider(
                    value: selected.toDouble(),
                    max: _contract.gamingWeeklyLimitMinutes.toDouble(),
                    divisions: _contract.gamingWeeklyLimitMinutes,
                    label: formatDurationMinutes(selected),
                    onChanged: (double value) {
                      setDialogState(() => selected = value.round());
                    },
                  ),
                ],
              ),
              actions: <Widget>[
                TextButton(
                  style: TextButton.styleFrom(minimumSize: const Size(64, 48)),
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Cancel'),
                ),
                TextButton(
                  style: TextButton.styleFrom(minimumSize: const Size(64, 48)),
                  onPressed: () => Navigator.of(context).pop(selected),
                  child: const Text('Lower it'),
                ),
              ],
            );
          },
        );
      },
    );
    if (chosen == null || chosen == _contract.gamingWeeklyLimitMinutes) {
      return;
    }
    await _submit(
      _candidate(
        gamingWeeklyLimitMinutes: chosen,
        gamingLimitMinutes: chosen < _contract.gamingLimitMinutes
            ? chosen
            : null,
      ),
    );
  }

  Future<void> _lowerGamingLimit() async {
    if (_contract.gamingLimitMinutes == 0) {
      showAppMessage(context, 'Gaming is already fully blocked.');
      return;
    }
    int selected = _contract.gamingLimitMinutes;
    final int? chosen = await showDialog<int>(
      context: context,
      builder: (BuildContext context) {
        return StatefulBuilder(
          builder: (BuildContext context, StateSetter setDialogState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadii.md),
              ),
              title: const Text(
                'Lower gaming limit',
                style: AppType.sectionTitle,
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    '${formatDurationMinutes(selected)} a day (now '
                    '${formatDurationMinutes(_contract.gamingLimitMinutes)}). '
                    'It can never go back up.',
                    style: AppType.bodySecondary,
                  ),
                  Slider(
                    value: selected.toDouble(),
                    max: _contract.gamingLimitMinutes.toDouble(),
                    divisions: _contract.gamingLimitMinutes == 0
                        ? 1
                        : _contract.gamingLimitMinutes,
                    label: formatDurationMinutes(selected),
                    onChanged: (double value) {
                      setDialogState(() => selected = value.round());
                    },
                  ),
                ],
              ),
              actions: <Widget>[
                TextButton(
                  style: TextButton.styleFrom(minimumSize: const Size(64, 48)),
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Cancel'),
                ),
                TextButton(
                  style: TextButton.styleFrom(minimumSize: const Size(64, 48)),
                  onPressed: () => Navigator.of(context).pop(selected),
                  child: const Text('Lower it'),
                ),
              ],
            );
          },
        );
      },
    );
    if (chosen == null || chosen == _contract.gamingLimitMinutes) {
      return;
    }
    await _submit(_candidate(gamingLimitMinutes: chosen));
  }

  @override
  Widget build(BuildContext context) {
    final DisciplineContract contract = _contract;
    final List<String> sortedApps = contract.blockedApps.toList()
      ..sort(
        (String a, String b) =>
            _appDisplayName(a).compareTo(_appDisplayName(b)),
      );
    final List<String> sortedGamingApps = contract.gamingApps.toList()
      ..sort(
        (String a, String b) =>
            _appDisplayName(a).compareTo(_appDisplayName(b)),
      );
    return ListView(
      padding: const EdgeInsets.all(AppSpacing.lg),
      children: <Widget>[
        const Text('Locked settings', style: AppType.title),
        const SizedBox(height: AppSpacing.sm),
        const Text(
          'These rules can only become stricter until day '
          '$contractLengthDays ends.',
          style: AppType.bodySecondary,
        ),
        const SectionHeader(
          'Locked',
          icon: CustomIconName.lock,
          subtitle: 'Read only. Nothing here can weaken.',
        ),
        Column(
          children: <Widget>[
            RuleRow(label: 'Goal', value: contract.goal),
            RuleRow(label: 'Faith mode', value: contract.faithMode.label),
            if (contract.faithMode == FaithMode.islam)
              RuleRow(
                label: 'Calculation method',
                value:
                    '${contract.islamicMethod.label}, Asr factor '
                    '${contract.asrShadowFactor}',
              ),
            RuleRow(
              label: 'Period',
              value:
                  '${_dateLabel(contract.startDate)} – '
                  '${_dateLabel(contract.lastDay)}',
            ),
            RuleRow(label: 'Timezone', value: contract.timezoneId),
            RuleRow(
              label: 'Strictness',
              value:
                  '${contract.strictness}, '
                  '${strictnessLabel(contract.strictness)}',
            ),
            RuleRow(
              label: 'Seasonal observance',
              value: contract.seasonalObservance ? 'On' : 'Off',
            ),
            RuleRow(label: 'Policy version', value: '${contract.version}'),
            for (final DeepWorkBlock block in contract.deepWorkBlocks)
              RuleRow(
                label: block.label,
                value:
                    '${formatMinute12(block.startMinute)} – '
                    '${formatMinute12(block.endMinute)}'
                    ', ${formatDurationMinutes(block.durationMinutes)}',
              ),
            for (final String contact in contract.emergencyContacts)
              RuleRow(label: 'Emergency contact', value: contact),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        const Text(whitelistSummary, style: AppType.bodySecondary),
        const SectionHeader(
          'Blocked apps',
          icon: CustomIconName.lock,
          subtitle: 'Tap plus to add one. It cannot come off.',
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            if (sortedApps.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: AppSpacing.md),
                child: Text('No apps blocked.', style: AppType.bodySecondary),
              ),
            for (final String app in sortedApps)
              RuleRow(label: 'Blocked', value: _appDisplayName(app)),
            const SizedBox(height: AppSpacing.md),
            PlusAddButton(
              label: 'Add blocked app',
              onPressed: _busy ? null : _addBlockedApp,
            ),
          ],
        ),
        const SectionHeader(
          'Notification blocking',
          icon: CustomIconName.bellOff,
          subtitle: 'Windows can only grow.',
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            if (contract.notificationBlockWindows.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: AppSpacing.md),
                child: Text(
                  'No notification windows.',
                  style: AppType.bodySecondary,
                ),
              ),
            for (
              int i = 0;
              i < contract.notificationBlockWindows.length;
              i++
            ) ...<Widget>[
              RuleRow(
                label: contract.notificationBlockWindows[i].label.isEmpty
                    ? 'Window ${i + 1}'
                    : contract.notificationBlockWindows[i].label,
                value: blockWindowLabel(contract.notificationBlockWindows[i]),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: TextButton(
                        style: TextButton.styleFrom(
                          minimumSize: const Size(64, 48),
                        ),
                        onPressed: _busy
                            ? null
                            : () => _extendWindow(i, extendStart: true),
                        child: const Text('Start 30 min earlier'),
                      ),
                    ),
                    Expanded(
                      child: TextButton(
                        style: TextButton.styleFrom(
                          minimumSize: const Size(64, 48),
                        ),
                        onPressed: _busy
                            ? null
                            : () => _extendWindow(i, extendStart: false),
                        child: const Text('End 30 min later'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
        const SectionHeader(
          'Gaming',
          icon: CustomIconName.gamepad,
          subtitle: 'Limits can only go down.',
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            RuleRow(
              label: 'Daily limit',
              value: formatDurationMinutes(contract.gamingLimitMinutes),
            ),
            RuleRow(
              label: 'Weekly limit',
              value: formatDurationMinutes(contract.gamingWeeklyLimitMinutes),
            ),
            if (contract.gamingApps.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: AppSpacing.md),
                child: Text(
                  'No gaming apps categorised.',
                  style: AppType.bodySecondary,
                ),
              ),
            for (final String app in sortedGamingApps)
              RuleRow(label: 'Gaming', value: _appDisplayName(app)),
            const SizedBox(height: AppSpacing.md),
            PlusAddButton(
              label: 'Add gaming app',
              onPressed: _busy ? null : _addGamingApp,
            ),
            const SizedBox(height: AppSpacing.md),
            SecondaryButton(
              label: 'Lower daily gaming limit',
              onPressed: _busy ? null : _lowerGamingLimit,
            ),
            const SizedBox(height: AppSpacing.md),
            SecondaryButton(
              label: 'Lower weekly gaming limit',
              onPressed: _busy ? null : _lowerWeeklyGamingLimit,
            ),
          ],
        ),
        const SectionHeader(
          'Short video',
          icon: CustomIconName.shieldPlain,
          subtitle: 'Reels and Shorts.',
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            RuleRow(
              label: 'Reels / Shorts block',
              value: contract.blockShortVideo ? 'On' : 'Off',
            ),
            if (!contract.blockShortVideo) ...<Widget>[
              const SizedBox(height: AppSpacing.md),
              SecondaryButton(
                label: 'Enable short-video block',
                onPressed: _busy
                    ? null
                    : () => _submit(_candidate(blockShortVideo: true)),
              ),
            ],
          ],
        ),
        const SectionHeader(
          'Raise strictness',
          icon: CustomIconName.tightenUp,
          subtitle: 'Higher only. Never lower.',
        ),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: <Widget>[
            for (int level = contract.strictness + 1; level <= 5; level++)
              Semantics(
                button: true,
                enabled: !_busy,
                label:
                    'Raise strictness to level $level, '
                    '${strictnessLabel(level)}',
                child: Material(
                  color: AppColors.surface,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppRadii.sm),
                    side: const BorderSide(color: AppColors.border),
                  ),
                  child: InkWell(
                    onTap: _busy
                        ? null
                        : () => _submit(_candidate(strictness: level)),
                    borderRadius: BorderRadius.circular(AppRadii.sm),
                    child: Container(
                      height: 48,
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.lg,
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        'Level $level, ${strictnessLabel(level)}',
                        style: AppType.body.copyWith(
                          fontWeight: FontWeight.w600,
                          color: _busy
                              ? AppColors.textMuted
                              : AppColors.textPrimary,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            if (contract.strictness >= 5)
              const Text(
                'Already at maximum strictness.',
                style: AppType.bodySecondary,
              ),
          ],
        ),
        if (!contract.seasonalObservance) ...<Widget>[
          const SectionHeader(
            'Seasonal observance',
            icon: CustomIconName.calendar,
            subtitle: 'Once on, it stays on.',
          ),
          SecondaryButton(
            label: 'Enable ${contract.faithMode.seasonalLabel}',
            onPressed: _busy
                ? null
                : () => _submit(_candidate(seasonalObservance: true)),
          ),
        ],
        if (widget.auditExport != null) ...<Widget>[
          const SectionHeader(
            'Audit log',
            icon: CustomIconName.calculator,
            subtitle: 'Your own record, in full.',
          ),
          SecondaryButton(
            label: 'Copy audit log JSON',
            onPressed: () async {
              await Clipboard.setData(
                ClipboardData(text: widget.auditExport!()),
              );
              if (mounted) {
                showAppMessage(context, 'Audit log copied.');
              }
            },
          ),
        ],
        if (widget.onDeleteAccount != null) ...<Widget>[
          const SectionHeader(
            'Delete local data',
            icon: CustomIconName.shieldPlain,
            subtitle: 'Permanent. Read first.',
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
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
              const SizedBox(height: AppSpacing.md),
              AppTextField(
                controller: _deleteController,
                label: 'Type DELETE to confirm',
              ),
              const SizedBox(height: AppSpacing.md),
              SecondaryButton(
                label: 'Delete my local data permanently',
                onPressed: _busy
                    ? null
                    : () async {
                        if (_deleteController.text.trim() !=
                            deleteAccountPhrase) {
                          showAppMessage(
                            context,
                            'Type DELETE to confirm local data deletion.',
                          );
                          return;
                        }
                        setState(() => _busy = true);
                        final String? failure = await widget.onDeleteAccount!();
                        if (!mounted) {
                          return;
                        }
                        setState(() => _busy = false);
                        if (failure != null) {
                          showAppMessage(context, failure);
                        }
                      },
              ),
            ],
          ),
        ],
        const SizedBox(height: AppSpacing.huge),
      ],
    );
  }

  String _dateLabel(DateTime date) {
    final String month = date.month.toString().padLeft(2, '0');
    final String day = date.day.toString().padLeft(2, '0');
    return '${date.year}-$month-$day';
  }
}
