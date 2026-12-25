/// The signed contract: read-only rules plus tighten-only actions.
///
/// This screen deliberately contains no weakening control of any kind —
/// no remove, no reduce, no pause, no reset. Every action builds a
/// candidate contract, runs it through the ratchet validator, and only
/// then hands it to the app root for persistence and backend sync.
///
/// Layout (Nur): one clean list of sections — symbol, title, grey
/// current-value subtitle, chevron, hairline. Each section opens its
/// own page (page inside page) where the full values live and the one
/// tighten action is labelled in words, never a bare plus button.
/// Nothing is mixed on the list page, so it is always clear which
/// section a rule belongs to and how it can be tightened.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../data/contract_store.dart';
import '../domain/anchors.dart';
import '../domain/contract.dart';
import '../domain/ratchet.dart';
import '../domain/rules_export.dart';
import '../foundation/constants.dart';
import '../foundation/custom_icons.dart';
import '../foundation/tokens.dart';
import '../foundation/widgets.dart';
import 'rules_transfer_widgets.dart';
import 'scroll_plan_widgets.dart';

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
    this.platform,
  });

  /// The current signed contract.
  final DisciplineContract contract;

  /// Tightening handler owned by the app root.
  final TightenCallback onTighten;

  /// Native bridge to mark blocked apps not installed on this
  /// phone. Null = unknown, rows show no warning either way.
  final BlockerPlatform? platform;

  @override
  State<ContractScreen> createState() => _ContractScreenState();
}

class _ContractScreenState extends State<ContractScreen> {
  /// Live contract for the pushed detail pages. A pushed route does
  /// not rebuild when this screen's [ContractScreen.contract] prop
  /// changes after a tightening, so the pages listen to this instead
  /// and always show the current values, never a stale snapshot.
  late final ValueNotifier<DisciplineContract> _liveContract =
      ValueNotifier<DisciplineContract>(widget.contract);

  /// Busy flag shared with the detail pages, so their buttons
  /// disable while a tightening is being saved.
  final ValueNotifier<bool> _busy = ValueNotifier<bool>(false);

  /// Installed apps by package (real label + icon); null until
  /// known, so rows show no not-installed warning either way.
  final ValueNotifier<Map<String, InstalledApp>?> _installedApps =
      ValueNotifier<Map<String, InstalledApp>?>(null);

  @override
  void initState() {
    super.initState();
    _loadInstalled();
  }

  @override
  void didUpdateWidget(ContractScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.contract, oldWidget.contract)) {
      _liveContract.value = widget.contract;
    }
  }

  @override
  void dispose() {
    _liveContract.dispose();
    _busy.dispose();
    _installedApps.dispose();
    super.dispose();
  }

  Future<void> _loadInstalled() async {
    final BlockerPlatform? platform = widget.platform;
    if (platform == null) return;
    try {
      final List<InstalledApp> apps = await platform.getInstalledApps();
      if (!mounted || apps.isEmpty) return;
      _installedApps.value = <String, InstalledApp>{
        for (final InstalledApp app in apps) app.packageName: app,
      };
    } on ContractStoreException {
      // Unknown stays unknown: no warning shown.
    }
  }

  DisciplineContract get _contract => widget.contract;

  /// Real installed label when known; otherwise a readable name
  /// derived from the package. Never the raw package on screen.
  String _appDisplayName(String packageName) {
    final String? label = _installedApps.value?[packageName]?.label;
    if (label != null && label.trim().isNotEmpty) return label.trim();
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

  /// Validates and submits a tightening. [pageContext] is the
  /// context of the page the action was tapped on (a detail page,
  /// or this list), so the result message appears on that page.
  Future<void> _submit(
    BuildContext pageContext,
    DisciplineContract candidate, {
    String? successMessage,
  }) async {
    final RatchetResult result = validateTightening(_contract, candidate);
    if (result.isRejected) {
      if (pageContext.mounted) {
        showAppMessage(pageContext, result.summary);
      }
      return;
    }
    _busy.value = true;
    final String? failure = await widget.onTighten(candidate);
    if (!mounted) {
      return;
    }
    _busy.value = false;
    if (pageContext.mounted) {
      showAppMessage(
        pageContext,
        failure ??
            successMessage ??
            'Contract tightened. Version ${candidate.version}.',
      );
    }
  }

  DisciplineContract _candidate({
    Set<String>? blockedApps,
    int? gamingLimitMinutes,
    Set<String>? gamingApps,
    int? gamingWeeklyLimitMinutes,
    bool? blockShortVideo,
    ScrollPlan? scrollPlan,
    Set<String>? blockedWebsites,
    UnlockTask? unlockTask,
    int? delaySeconds,
    int? reelsDailyLimit,
    int? socialDailyLimitMinutes,
    List<BlockWindow>? notificationBlockWindows,
    List<BlockWindow>? customLockWindows,
    int? strictness,
    bool? seasonalObservance,
    List<String>? emergencyContacts,
  }) {
    return _contract.copyWith(
      blockedApps: blockedApps,
      gamingLimitMinutes: gamingLimitMinutes,
      gamingApps: gamingApps,
      gamingWeeklyLimitMinutes: gamingWeeklyLimitMinutes,
      blockShortVideo: blockShortVideo,
      scrollPlan: scrollPlan,
      blockedWebsites: blockedWebsites,
      unlockTask: unlockTask,
      delaySeconds: delaySeconds,
      reelsDailyLimit: reelsDailyLimit,
      socialDailyLimitMinutes: socialDailyLimitMinutes,
      notificationBlockWindows: notificationBlockWindows,
      customLockWindows: customLockWindows,
      strictness: strictness,
      seasonalObservance: seasonalObservance,
      emergencyContacts: emergencyContacts,
      version: _contract.version + 1,
    );
  }

  Future<void> _addBlockedApp(BuildContext pageContext) =>
      _addApp(pageContext, gaming: false);

  /// Emergency contacts are safety, not lock (owner decision):
  /// numbers may change after signing. Max 2, two different
  /// people, valid numbers — enforced again by the ratchet.
  Future<void> _editEmergencyContacts() async {
    if (_busy.value) return;
    final List<String>? contacts = await Navigator.of(context)
        .push<List<String>>(
          MaterialPageRoute<List<String>>(
            builder: (BuildContext context) =>
                _EmergencyContactsPage(initial: _contract.emergencyContacts),
          ),
        );
    if (contacts == null || !mounted) return;
    if (contacts.join(',') == _contract.emergencyContacts.join(',')) {
      return;
    }
    await _submit(
      context,
      _candidate(emergencyContacts: contacts),
      successMessage: 'Emergency contacts updated.',
    );
  }

  Future<void> _addGamingApp(BuildContext pageContext) =>
      _addApp(pageContext, gaming: true);

  /// Phone app selection only (Nur): no typed package names.
  /// System essentials never show in the picker at all.
  Future<void> _addApp(BuildContext pageContext, {required bool gaming}) async {
    final BlockerPlatform? platform = widget.platform;
    if (platform == null) {
      showAppMessage(pageContext, 'App list is not available here.');
      return;
    }
    final List<InstalledApp> all = await platform.getInstalledApps();
    if (!pageContext.mounted) return;
    final Set<String> already = gaming
        ? _contract.gamingApps
        : _contract.blockedApps;
    final List<InstalledApp> apps = all
        .where(
          (InstalledApp app) =>
              !isProtectedPackage(app.packageName) &&
              !already.contains(app.packageName),
        )
        .toList();
    if (apps.isEmpty) {
      showAppMessage(pageContext, 'No more apps to add from this phone.');
      return;
    }
    String query = '';
    final String? picked = await showModalBottomSheet<String>(
      context: pageContext,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadii.xl)),
      ),
      builder: (BuildContext sheetContext) {
        return StatefulBuilder(
          builder: (BuildContext context, StateSetter setSheetState) {
            final String q = query.trim().toLowerCase();
            final List<InstalledApp> visible = apps
                .where(
                  (InstalledApp app) =>
                      q.isEmpty || app.label.toLowerCase().contains(q),
                )
                .toList();
            return SafeArea(
              child: Padding(
                padding: EdgeInsets.only(
                  left: AppSpacing.xl,
                  right: AppSpacing.xl,
                  top: AppSpacing.xl,
                  bottom:
                      MediaQuery.of(context).viewInsets.bottom + AppSpacing.xl,
                ),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(context).height * 0.88,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        gaming ? 'Add gaming app' : 'Block another app',
                        style: AppType.sectionTitle,
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      const Text(
                        'Choose from apps on your phone. '
                        'This cannot be undone during the contract.',
                        style: AppType.bodySecondary,
                      ),
                      const SizedBox(height: AppSpacing.lg),
                      TextField(
                        decoration: const InputDecoration(
                          hintText: 'Search apps',
                          prefixIcon: Icon(
                            Icons.search,
                            color: AppColors.textMuted,
                          ),
                        ),
                        onChanged: (String value) =>
                            setSheetState(() => query = value),
                      ),
                      const SizedBox(height: AppSpacing.md),
                      Flexible(
                        child: visible.isEmpty
                            ? const Padding(
                                padding: EdgeInsets.symmetric(
                                  vertical: AppSpacing.xl,
                                ),
                                child: Text(
                                  'No app matches your search.',
                                  style: AppType.bodySecondary,
                                ),
                              )
                            : ListView.builder(
                                shrinkWrap: true,
                                itemCount: visible.length,
                                itemBuilder: (BuildContext context, int i) {
                                  final InstalledApp app = visible[i];
                                  return Material(
                                    color: Colors.transparent,
                                    child: InkWell(
                                      onTap: () =>
                                          Navigator.of(sheetContext)
                                              .pop(app.packageName),
                                      child: Container(
                                        constraints: const BoxConstraints(
                                          minHeight: 56,
                                        ),
                                        alignment: Alignment.centerLeft,
                                        decoration: const BoxDecoration(
                                          border: Border(
                                            bottom: BorderSide(
                                              color: AppColors.border,
                                              width: 0.7,
                                            ),
                                          ),
                                        ),
                                        child: Text(
                                          app.label,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: AppType.body.copyWith(
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
    if (picked == null || !pageContext.mounted) return;
    final String normalised = picked.toLowerCase();
    if (isProtectedPackage(normalised)) return;
    if (gaming) {
      await _submit(
        pageContext,
        _candidate(gamingApps: <String>{..._contract.gamingApps, normalised}),
      );
      return;
    }
    await _submit(
      pageContext,
      _candidate(blockedApps: <String>{..._contract.blockedApps, normalised}),
    );
  }

  Future<void> _extendWindow(
    BuildContext pageContext,
    int index, {
    required bool extendStart,
  }) async {
    final List<BlockWindow> windows = List<BlockWindow>.of(
      _contract.notificationBlockWindows,
    );
    final BlockWindow window = windows[index];
    final BlockWindow extended;
    if (extendStart) {
      if (window.startMinute == 0 && !window.isOvernight) {
        showAppMessage(pageContext, 'This window already starts at midnight.');
        return;
      }
      extended = BlockWindow(
        startMinute: normaliseMinute(window.startMinute - 30),
        endMinute: window.endMinute,
        label: window.label,
      );
    } else {
      if (window.endMinute == minutesPerDay) {
        showAppMessage(pageContext, 'This window already ends at midnight.');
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
    await _submit(pageContext, _candidate(notificationBlockWindows: windows));
  }

  /// My lock time (Nur): add a daily window, round clock.
  /// Tighten-only: add/extend, never remove or shrink.
  Future<void> _addCustomLockWindow(BuildContext pageContext) async {
    int start = 19 * 60;
    int end = 20 * 60;
    final BlockWindow? chosen = await showDialog<BlockWindow>(
      context: pageContext,
      builder: (BuildContext context) {
        return StatefulBuilder(
          builder: (BuildContext context, StateSetter setDialogState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadii.md),
              ),
              title: const Text(
                'Add my lock time',
                style: AppType.sectionTitle,
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text(
                    'Every day. Whole phone locks and stays '
                    'silent. Only emergency calls come through. '
                    'This can only grow later.',
                    style: AppType.bodySecondary,
                  ),
                  const SizedBox(height: AppSpacing.md),
                  TimePickerRow(
                    label: 'Starts at',
                    minuteOfDay: start,
                    onChanged: (int minute) {
                      setDialogState(() => start = minute);
                    },
                  ),
                  const SizedBox(height: AppSpacing.md),
                  TimePickerRow(
                    label: 'Ends at',
                    minuteOfDay: end,
                    onChanged: (int minute) {
                      setDialogState(() => end = minute);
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
                  onPressed: () => Navigator.of(context).pop(
                    BlockWindow(
                      startMinute: start,
                      endMinute: end,
                      label: 'My lock time',
                    ),
                  ),
                  child: const Text('Add it'),
                ),
              ],
            );
          },
        );
      },
    );
    if (chosen == null || !pageContext.mounted) return;
    if (chosen.isFullDay ||
        chosen.durationMinutes < 15 ||
        chosen.durationMinutes > 12 * 60) {
      showAppMessage(pageContext, 'My lock time: 15 minutes to 12 hours.');
      return;
    }
    if (_contract.customLockWindows.contains(chosen)) {
      showAppMessage(pageContext, 'This time is already added.');
      return;
    }
    await _submit(
      pageContext,
      _candidate(
        customLockWindows: <BlockWindow>[
          ..._contract.customLockWindows,
          chosen,
        ],
      ),
      successMessage: 'My lock time added.',
    );
  }

  Future<void> _extendCustomLockWindow(
    BuildContext pageContext,
    int index, {
    required bool extendStart,
  }) async {
    final List<BlockWindow> windows = List<BlockWindow>.of(
      _contract.customLockWindows,
    );
    final BlockWindow window = windows[index];
    final BlockWindow extended = extendStart
        ? BlockWindow(
            startMinute: normaliseMinute(window.startMinute - 30),
            endMinute: window.endMinute,
            label: window.label,
          )
        : BlockWindow(
            startMinute: window.startMinute,
            endMinute: window.endMinute + 30 > minutesPerDay
                ? minutesPerDay
                : window.endMinute + 30,
            label: window.label,
          );
    if (extended.durationMinutes > 12 * 60) {
      showAppMessage(pageContext, 'My lock time max 12 hours.');
      return;
    }
    windows[index] = extended;
    await _submit(
      pageContext,
      _candidate(customLockWindows: windows),
      successMessage: 'My lock time extended.',
    );
  }

  Future<void> _lowerWeeklyGamingLimit(BuildContext pageContext) async {
    if (_contract.gamingWeeklyLimitMinutes == 0) {
      showAppMessage(pageContext, 'Weekly gaming is already fully blocked.');
      return;
    }
    int selected = _contract.gamingWeeklyLimitMinutes;
    final int? chosen = await showDialog<int>(
      context: pageContext,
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
    if (chosen == null ||
        chosen == _contract.gamingWeeklyLimitMinutes ||
        !pageContext.mounted) {
      return;
    }
    await _submit(
      pageContext,
      _candidate(
        gamingWeeklyLimitMinutes: chosen,
        gamingLimitMinutes: chosen < _contract.gamingLimitMinutes
            ? chosen
            : null,
      ),
    );
  }

  Future<void> _lowerGamingLimit(BuildContext pageContext) async {
    if (_contract.gamingLimitMinutes == 0) {
      showAppMessage(pageContext, 'Gaming is already fully blocked.');
      return;
    }
    int selected = _contract.gamingLimitMinutes;
    final int? chosen = await showDialog<int>(
      context: pageContext,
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
    if (chosen == null ||
        chosen == _contract.gamingLimitMinutes ||
        !pageContext.mounted) {
      return;
    }
    await _submit(pageContext, _candidate(gamingLimitMinutes: chosen));
  }

  /// Opens one section's own page. The page rebuilds from the live
  /// contract, so a tightening made inside it shows at once.
  void _openSection({
    required CustomIconName icon,
    required String title,
    required String subtitle,
    required List<Widget> Function(
      BuildContext pageContext,
      DisciplineContract contract,
      bool busy,
    )
    children,
  }) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (BuildContext pageContext) {
          return AnimatedBuilder(
            animation: Listenable.merge(<Listenable>[
              _liveContract,
              _busy,
              _installedApps,
            ]),
            builder: (BuildContext context, Widget? _) {
              return DetailPage(
                icon: icon,
                title: title,
                subtitle: subtitle,
                children: children(context, _liveContract.value, _busy.value),
              );
            },
          );
        },
      ),
    );
  }

  /// Small heading inside a detail page, for a named sub-section.
  Widget _subhead(String text) {
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.xl, bottom: AppSpacing.sm),
      child: Text(text, style: AppType.sectionTitle),
    );
  }

  /// Plain empty-state line inside a detail page.
  Widget _emptyLine(String text) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
      child: Text(text, style: AppType.bodySecondary),
    );
  }

  /// App row with the real phone icon and label (Nur); letter
  /// circle fallback when the app is not installed / no icon.
  Widget _appRow(String label, String packageName, {String? note}) {
    final String name = _appDisplayName(packageName);
    final String? iconBase64 = _installedApps.value?[packageName]?.iconBase64;
    Uint8List? bytes;
    if (iconBase64 != null && iconBase64.isNotEmpty) {
      try {
        bytes = base64Decode(iconBase64);
      } on FormatException {
        bytes = null;
      }
    }
    return Container(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.border, width: 0.7)),
      ),
      child: Row(
        children: <Widget>[
          if (bytes != null)
            Image.memory(bytes, width: 36, height: 36)
          else
            Container(
              width: 36,
              height: 36,
              alignment: Alignment.center,
              decoration: const BoxDecoration(
                color: AppColors.surfaceRaised,
                shape: BoxShape.circle,
              ),
              child: Text(
                name.isEmpty ? '?' : name[0].toUpperCase(),
                style: AppType.sectionTitle,
              ),
            ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(name, style: AppType.body),
                Text(note ?? label, style: AppType.bodySecondary),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<String> _sortedApps(Set<String> apps) {
    return apps.toList()..sort(
      (String a, String b) => _appDisplayName(a).compareTo(_appDisplayName(b)),
    );
  }

  String _dateLabel(DateTime date) {
    final String month = date.month.toString().padLeft(2, '0');
    final String day = date.day.toString().padLeft(2, '0');
    return '${date.year}-$month-$day';
  }

  @override
  Widget build(BuildContext context) {
    final DisciplineContract contract = _contract;
    final int blockedCount = contract.blockedApps.length;
    final int windowCount = contract.notificationBlockWindows.length;
    final int deepWorkCount = contract.deepWorkBlocks.length;
    return ListView(
      padding: const EdgeInsets.all(AppSpacing.lg),
      children: <Widget>[
        const Text('Locked settings', style: AppType.title),
        const SizedBox(height: AppSpacing.sm),
        const Text(
          'Tap a section to see its rules. Rules can only become '
          'stricter until day $contractLengthDays ends.',
          style: AppType.bodySecondary,
        ),
        const SizedBox(height: AppSpacing.md),
        SettingsRow(
          icon: CustomIconName.flag,
          title: 'Contract rules',
          subtitle: contract.goal,
          locked: true,
          onTap: () => _openSection(
            icon: CustomIconName.flag,
            title: 'Contract rules',
            subtitle: 'Read only. Nothing here can weaken.',
            children: _contractRulesChildren,
          ),
        ),
        SettingsRow(
          icon: CustomIconName.lock,
          title: 'Blocked apps',
          subtitle:
              '${blockedCount == 0 ? 'No apps blocked' : '$blockedCount '
                        '${blockedCount == 1 ? 'app' : 'apps'} blocked'}'
              ', short video ${contract.blockShortVideo ? 'on' : 'off'}',
          locked: true,
          onTap: () => _openSection(
            icon: CustomIconName.lock,
            title: 'Blocked apps',
            subtitle: 'You can block more apps. None can come off.',
            children: _blockedAppsChildren,
          ),
        ),
        SettingsRow(
          icon: CustomIconName.lock,
          title: 'Blocked websites',
          subtitle: contract.blockedWebsites.isEmpty
              ? 'No websites blocked'
              : '${contract.blockedWebsites.length} blocked, '
                    'unlock task: ${contract.unlockTask.label}',
          locked: true,
          onTap: () => _openSection(
            icon: CustomIconName.lock,
            title: 'Blocked websites',
            subtitle: 'Add sites only. None can come off.',
            children: _websiteChildren,
          ),
        ),
        SettingsRow(
          icon: CustomIconName.gamepad,
          title: 'Gaming',
          subtitle:
              '${formatDurationMinutes(contract.gamingLimitMinutes)} a day, '
              '${formatDurationMinutes(contract.gamingWeeklyLimitMinutes)} '
              'a week',
          locked: true,
          onTap: () => _openSection(
            icon: CustomIconName.gamepad,
            title: 'Gaming',
            subtitle: 'Limits can only go down.',
            children: _gamingChildren,
          ),
        ),
        SettingsRow(
          icon: CustomIconName.bellOff,
          title: 'Notification windows',
          subtitle: windowCount == 0
              ? 'No windows'
              : windowCount == 1
              ? blockWindowLabel(contract.notificationBlockWindows.first)
              : '$windowCount windows',
          locked: true,
          onTap: () => _openSection(
            icon: CustomIconName.bellOff,
            title: 'Notification windows',
            subtitle: 'Windows can only grow, 30 minutes at a time.',
            children: _notificationChildren,
          ),
        ),
        SettingsRow(
          icon: CustomIconName.timer,
          title: 'Deep work',
          subtitle: deepWorkCount == 0
              ? 'No deep work blocks'
              : deepWorkCount == 1
              ? '${formatMinute12(contract.deepWorkBlocks.first.startMinute)}'
                    ' – '
                    '${formatMinute12(contract.deepWorkBlocks.first.endMinute)}'
              : '$deepWorkCount blocks',
          locked: true,
          onTap: () => _openSection(
            icon: CustomIconName.timer,
            title: 'Deep work',
            subtitle: 'Locked at signing. These blocks cannot change.',
            children: _deepWorkChildren,
          ),
        ),
        SettingsRow(
          icon: CustomIconName.lock,
          title: 'My lock time',
          subtitle: contract.customLockWindows.isEmpty
              ? 'Not added yet. Your own daily lock.'
              : contract.customLockWindows.length == 1
              ? '${blockWindowLabel(contract.customLockWindows.first)}'
                    ', every day'
              : '${contract.customLockWindows.length} windows, every day',
          locked: true,
          onTap: () => _openSection(
            icon: CustomIconName.lock,
            title: 'My lock time',
            subtitle: 'Your own lock, every day. Add or extend only.',
            children: _customLockChildren,
          ),
        ),
        SettingsRow(
          icon: CustomIconName.tightenUp,
          title: 'Strictness',
          subtitle:
              'Level ${contract.strictness}, '
              '${strictnessLabel(contract.strictness)}',
          locked: true,
          onTap: () => _openSection(
            icon: CustomIconName.tightenUp,
            title: 'Strictness',
            subtitle: 'Higher only. Never lower.',
            children: _strictnessChildren,
          ),
        ),
        SettingsRow(
          icon: CustomIconName.layers,
          title: 'Export / import rules',
          subtitle: 'Copy or share your rules. Import can only tighten',
          locked: true,
          onTap: () => _openSection(
            icon: CustomIconName.layers,
            title: 'Export / import rules',
            subtitle: 'Rules only, nothing personal.',
            children: _rulesTransferChildren,
          ),
        ),
        SettingsRow(
          icon: CustomIconName.phone,
          title: 'Emergency contacts',
          subtitle: contract.emergencyContacts.isEmpty
              ? 'Not added yet'
              : contract.emergencyContacts.join(', '),
          last: true,
          onTap: _editEmergencyContacts,
        ),
        const SizedBox(height: AppSpacing.huge),
      ],
    );
  }

  /// Contract rules page: the signed values, read only, plus the
  /// one word-labelled action that belongs to the contract itself
  /// (seasonal observance). Reports live in Analytics, security
  /// and deletion live in Blocker (Nur regroup).
  List<Widget> _contractRulesChildren(
    BuildContext pageContext,
    DisciplineContract contract,
    bool busy,
  ) {
    return <Widget>[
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
            'Level ${contract.strictness}, '
            '${strictnessLabel(contract.strictness)}',
      ),
      RuleRow(
        label: 'Seasonal observance',
        value: contract.seasonalObservance ? 'On' : 'Off',
      ),
      RuleRow(
        label: 'Delay to open',
        value: delayLabel(contract.delaySeconds),
      ),
      RuleRow(label: 'Policy version', value: '${contract.version}'),
      if (!contract.seasonalObservance) ...<Widget>[
        _subhead('Seasonal observance'),
        const Text('Once on, it stays on.', style: AppType.bodySecondary),
        const SizedBox(height: AppSpacing.md),
        SecondaryButton(
          label: 'Enable ${contract.faithMode.seasonalLabel}',
          onPressed: busy
              ? null
              : () =>
                    _submit(pageContext, _candidate(seasonalObservance: true)),
        ),
      ],
    ];
  }

  /// Blocked apps page: every blocked app, the word-labelled add
  /// action, and the short-video block that belongs with blocking.
  List<Widget> _blockedAppsChildren(
    BuildContext pageContext,
    DisciplineContract contract,
    bool busy,
  ) {
    final List<String> sortedApps = _sortedApps(contract.blockedApps);
    final Map<String, InstalledApp>? installed = _installedApps.value;
    return <Widget>[
      if (sortedApps.isEmpty) _emptyLine('No apps blocked.'),
      for (final String app in sortedApps)
        _appRow(
          'Blocked app',
          app,
          note: installed != null && !installed.containsKey(app)
              ? 'Not installed on this phone'
              : null,
        ),
      const SizedBox(height: AppSpacing.lg),
      PrimaryButton(
        label: 'Add blocked app',
        busy: busy,
        onPressed: busy ? null : () => _addBlockedApp(pageContext),
      ),
      _subhead('Delay to open'),
      RuleRow(
        label: 'Breathing wait before a blocked app opens',
        value: delayLabel(contract.delaySeconds),
      ),
      if (contract.delaySeconds == 0)
        const Text(
          'Hard block: blocked apps never open. A delay plan '
          'is chosen before signing; it cannot be added now, '
          'because that would weaken your contract.',
          style: AppType.bodySecondary,
        )
      else ...<Widget>[
        const Text(
          'The wait can only get longer. Prayer, deep work, '
          'my lock time and night lock never open this way.',
          style: AppType.bodySecondary,
        ),
        const SizedBox(height: AppSpacing.md),
        for (final int option in delaySecondOptions)
          if (option > contract.delaySeconds) ...<Widget>[
            SecondaryButton(
              label: 'Make the wait $option seconds',
              onPressed: busy
                  ? null
                  : () => _submit(
                      pageContext,
                      _candidate(delaySeconds: option),
                      successMessage:
                          'Delay is now $option seconds.',
                    ),
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
      ],
      _subhead('Short video'),
      RuleRow(
        label: 'Reels / Shorts block',
        value: contract.blockShortVideo ? 'On' : 'Off',
      ),
      if (contract.blockShortVideo) ...<Widget>[
        const SizedBox(height: AppSpacing.lg),
        const AnimatedScrollHero(),
        const SizedBox(height: AppSpacing.lg),
        const Text('Scroll plan', style: AppType.sectionHeader),
        const SizedBox(height: AppSpacing.sm),
        const Text(
          'Plan can only get stricter. Locked plans cannot '
          'come back.',
          style: AppType.bodySecondary,
        ),
        const SizedBox(height: AppSpacing.md),
        ScrollPlanCards(
          selected: contract.scrollPlan,
          minRank: contract.scrollPlan.rank,
          onTap: (ScrollPlan plan) {
            if (!busy && plan != contract.scrollPlan) {
              _submit(pageContext, _candidate(scrollPlan: plan));
            }
          },
        ),
        const SizedBox(height: AppSpacing.lg),
        RuleRow(
          label: 'Daily reels limit',
          value: contract.reelsDailyLimit == 0
              ? 'No limit'
              : '${contract.reelsDailyLimit} scrolls a day',
        ),
        for (final int limit in const <int>[50, 20, 10, 5])
          if (contract.reelsDailyLimit == 0 || limit < contract.reelsDailyLimit)
            SecondaryButton(
              label: 'Lower daily reels limit to $limit',
              onPressed: busy
                  ? null
                  : () => _submit(
                      pageContext,
                      _candidate(reelsDailyLimit: limit),
                      successMessage: 'Daily reels limit is now $limit.',
                    ),
            ),
        RuleRow(
          label: 'Social time a day',
          value: contract.socialDailyLimitMinutes == 0
              ? 'No limit'
              : '${formatDurationMinutes(contract.socialDailyLimitMinutes)} '
                    'across blocked social apps',
        ),
        for (final int limit in const <int>[120, 60, 30, 15])
          if (contract.socialDailyLimitMinutes == 0 ||
              limit < contract.socialDailyLimitMinutes)
            SecondaryButton(
              label: 'Lower social time to ${formatDurationMinutes(limit)}',
              onPressed: busy
                  ? null
                  : () => _submit(
                      pageContext,
                      _candidate(socialDailyLimitMinutes: limit),
                      successMessage:
                          'Social time is now '
                          '${formatDurationMinutes(limit)} a day.',
                    ),
            ),
      ],
      if (!contract.blockShortVideo) ...<Widget>[
        const SizedBox(height: AppSpacing.md),
        SecondaryButton(
          label: 'Enable short-video block',
          onPressed: busy
              ? null
              : () => _submit(pageContext, _candidate(blockShortVideo: true)),
        ),
      ],
    ];
  }

  final TextEditingController _websiteController = TextEditingController();

  /// Export / import page: export is rules-only text; import
  /// merges tighten-only and still passes the ratchet in
  /// [_submit], so it can never weaken the signed contract.
  List<Widget> _rulesTransferChildren(
    BuildContext pageContext,
    DisciplineContract contract,
    bool busy,
  ) {
    return <Widget>[
      const Text('Export', style: AppType.sectionHeader),
      const SizedBox(height: AppSpacing.sm),
      ExportRulesSection(contract: contract, platform: widget.platform),
      _subhead('Import'),
      ImportRulesSection(
        explanation:
            'Paste rules exported from Military Proton. Import '
            'here can only make this contract stricter: more '
            'blocked apps, lower limits, longer delay. Faith, '
            'deep work and always-allowed apps never change.',
        buttonLabel: 'Import and tighten',
        onImport: (ImportedRules rules) async {
          final DisciplineContract candidate;
          try {
            candidate = mergeImportedRules(_contract, rules);
          } on ArgumentError catch (error) {
            return 'Those rules do not fit this contract: '
                '${error.message}';
          }
          final RatchetResult check = validateTightening(
            _contract,
            candidate,
          );
          if (check.isRejected) return check.summary;
          await _submit(
            pageContext,
            candidate,
            successMessage:
                'Rules imported. Contract tightened to '
                'version ${candidate.version}.',
          );
          return null;
        },
      ),
    ];
  }

  List<Widget> _websiteChildren(
    BuildContext pageContext,
    DisciplineContract contract,
    bool busy,
  ) {
    final List<String> sites = contract.blockedWebsites.toList()..sort();
    return <Widget>[
      const Text(
        'youtube.com/shorts blocks only Shorts. '
        'facebook.com blocks the whole site in browsers.',
        style: AppType.bodySecondary,
      ),
      const SizedBox(height: AppSpacing.md),
      if (sites.isEmpty) _emptyLine('No websites blocked.'),
      for (final String site in sites)
        RuleRow(label: 'Blocked website', value: site),
      TextField(
        controller: _websiteController,
        keyboardType: TextInputType.url,
        decoration: const InputDecoration(
          labelText: 'Website',
          hintText: 'youtube.com/shorts',
        ),
      ),
      const SizedBox(height: AppSpacing.md),
      PrimaryButton(
        label: 'Add blocked website',
        busy: busy,
        onPressed: busy
            ? null
            : () {
                final String? site = normalizeBlockedWebsite(
                  _websiteController.text,
                );
                if (site == null) {
                  showAppMessage(
                    pageContext,
                    'Write a real website, like youtube.com/shorts.',
                  );
                  return;
                }
                _websiteController.clear();
                _submit(
                  pageContext,
                  _candidate(
                    blockedWebsites: <String>{
                      ...contract.blockedWebsites,
                      site,
                    },
                  ),
                  successMessage: '$site blocked.',
                );
              },
      ),
      _subhead('Unlock task'),
      RuleRow(label: 'Chosen unlock task', value: contract.unlockTask.label),
      for (final UnlockTask task in UnlockTask.values)
        if (task.rank > contract.unlockTask.rank)
          SecondaryButton(
            label: 'Make unlock task: ${task.label}',
            onPressed: busy
                ? null
                : () => _submit(
                    pageContext,
                    _candidate(unlockTask: task),
                    successMessage: 'Unlock task is now ${task.label}.',
                  ),
          ),
    ];
  }

  /// Gaming page: both limits, the categorised apps, and the three
  /// word-labelled tighten actions.
  List<Widget> _gamingChildren(
    BuildContext pageContext,
    DisciplineContract contract,
    bool busy,
  ) {
    final List<String> sortedGamingApps = _sortedApps(contract.gamingApps);
    return <Widget>[
      RuleRow(
        label: 'Daily limit',
        value: formatDurationMinutes(contract.gamingLimitMinutes),
      ),
      RuleRow(
        label: 'Weekly limit',
        value: formatDurationMinutes(contract.gamingWeeklyLimitMinutes),
      ),
      if (sortedGamingApps.isEmpty) _emptyLine('No gaming apps categorised.'),
      for (final String app in sortedGamingApps) _appRow('Gaming app', app),
      const SizedBox(height: AppSpacing.lg),
      PrimaryButton(
        label: 'Add gaming app',
        busy: busy,
        onPressed: busy ? null : () => _addGamingApp(pageContext),
      ),
      const SizedBox(height: AppSpacing.md),
      SecondaryButton(
        label: 'Lower daily gaming limit',
        onPressed: busy ? null : () => _lowerGamingLimit(pageContext),
      ),
      const SizedBox(height: AppSpacing.md),
      SecondaryButton(
        label: 'Lower weekly gaming limit',
        onPressed: busy ? null : () => _lowerWeeklyGamingLimit(pageContext),
      ),
    ];
  }

  /// Notification windows page: each window with its two
  /// word-labelled extend actions.
  List<Widget> _notificationChildren(
    BuildContext pageContext,
    DisciplineContract contract,
    bool busy,
  ) {
    final List<BlockWindow> windows = contract.notificationBlockWindows;
    return <Widget>[
      if (windows.isEmpty) _emptyLine('No notification windows.'),
      for (int i = 0; i < windows.length; i++) ...<Widget>[
        RuleRow(
          label: windows[i].label.isEmpty
              ? 'Window ${i + 1}'
              : windows[i].label,
          value: blockWindowLabel(windows[i]),
        ),
        const SizedBox(height: AppSpacing.md),
        SecondaryButton(
          label: 'Extend window, start 30 min earlier',
          onPressed: busy
              ? null
              : () => _extendWindow(pageContext, i, extendStart: true),
        ),
        const SizedBox(height: AppSpacing.md),
        SecondaryButton(
          label: 'Extend window, end 30 min later',
          onPressed: busy
              ? null
              : () => _extendWindow(pageContext, i, extendStart: false),
        ),
        if (i < windows.length - 1) const SizedBox(height: AppSpacing.xl),
      ],
    ];
  }

  /// Deep work page: the signed blocks, read only. The ratchet
  /// rejects any change to them, so there is no action here.
  List<Widget> _deepWorkChildren(
    BuildContext pageContext,
    DisciplineContract contract,
    bool busy,
  ) {
    return <Widget>[
      if (contract.deepWorkBlocks.isEmpty) _emptyLine('No deep work blocks.'),
      for (final DeepWorkBlock block in contract.deepWorkBlocks)
        RuleRow(
          label: block.label,
          value:
              '${formatMinute12(block.startMinute)} – '
              '${formatMinute12(block.endMinute)}'
              ', ${formatDurationMinutes(block.durationMinutes)}',
        ),
      const Padding(
        padding: EdgeInsets.only(top: AppSpacing.md),
        child: Text(
          'Deep work blocks were locked when you signed. '
          'They cannot be changed during the contract.',
          style: AppType.bodySecondary,
        ),
      ),
    ];
  }

  /// My lock time page (Nur): daily windows, overlap warnings,
  /// add/extend in words. Prayer wins overlap; deep work and
  /// night lock together cleanly.
  List<Widget> _customLockChildren(
    BuildContext pageContext,
    DisciplineContract contract,
    bool busy,
  ) {
    final AnchorSchedule schedule = scheduleFor(contract, DateTime.now());
    List<String> warningsFor(BlockWindow window) {
      return customLockOverlapWarnings(
        window,
        deepWorkBlocks: contract.deepWorkBlocks,
        anchorWindows: <(String, BlockWindow)>[
          for (final Anchor anchor in schedule.requiredAnchors)
            (
              anchor.name,
              BlockWindow(
                startMinute: anchor.minuteOfDay,
                endMinute: normaliseMinute(
                  anchor.minuteOfDay + anchor.windowDurationMinutes,
                ),
                label: anchor.name,
              ),
            ),
        ],
      );
    }

    return <Widget>[
      const Text(
        'Your own lock time, every day. Whole phone locks '
        'and stays silent. Only emergency calls come through.',
        style: AppType.bodySecondary,
      ),
      const SizedBox(height: AppSpacing.md),
      if (contract.customLockWindows.isEmpty)
        _emptyLine('No my lock time yet.'),
      for (int i = 0; i < contract.customLockWindows.length; i++) ...<Widget>[
        RuleRow(
          label: 'My lock time',
          value:
              '${blockWindowLabel(contract.customLockWindows[i])}'
              ', every day',
        ),
        for (final String warning in warningsFor(contract.customLockWindows[i]))
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: Text(
              warning,
              style: AppType.bodySecondary.copyWith(color: AppColors.danger),
            ),
          ),
        const SizedBox(height: AppSpacing.md),
        SecondaryButton(
          label: 'Extend, start 30 min earlier',
          onPressed: busy
              ? null
              : () =>
                    _extendCustomLockWindow(pageContext, i, extendStart: true),
        ),
        const SizedBox(height: AppSpacing.md),
        SecondaryButton(
          label: 'Extend, end 30 min later',
          onPressed: busy
              ? null
              : () =>
                    _extendCustomLockWindow(pageContext, i, extendStart: false),
        ),
        if (i < contract.customLockWindows.length - 1)
          const SizedBox(height: AppSpacing.xl),
      ],
      const SizedBox(height: AppSpacing.lg),
      PrimaryButton(
        label: 'Add my lock time',
        busy: busy,
        onPressed: busy ? null : () => _addCustomLockWindow(pageContext),
      ),
    ];
  }

  /// Strictness page: current level and one word-labelled raise
  /// action per higher level.
  List<Widget> _strictnessChildren(
    BuildContext pageContext,
    DisciplineContract contract,
    bool busy,
  ) {
    return <Widget>[
      RuleRow(
        label: 'Current strictness',
        value:
            'Level ${contract.strictness}, '
            '${strictnessLabel(contract.strictness)}',
      ),
      const SizedBox(height: AppSpacing.lg),
      if (contract.strictness >= 5)
        const Text(
          'Already at maximum strictness.',
          style: AppType.bodySecondary,
        )
      else
        for (
          int level = contract.strictness + 1;
          level <= 5;
          level++
        ) ...<Widget>[
          SecondaryButton(
            label:
                'Raise strictness to level $level, '
                '${strictnessLabel(level)}',
            onPressed: busy
                ? null
                : () => _submit(pageContext, _candidate(strictness: level)),
          ),
          if (level < 5) const SizedBox(height: AppSpacing.md),
        ],
    ];
  }
}

/// Edit emergency contact numbers after signing (owner decision:
/// safety, not lock). Max 2, two different people, valid numbers.
class _EmergencyContactsPage extends StatefulWidget {
  const _EmergencyContactsPage({required this.initial});

  final List<String> initial;

  @override
  State<_EmergencyContactsPage> createState() => _EmergencyContactsPageState();
}

class _EmergencyContactsPageState extends State<_EmergencyContactsPage> {
  late final TextEditingController _one = TextEditingController(
    text: widget.initial.isNotEmpty ? widget.initial.first : '',
  );
  late final TextEditingController _two = TextEditingController(
    text: widget.initial.length > 1 ? widget.initial[1] : '',
  );
  String? _error;

  @override
  void dispose() {
    _one.dispose();
    _two.dispose();
    super.dispose();
  }

  void _save() {
    final List<String> contacts = <String>[
      _one.text.trim(),
      _two.text.trim(),
    ].where((String c) => c.isNotEmpty).toList();
    final List<String> digits = contacts
        .map((String c) => c.replaceAll(RegExp('[^0-9]'), ''))
        .toList();
    final bool valid =
        contacts.length <= 2 &&
        digits.toSet().length == digits.length &&
        contacts.every(
          (String c) =>
              RegExp(r'^\+?[0-9][0-9 \-]{5,18}$').hasMatch(c) &&
              c.replaceAll(RegExp('[^0-9]'), '').length >= 7 &&
              c.replaceAll(RegExp('[^0-9]'), '').length <= 15,
        );
    if (!valid) {
      setState(
        () => _error =
            'Max 2 contacts, two different people, '
            'valid phone numbers.',
      );
      return;
    }
    Navigator.of(context).pop(contacts);
  }

  @override
  Widget build(BuildContext context) {
    return DetailPage(
      icon: CustomIconName.phone,
      title: 'Emergency contacts',
      subtitle: 'Safety, not locked. Their calls always come through.',
      children: <Widget>[
        AppTextField(
          controller: _one,
          label: 'Emergency contact 1 (phone)',
          hint: '+8801712345678',
          keyboardType: TextInputType.phone,
        ),
        AppTextField(
          controller: _two,
          label: 'Emergency contact 2 (phone)',
          hint: '+8801812345678',
          keyboardType: TextInputType.phone,
        ),
        const SizedBox(height: AppSpacing.sm),
        const Text(
          'Two different people. Changing a number is saved '
          'in your audit log, without the number itself.',
          style: AppType.caption,
        ),
        if (_error != null) ...<Widget>[
          const SizedBox(height: AppSpacing.md),
          Text(
            _error!,
            style: AppType.bodySecondary.copyWith(color: AppColors.danger),
          ),
        ],
        const SizedBox(height: AppSpacing.lg),
        PrimaryButton(label: 'Save contacts', onPressed: _save),
      ],
    );
  }
}
