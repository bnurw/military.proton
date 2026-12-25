/// Onboarding & digital contract signing, in four steps:
///
/// 1. Faith/spiritual mode + location detection.
/// 2. 90-day goal + initial non-negotiable blocklist (social/short-form
///    presets, notification windows, gaming daily/weekly caps).
/// 3. Binding agreement: exact locked rules, the increase-only warning,
///    checkbox + typed signature.
/// 4. Guided OS permission setup (contract already signed).
///
/// Everything chosen in steps 1–3 becomes locked at signing. This is
/// the only place rules can be freely edited.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart'
    show TextInputFormatter, TextEditingValue;

import '../data/contract_store.dart';
import '../domain/anchors.dart';
import '../domain/contract.dart';
import '../domain/rules_export.dart';
import '../domain/timezone.dart';
import '../foundation/constants.dart';
import '../foundation/custom_icons.dart';
import '../foundation/tokens.dart';
import '../foundation/widgets.dart';
import 'intro_pages.dart';
import 'login_screen.dart';
import 'permission_setup.dart';
import 'rules_transfer_widgets.dart';
import 'scroll_plan_widgets.dart';

/// Callback invoked with the built contract when the user signs.
/// Returns an error message to display, or null on success.
typedef SignCallback = Future<String?> Function(DisciplineContract contract);

/// Social / short-form preset packages offered in Step 2. Defined once.
/// Messenger is deliberately absent: it is communication, has no
/// Reels, and is never auto-suggested (Nur). It can still be added
/// by hand from the app picker.
const Map<String, String> socialPresetApps = <String, String>{
  'Facebook': 'com.facebook.katana',
  'Instagram': 'com.instagram.android',
  'TikTok': 'com.zhiliaoapp.musically',
  'YouTube': 'com.google.android.youtube',
  'X (Twitter)': 'com.twitter.android',
  'Snapchat': 'com.snapchat.android',
  'Reddit': 'com.reddit.frontpage',
  'Telegram': 'org.telegram.messenger',
  'Pinterest': 'com.pinterest',
  'Facebook Lite': 'com.facebook.lite',
  'Instagram Lite': 'com.instagram.lite',
  'TikTok Lite': 'com.zhiliaoapp.musically.go',
  'YouTube Go': 'com.google.android.apps.youtube.mango',
};

/// The onboarding + signing flow.
class OnboardingScreen extends StatefulWidget {
  /// Creates the onboarding screen.
  const OnboardingScreen({
    required this.onSign,
    required this.platform,
    required this.backend,
    required this.onRestore,
    required this.onFinished,
    super.key,
    this.onSession,
    this.store,
    this.showIntro = true,
  });

  /// Signing handler owned by the app root (backend + persistence).
  final SignCallback onSign;

  /// Native bridge (location detection, permission setup).
  final BlockerPlatform platform;

  /// Backend client for the restore/login entry.
  final SupabaseRpcClient backend;

  /// Restore handler for reinstall login.
  final RestoreCallback onRestore;

  /// Called after Step 4 (or its explicit-warning skip).
  final VoidCallback onFinished;

  /// Persists a fresh auth session from sign-up/login.
  final Future<void> Function(String sessionJson)? onSession;

  /// Draft persistence (saveDraft/clearDraftOnly wiring).
  final ContractStore? store;

  /// Dot-art intro pages before Step 1 (Nur). Tests may skip.
  final bool showIntro;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  @override
  void initState() {
    super.initState();
    _introDone = !widget.showIntro;
    // Friction cut, not a default location: the UTC offset is a fact
    // about this device's clock, prefilled so nobody types "1" for
    // UTC+1-style offsets. Timezone name and coordinates still must
    // come from Detect or manual entry (FA-11 gate unchanged); a
    // restored draft overwrites this value.
    _signingController.addListener(_onSigningTextChanged);
    if (_offsetController.text.isEmpty) {
      _offsetController.text = DateTime.now().timeZoneOffset.inMinutes
          .toString();
    }
    _restoreDraft();
    _loadInstalledApps();
  }

  /// Draft persistence, read side: an unsigned draft saved at Step 2
  /// (see [_next]) prefills the form after process death, so setup
  /// genuinely survives restart. A signed policy is never treated as
  /// a draft — native policy state decides, and any failure to read
  /// it leaves the form untouched (fail-closed gate lives in main).
  Future<void> _restoreDraft() async {
    final ContractStore? store = widget.store;
    if (store == null) {
      return;
    }
    try {
      final ({bool signedPolicyPresent, bool restoreRequired}) state =
          await store.policyState();
      if (state.signedPolicyPresent || state.restoreRequired) {
        return;
      }
      final DisciplineContract? draft = await store.loadPolicy();
      if (!mounted || draft == null || _step != 1) {
        return;
      }
      // Never clobber anything the user already typed this session.
      if (_goalController.text.isNotEmpty ||
          _latitudeController.text.isNotEmpty) {
        return;
      }
      _mutate(() {
        // A restored draft is a real earlier choice: smart
        // suggestions must never override it.
        _blockSelectionTouched = true;
        _faithMode = draft.faithMode;
        _strictness = draft.strictness;
        _seasonalObservance = draft.seasonalObservance;
        _islamicMethod = draft.islamicMethod;
        _hanafiAsr = draft.asrShadowFactor == 2;
        _anchorOffsetsMinutes
          ..clear()
          ..addAll(draft.anchorOffsetsMinutes);
        _gamingLimitMinutes = draft.gamingLimitMinutes;
        _gamingWeeklyLimitMinutes = draft.gamingWeeklyLimitMinutes;
        _blockShortVideo = draft.blockShortVideo;
        _scrollPlan = draft.scrollPlan;
        _blockedWebsites
          ..clear()
          ..addAll(draft.blockedWebsites);
        _unlockTask = draft.unlockTask;
        _delaySeconds = draft.delaySeconds;
        _reelsDailyLimit = draft.reelsDailyLimit;
        _socialDailyLimitMinutes = draft.socialDailyLimitMinutes;
        _presetApps
          ..clear()
          ..addAll(draft.blockedApps.where(socialPresetApps.values.contains));
        _customBlockedApps
          ..clear()
          ..addAll(
            draft.blockedApps.where(
              (String app) =>
                  !socialPresetApps.values.contains(app) &&
                  !isProtectedPackage(app),
            ),
          );
        _customGamingApps
          ..clear()
          ..addAll(
            draft.gamingApps.where((String a) => !isProtectedPackage(a)),
          );
        _customWhitelistApps
          ..clear()
          ..addAll(
            draft.whitelistApps.where((String a) => !isProtectedPackage(a)),
          );
        _notificationWindows
          ..clear()
          ..addAll(draft.notificationBlockWindows);
        _deepWorkBlocks
          ..clear()
          ..addAll(draft.deepWorkBlocks);
        _customLockWindows
          ..clear()
          ..addAll(draft.customLockWindows);
        _goalController.text = draft.goal;
        _contactOneController.text = draft.emergencyContacts.isNotEmpty
            ? draft.emergencyContacts.first
            : '';
        _contactTwoController.text = draft.emergencyContacts.length > 1
            ? draft.emergencyContacts[1]
            : '';
        _timezoneController.text = draft.timezoneId;
        _latitudeController.text = draft.latitude.toString();
        _longitudeController.text = draft.longitude.toString();
        _offsetController.text = draft.timezoneOffsetMinutes.toString();
        _locationDetected = true;
        _timezoneConfirmed = true;
        _locationNote =
            'Draft restored from your last setup session. '
            'Review every value — it all locks at signing.';
      });
    } on ContractStoreException {
      // Unreadable draft: start clean in the form. A signed-but-
      // unreadable policy never reaches here (restore gate in main).
      return;
    } on FormatException {
      return;
    }
  }

  int _step = 1;
  bool _introDone = false;

  /// Step 3 is two pages (Nur): locked-rules summary first, then
  /// the agreement as its own page. Back from agreement returns
  /// to the summary; Back from summary returns to Step 2.
  bool _agreementPage = false;
  final ScrollController _pageScroll = ScrollController();
  FaithMode _faithMode = FaithMode.islam;
  int _strictness = 3;
  bool _seasonalObservance = false;
  IslamicCalculationMethod _islamicMethod = IslamicCalculationMethod.mwl;
  bool _hanafiAsr = false;

  /// Per-anchor offset in minutes from the calculated daily time
  /// (Nur): never a fixed clock time, so the daily sun movement
  /// is preserved. Bounded at pick time, locked at signing.
  final Map<String, int> _anchorOffsetsMinutes = <String, int>{};
  int _gamingLimitMinutes = 30;
  int _gamingWeeklyLimitMinutes = 120;
  bool _blockShortVideo = true;
  ScrollPlan _scrollPlan = ScrollPlan.curious;
  final Set<String> _blockedWebsites = <String>{};
  UnlockTask _unlockTask = UnlockTask.math;
  int _delaySeconds = 0;
  int _reelsDailyLimit = 20;
  int _socialDailyLimitMinutes = 60;
  final Set<String> _presetApps = <String>{};

  /// Apps picked from the phone list (blocked / gaming), merged into
  /// [_blockedApps] / [_gamingApps] beside presets + manual text.
  final Set<String> _customBlockedApps = <String>{};
  final Set<String> _customGamingApps = <String>{};
  final Set<String> _customWhitelistApps = <String>{};

  /// Launchable installed apps for the picker + preset filtering.
  /// Null until loaded; empty means unavailable (iOS / failure), in
  /// which case preset chips stay visible as the honest fallback.
  List<InstalledApp>? _installedApps;
  bool _installedAppsLoading = false;

  /// True once the user (or a restored draft) has made any blocked
  /// -apps choice. Smart suggestions pre-select installed social
  /// apps only before that, and never override a real choice.
  bool _blockSelectionTouched = false;

  /// Bumped on every Step 2 mutation so an open section page and
  /// the list behind it always show the same state.
  final ValueNotifier<int> _revision = ValueNotifier<int>(0);

  /// Decoded app icons by package, filled lazily (null = no icon).
  final Map<String, Uint8List?> _iconCache = <String, Uint8List?>{};
  final List<BlockWindow> _notificationWindows = <BlockWindow>[
    BlockWindow(startMinute: 22 * 60, endMinute: 6 * 60, label: 'Night'),
  ];
  final List<DeepWorkBlock> _deepWorkBlocks = <DeepWorkBlock>[];
  final List<BlockWindow> _customLockWindows = <BlockWindow>[];
  bool _agreementAccepted = false;
  bool _timezoneConfirmed = false;
  bool _locationDetected = false;
  bool _signing = false;
  bool _locating = false;
  String? _error;
  Timer? _errorTimer;

  /// Shows [message] as a floating banner at the TOP of the page,
  /// animated in, auto-dismissing after a few seconds (Nur: errors
  /// buried at the bottom are never seen).
  /// One error only: show the first problem and take the user to
  /// it. They fix it, tap Continue again, then the next problem
  /// shows (Nur). Never a bag, never auto-sequence.
  void _showError(String message) => _showErrors(<String>[message]);

  void _showErrors(List<String> messages) {
    _errorTimer?.cancel();
    if (messages.isEmpty) {
      return;
    }
    setState(() => _error = messages.first);
    _revision.value++;
    _errorTimer = Timer(const Duration(milliseconds: 4500), () {
      if (mounted) {
        setState(() => _error = null);
        _revision.value++;
      }
    });
  }

  void _clearError() {
    _errorTimer?.cancel();
    _error = null;
    _revision.value++;
  }

  /// Every Step 1/2 change goes through here so the list page and an
  /// open section page rebuild together with the same state.
  void _mutate(VoidCallback change) {
    setState(change);
    _revision.value++;
  }

  String? _locationNote;

  final TextEditingController _goalController = TextEditingController();
  final TextEditingController _contactOneController = TextEditingController();
  final TextEditingController _contactTwoController = TextEditingController();
  // FA-11: no hardcoded city defaults. Location must be detected or
  // entered manually and confirmed; (0, 0) is rejected.
  final TextEditingController _cityController = TextEditingController();
  final TextEditingController _timezoneController = TextEditingController();
  final TextEditingController _latitudeController = TextEditingController();
  final TextEditingController _longitudeController = TextEditingController();
  final TextEditingController _offsetController = TextEditingController();
  final TextEditingController _signingController = TextEditingController();

  @override
  void dispose() {
    _errorTimer?.cancel();
    _revision.dispose();
    _goalController.dispose();
    _contactOneController.dispose();
    _contactTwoController.dispose();
    _cityController.dispose();
    _timezoneController.dispose();
    _latitudeController.dispose();
    _longitudeController.dispose();
    _offsetController.dispose();
    _signingController.removeListener(_onSigningTextChanged);
    _pageScroll.dispose();
    _signingController.dispose();
    super.dispose();
  }

  // Phone app selection only (Nur): no typed package names
  // anywhere. Protected system apps can never enter a list.
  Set<String> get _blockedApps => <String>{
    ..._presetApps,
    ..._customBlockedApps,
  }.where((String pkg) => !isProtectedPackage(pkg)).toSet();

  Set<String> get _gamingApps =>
      _customGamingApps.where((String pkg) => !isProtectedPackage(pkg)).toSet();

  bool get _installedAppsReady =>
      _installedApps != null && _installedApps!.isNotEmpty;

  Set<String> get _installedPackages => <String>{
    for (final InstalledApp app in _installedApps ?? const <InstalledApp>[])
      app.packageName,
  };

  /// Display name for a package: preset name, installed label, else
  /// the package name itself.
  String _labelForPackage(String packageName) {
    for (final MapEntry<String, String> preset in socialPresetApps.entries) {
      if (preset.value == packageName) {
        return preset.key;
      }
    }
    for (final InstalledApp app in _installedApps ?? const <InstalledApp>[]) {
      if (app.packageName == packageName) {
        return app.label;
      }
    }
    // Unknown package: show a readable name, never the raw package.
    final String last = packageName.split('.').last;
    if (last.isEmpty) {
      return packageName;
    }
    return last[0].toUpperCase() + last.substring(1);
  }

  /// Comma list of app NAMES for the agreement summary.
  String _appNames(Set<String> packages) {
    if (packages.isEmpty) {
      return 'None';
    }
    final List<String> names = packages.map(_labelForPackage).toList()..sort();
    return names.join(', ');
  }

  Future<void> _loadInstalledApps() async {
    setState(() => _installedAppsLoading = true);
    final List<InstalledApp> apps = await widget.platform.getInstalledApps();
    if (!mounted) {
      return;
    }
    _mutate(() {
      _installedApps = apps;
      _installedAppsLoading = false;
      // Smart suggestions (Nur): the known social/short-form apps
      // actually on this phone start already marked, so the user
      // only cancels what they do not want blocked. Only before
      // any real choice — a draft or manual change always wins.
      if (!_blockSelectionTouched &&
          _presetApps.isEmpty &&
          _customBlockedApps.isEmpty &&
          _customBlockedApps.isEmpty) {
        final Set<String> installed = <String>{
          for (final InstalledApp app in apps) app.packageName,
        };
        _presetApps
          ..removeWhere((String pkg) => !installed.contains(pkg))
          ..addAll(socialPresetApps.values.where(installed.contains));
      }
    });
  }

  /// Decoded icon bytes for [packageName], cached after first use.
  Uint8List? _iconBytes(String packageName) {
    if (_iconCache.containsKey(packageName)) {
      return _iconCache[packageName];
    }
    Uint8List? bytes;
    for (final InstalledApp app in _installedApps ?? const <InstalledApp>[]) {
      if (app.packageName == packageName && app.iconBase64 != null) {
        try {
          bytes = base64Decode(app.iconBase64!);
        } on FormatException {
          bytes = null;
        }
        break;
      }
    }
    _iconCache[packageName] = bytes;
    return bytes;
  }

  /// The app's real icon, rounded; a plain initial circle when the
  /// platform gave no icon (iOS / unknown package).
  Widget _appIcon(String packageName, {double size = 40}) {
    final Uint8List? bytes = _iconBytes(packageName);
    final BorderRadius radius = BorderRadius.circular(size * 0.28);
    if (bytes == null) {
      final String label = _labelForPackage(packageName);
      return Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: AppColors.surfaceRaised,
          borderRadius: radius,
        ),
        child: Text(
          label.isEmpty ? '?' : label[0].toUpperCase(),
          style: TextStyle(
            fontSize: size * 0.42,
            fontWeight: FontWeight.w700,
            color: AppColors.textSecondary,
          ),
        ),
      );
    }
    return ClipRRect(
      borderRadius: radius,
      child: Image.memory(
        bytes,
        width: size,
        height: size,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (BuildContext context, Object error, StackTrace? _) {
          return Container(
            width: size,
            height: size,
            color: AppColors.surfaceRaised,
          );
        },
      ),
    );
  }

  /// One app picker for both blocked and gaming selection: search,
  /// checkbox list of installed apps, Done applies. Returns the new
  /// selection, or null when dismissed without Done.
  Future<Set<String>?> _pickApps({
    required String title,
    required Set<String> initial,
  }) async {
    final List<InstalledApp> apps = (_installedApps ?? const <InstalledApp>[])
        .where((InstalledApp app) => !isProtectedPackage(app.packageName))
        .toList();
    final Set<String> selected = <String>{...initial};
    String query = '';
    return showModalBottomSheet<Set<String>>(
      context: context,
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
                      Text(title, style: AppType.sectionTitle),
                      const SizedBox(height: AppSpacing.sm),
                      Text(
                        '${selected.length} selected. '
                        'Nothing locks until you sign.',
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
                        onChanged: (String value) {
                          setSheetState(() => query = value);
                        },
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
                                itemBuilder: (BuildContext context, int index) {
                                  final InstalledApp app = visible[index];
                                  final bool checked = selected.contains(
                                    app.packageName,
                                  );
                                  // Real app icon + name; selection is a
                                  // round fill mark, never a tick (Nur).
                                  return Material(
                                    color: Colors.transparent,
                                    child: InkWell(
                                      onTap: () {
                                        setSheetState(() {
                                          if (checked) {
                                            selected.remove(app.packageName);
                                          } else {
                                            selected.add(app.packageName);
                                          }
                                        });
                                      },
                                      child: Container(
                                        constraints: const BoxConstraints(
                                          minHeight: 56,
                                        ),
                                        padding: const EdgeInsets.symmetric(
                                          vertical: AppSpacing.sm,
                                        ),
                                        decoration: const BoxDecoration(
                                          border: Border(
                                            bottom: BorderSide(
                                              color: AppColors.border,
                                              width: 0.7,
                                            ),
                                          ),
                                        ),
                                        child: Row(
                                          children: <Widget>[
                                            _appIcon(app.packageName),
                                            const SizedBox(
                                              width: AppSpacing.md,
                                            ),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: <Widget>[
                                                  Text(
                                                    app.label,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: AppType.body
                                                        .copyWith(
                                                          fontWeight:
                                                              FontWeight.w600,
                                                        ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                            const SizedBox(
                                              width: AppSpacing.md,
                                            ),
                                            Container(
                                              width: 26,
                                              height: 26,
                                              decoration: BoxDecoration(
                                                shape: BoxShape.circle,
                                                color: checked
                                                    ? AppColors.selectedFill
                                                    : Colors.transparent,
                                                border: Border.all(
                                                  color: checked
                                                      ? AppColors.selectedFill
                                                      : AppColors.border,
                                                  width: 1.8,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
                      ),
                      const SizedBox(height: AppSpacing.lg),
                      PrimaryButton(
                        label: 'Done',
                        onPressed: () =>
                            Navigator.of(sheetContext).pop(selected),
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
  }

  Future<void> _chooseBlockedApps() async {
    final Set<String>? picked = await _pickApps(
      title: 'Block these apps',
      initial: _blockedApps,
    );
    if (picked == null || !mounted) {
      return;
    }
    _mutate(() {
      _blockSelectionTouched = true;
      _presetApps
        ..clear()
        ..addAll(picked.where(socialPresetApps.values.contains));
      _customBlockedApps
        ..clear()
        ..addAll(
          picked.where(
            (String pkg) =>
                !socialPresetApps.values.contains(pkg) &&
                !isProtectedPackage(pkg),
          ),
        );
    });
  }

  Future<void> _chooseGamingApps() async {
    final Set<String>? picked = await _pickApps(
      title: 'Gaming apps',
      initial: _gamingApps,
    );
    if (picked == null || !mounted) {
      return;
    }
    _mutate(() {
      _customGamingApps
        ..clear()
        ..addAll(picked.where((String pkg) => !isProtectedPackage(pkg)));
    });
  }

  Future<void> _chooseWhitelistApps() async {
    final Set<String>? picked = await _pickApps(
      title: 'Always allow these apps',
      initial: _whitelistApps,
    );
    if (picked == null || !mounted) {
      return;
    }
    _mutate(() {
      _customWhitelistApps
        ..clear()
        ..addAll(picked.where((String pkg) => !isProtectedPackage(pkg)));
    });
  }

  /// Removable chips for picker-chosen apps (removal is allowed
  /// before signing; after signing the ratchet forbids it). Round
  /// dark pill, real app icon, clearly white name, X to remove —
  /// never a tick inside the fill (Nur).
  Widget _selectedAppChips(
    Set<String> packages,
    void Function(String packageName) onRemove,
  ) {
    if (packages.isEmpty) {
      return const SizedBox.shrink();
    }
    final List<String> sorted = packages.toList()
      ..sort(
        (String a, String b) =>
            _labelForPackage(a).compareTo(_labelForPackage(b)),
      );
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Wrap(
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.sm,
        children: <Widget>[
          for (final String pkg in sorted)
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 280),
              child: Container(
                padding: const EdgeInsets.fromLTRB(8, 2, 2, 2),
                decoration: BoxDecoration(
                  color: AppColors.selectedFill,
                  borderRadius: BorderRadius.circular(AppRadii.pill),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    _appIcon(pkg, size: 26),
                    const SizedBox(width: AppSpacing.sm),
                    Flexible(
                      child: Text(
                        _labelForPackage(pkg),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppColors.onAccent,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 2),
                    InkWell(
                      onTap: () => _mutate(() => onRemove(pkg)),
                      customBorder: const CircleBorder(),
                      // 44px remove target, not just the glyph.
                      child: const SizedBox(
                        width: 44,
                        height: 44,
                        child: Icon(
                          Icons.close,
                          size: 16,
                          color: AppColors.onAccent,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// One smart-suggestion toggle pill: real app icon + name.
  /// Selected = round dark fill with white name; tap again to
  /// cancel it. No tick anywhere.
  Widget _suggestionPill({
    required String packageName,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Material(
      color: selected ? AppColors.selectedFill : AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.pill),
        side: BorderSide(
          color: selected ? AppColors.selectedFill : AppColors.border,
          width: 1.5,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.pill),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(6, 6, 16, 6),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 260),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                _appIcon(packageName, size: 32),
                const SizedBox(width: AppSpacing.sm),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: selected
                          ? AppColors.onAccent
                          : AppColors.textPrimary,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Set<String> get _whitelistApps => _customWhitelistApps
      .where((String pkg) => !isProtectedPackage(pkg))
      .toSet();

  List<String> get _emergencyContacts {
    return <String>[
      _contactOneController.text.trim(),
      _contactTwoController.text.trim(),
    ].where((String contact) => contact.isNotEmpty).toList();
  }

  String _newContractId() {
    final math.Random random = math.Random.secure();
    String hex(int bytes) {
      return List<String>.generate(
        bytes,
        (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join();
    }

    return '${hex(4)}-${hex(2)}-4${hex(2).substring(1)}-'
        '${(8 + random.nextInt(4)).toRadixString(16)}'
        '${hex(2).substring(1)}-${hex(6)}';
  }

  DisciplineContract? _buildContract(List<String> errors) {
    final double? latitude = double.tryParse(_latitudeController.text.trim());
    final double? longitude = double.tryParse(_longitudeController.text.trim());
    final int? offset = int.tryParse(_offsetController.text.trim());
    if (_goalController.text.trim().isEmpty) {
      errors.add('Write your 90-day goal.');
    } else if (_goalController.text.trim().length > 120) {
      errors.add('Goal is too long. One short line.');
    }
    if (latitude == null || latitude < -90 || latitude > 90) {
      errors.add('Latitude is wrong. Tap Detect.');
    }
    if (longitude == null || longitude < -180 || longitude > 180) {
      errors.add('Longitude is wrong. Tap Detect.');
    }
    if (offset == null || offset < -720 || offset > 840) {
      errors.add('UTC offset is wrong. Bangladesh: 360.');
    }
    if (_timezoneController.text.trim().isEmpty) {
      errors.add('Enter timezone: Asia/Dhaka.');
    } else if (!isValidIanaZone(_timezoneController.text)) {
      errors.add('That timezone is not real. Write like Asia/Dhaka.');
    }
    if (!_timezoneConfirmed) {
      errors.add('Tap Confirm — this is your place.');
    }
    if (!_locationDetected && _cityController.text.trim().isEmpty) {
      errors.add('Tap Detect my location first.');
    }
    if (latitude == 0 && longitude == 0) {
      errors.add('That is not a real location. Tap Detect.');
    }
    if (_deepWorkBlocks.isEmpty) {
      errors.add('Add one deep-work time.');
    }
    final String contactOne = _contactOneController.text.replaceAll(
      RegExp('[^0-9+]'),
      '',
    );
    final String contactTwo = _contactTwoController.text.replaceAll(
      RegExp('[^0-9+]'),
      '',
    );
    if (contactOne.isNotEmpty && contactOne == contactTwo) {
      errors.add('Two contacts, two different people.');
    }
    if (errors.isNotEmpty) {
      return null;
    }
    final DateTime now = DateTime.now();
    try {
      return DisciplineContract(
        id: _newContractId(),
        faithMode: _faithMode,
        goal: _goalController.text,
        startDate: DateTime.utc(now.year, now.month, now.day),
        blockedApps: _blockedApps,
        gamingLimitMinutes: _gamingLimitMinutes,
        gamingApps: _gamingApps,
        whitelistApps: _whitelistApps,
        gamingWeeklyLimitMinutes: _gamingWeeklyLimitMinutes,
        blockShortVideo: _blockShortVideo,
        scrollPlan: _scrollPlan,
        blockedWebsites: _blockedWebsites,
        unlockTask: _unlockTask,
        delaySeconds: _delaySeconds,
        reelsDailyLimit: _reelsDailyLimit,
        socialDailyLimitMinutes: _socialDailyLimitMinutes,
        notificationBlockWindows: _notificationWindows,
        deepWorkBlocks: _deepWorkBlocks,
        customLockWindows: _customLockWindows,
        strictness: _strictness,
        emergencyContacts: _emergencyContacts,
        timezoneId: _timezoneController.text.trim(),
        timezoneOffsetMinutes: offset!,
        latitude: latitude!,
        longitude: longitude!,
        seasonalObservance: _seasonalObservance,
        islamicMethod: _islamicMethod,
        asrShadowFactor: _hanafiAsr ? 2 : 1,
        anchorOffsetsMinutes: <String, int>{
          for (final MapEntry<String, int> e in _anchorOffsetsMinutes.entries)
            if (e.value != 0) e.key: e.value.clamp(-90, 90),
        },
      );
    } on ArgumentError catch (error) {
      errors.add('${error.message}');
      return null;
    }
  }

  Future<void> _detectLocation() async {
    _mutate(() {
      _locating = true;
      _locationNote = null;
    });
    final ({
      double? latitude,
      double? longitude,
      String? timezoneId,
      int? utcOffsetMinutes,
      String? city,
      String? error,
    })?
    location = await widget.platform.getLocation();
    if (!mounted) {
      return;
    }
    // GPS off but permission given: fall back to approximate
    // internet (IP) location so Detect still fills everything.
    // City-level accuracy; the user confirms it themselves.
    if (location == null ||
        location.error == 'location_off' ||
        location.error == 'unavailable') {
      final bool filled = await _fillFromInternetLocation();
      if (!mounted) {
        return;
      }
      if (filled) {
        _mutate(() => _locating = false);
        return;
      }
    }
    final String? detectError = location == null
        ? 'Location could not be found. Turn on Location (GPS) in '
              'phone settings, wait a few seconds, then tap Detect again.'
        : switch (location.error) {
            'permission' =>
              'Allow location access, then tap Detect my location again.',
            'location_off' =>
              'Phone Location is OFF. Turn on Location (GPS) in phone '
                  'settings, then tap Detect my location again.',
            'unavailable' =>
              'Location could not be found. Turn on Location (GPS), '
                  'wait a few seconds, then tap Detect my location again.',
            _ =>
              location.latitude == null || location.longitude == null
                  ? 'Location could not be found. Turn on Location (GPS), '
                        'wait a few seconds, then tap Detect my location again.'
                  : null,
          };
    _mutate(() {
      _locating = false;
      if (detectError != null) {
        // One warning only: the top error pill below. No duplicate
        // inline copy of the same message.
        _locationNote = null;
      } else {
        _locationDetected = true;
        _latitudeController.text = location!.latitude!.toStringAsFixed(4);
        _longitudeController.text = location.longitude!.toStringAsFixed(4);
        if (location.city != null && location.city!.isNotEmpty) {
          _cityController.text = location.city!;
        }
        if (location.timezoneId != null && location.timezoneId!.isNotEmpty) {
          _timezoneController.text = location.timezoneId!;
        }
        if (location.utcOffsetMinutes != null) {
          _offsetController.text = location.utcOffsetMinutes.toString();
        }
        // The user pressed Detect and sees every filled value; the
        // confirm box reflects that, and Continue is still their
        // explicit confirmation before anything locks.
        _timezoneConfirmed = true;
        final List<String> parts = <String>[
          if (location.city != null && location.city!.isNotEmpty)
            location.city!,
          if (location.timezoneId != null && location.timezoneId!.isNotEmpty)
            location.timezoneId!,
          if (location.utcOffsetMinutes != null)
            _utcOffsetLabel(location.utcOffsetMinutes!),
        ];
        _locationNote = parts.isEmpty
            ? 'Location detected. Check the values below — they lock '
                  'at signing so anchor times cannot be shifted later.'
            : 'Location detected: ${parts.join(', ')}. Check the '
                  'values below — they lock at signing so anchor times '
                  'cannot be shifted later.';
      }
    });
    if (detectError != null) {
      _showError(detectError);
    }
  }

  String _utcOffsetLabel(int minutes) {
    final String sign = minutes < 0 ? '-' : '+';
    final int abs = minutes.abs();
    final int hours = abs ~/ 60;
    final int rest = abs % 60;
    return rest == 0
        ? 'UTC$sign$hours'
        : 'UTC$sign$hours:${rest.toString().padLeft(2, '0')}';
  }

  bool get _signPhraseOk =>
      _signingController.text.trim().toUpperCase() == signingPhrase;

  bool get _signReady => _agreementAccepted && _signPhraseOk && !_signing;

  void _onSigningTextChanged() {
    if (mounted) {
      _mutate(() {});
    }
  }

  Future<void> _sign() async {
    final List<String> errors = <String>[];
    if (!_agreementAccepted) {
      errors.add('Accept the agreement first.');
    }
    if (_signingController.text.trim().toUpperCase() != signingPhrase) {
      errors.add('Type $signingPhrase to sign the contract.');
    }
    final DisciplineContract? contract = _buildContract(errors);
    if (contract == null || errors.isNotEmpty) {
      _showErrors(errors);
      return;
    }
    _mutate(() {
      _signing = true;
      _clearError();
    });
    // Premium locking moment (Nur): the overlay presents the real
    // local signing steps while onSign runs concurrently. Failure
    // stops it immediately; success waits for the steps to finish.
    final String? failure = await showDialog<String?>(
      context: context,
      barrierDismissible: false,
      barrierColor: AppColors.background,
      builder: (BuildContext context) =>
          _LockingOverlay(signFuture: widget.onSign(contract)),
    );
    if (!mounted) {
      return;
    }
    _mutate(() {
      _signing = false;
      if (failure == null) {
        _clearError();
        widget.store?.clearDraftOnly();
        _step = 4;
      }
    });
    if (failure != null) {
      _showError(failure);
    }
  }

  /// Approximate location from the internet connection (IP), used
  /// only when phone GPS/Location is off. Fills city, coordinates
  /// and timezone; confirmation stays with the user.
  Future<bool> _fillFromInternetLocation() async {
    try {
      final HttpClient client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 6);
      final HttpClientRequest request = await client.getUrl(
        Uri.parse('https://ipapi.co/json/'),
      );
      final HttpClientResponse response = await request.close().timeout(
        const Duration(seconds: 6),
      );
      if (response.statusCode != 200) {
        client.close(force: true);
        return false;
      }
      final String body = await response.transform(utf8.decoder).join();
      client.close(force: true);
      final Object? decoded = jsonDecode(body);
      if (decoded is! Map<String, Object?>) {
        return false;
      }
      final Object? lat = decoded['latitude'];
      final Object? lng = decoded['longitude'];
      if (lat is! num || lng is! num) {
        return false;
      }
      _mutate(() {
        _locationDetected = true;
        _latitudeController.text = lat.toDouble().toStringAsFixed(4);
        _longitudeController.text = lng.toDouble().toStringAsFixed(4);
        final Object? city = decoded['city'];
        if (city is String && city.isNotEmpty) {
          _cityController.text = city;
        }
        final Object? zone = decoded['timezone'];
        if (zone is String && zone.contains('/')) {
          _timezoneController.text = zone;
        }
        _offsetController.text = DateTime.now().timeZoneOffset.inMinutes
            .toString();
        _locationNote =
            'GPS is off, so this is your approximate location from '
            'the internet. Check it, then tap Confirm below. '
            'For exact location, turn on GPS and Detect again.';
      });
      return true;
    } on Object {
      return false;
    }
  }

  void _next() {
    final List<String> errors = <String>[];
    if (_step == 1) {
      // FA-11 gate before leaving location step.
      final double? lat = double.tryParse(_latitudeController.text.trim());
      final double? lng = double.tryParse(_longitudeController.text.trim());
      if (lat == null || lng == null || (lat == 0 && lng == 0)) {
        errors.add('Tap Detect — real city coordinates needed.');
      } else if (lat < -90 || lat > 90) {
        errors.add('Latitude is wrong. Tap Detect.');
      } else if (lng < -180 || lng > 180) {
        errors.add('Longitude is wrong. Tap Detect.');
      }
      if (_timezoneController.text.trim().isEmpty || !_timezoneConfirmed) {
        errors.add('Enter timezone, then tap Confirm.');
      } else if (!isValidIanaZone(_timezoneController.text)) {
        errors.add('That timezone is not real. Write like Asia/Dhaka.');
      }
    }
    if (_step == 2) {
      final DisciplineContract? draft = _buildContract(errors);
      if (draft != null && errors.isEmpty) {
        // Persist unsigned draft so setup survives process death.
        widget.store?.saveDraft(draft);
      }
    }
    if (errors.isNotEmpty) {
      _showErrors(errors);
      // Take the user to the first part that is not filled yet:
      // open that section's own page, where the same one error
      // pill shows on top.
      if (_step == 1) {
        final String first = errors.first;
        final bool confirmProblem =
            first.contains('Confirm') &&
            _timezoneController.text.trim().isNotEmpty;
        unawaited(
          confirmProblem
              ? _openSection(
                  icon: CustomIconName.shieldPlain,
                  title: 'Confirm this is really yours',
                  subtitle: 'Your prayer and lock times come from this place.',
                  content: _confirmSection,
                )
              : _openSection(
                  icon: CustomIconName.locationPin,
                  title: 'Location & timezone',
                  subtitle: 'Detect fills this for you. It locks at signing.',
                  locked: true,
                  content: _locationSection,
                ),
        );
      } else if (_step == 2) {
        final String first = errors.first;
        if (first.contains('goal')) {
          unawaited(
            _openSection(
              icon: CustomIconName.flag,
              title: 'Your 90-day goal',
              subtitle: 'What you will achieve in 90 days.',
              content: _goalSection,
            ),
          );
        } else if (first.contains('deep-work')) {
          unawaited(
            _openSection(
              icon: CustomIconName.timer,
              title: 'Deep work blocks',
              subtitle: 'Your focused work time. Add at least one.',
              content: _deepWorkSection,
            ),
          );
        } else if (first.contains('different people')) {
          unawaited(
            _openSection(
              icon: CustomIconName.phone,
              title: 'Emergency contacts',
              subtitle: 'Two different people who can always reach you.',
              content: _contactsSection,
            ),
          );
        }
      }
      return;
    }
    if (_step == 3 && !_agreementPage) {
      final List<String> contractErrors = <String>[];
      if (_buildContract(contractErrors) == null) {
        _showErrors(contractErrors);
        return;
      }
      setState(() {
        _clearError();
        _agreementPage = true;
      });
      _pageScroll.jumpTo(0);
      return;
    }
    setState(() {
      _clearError();
      _step = _step < 3 ? _step + 1 : _step;
      if (_step == 3) {
        _agreementPage = false;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_introDone) {
      return Scaffold(
        body: OnboardingIntro(onDone: () => setState(() => _introDone = true)),
      );
    }
    return Scaffold(
      body: SafeArea(
        child: Stack(
          children: <Widget>[
            ListView(
              controller: _pageScroll,
              // Keep every section built so error scrolling can always
              // reach the unfilled part.
              scrollCacheExtent: const ScrollCacheExtent.pixels(6000),
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.xl,
                AppSpacing.lg,
                AppSpacing.xl,
                AppSpacing.huge,
              ),
              children: <Widget>[
                Row(
                  children: <Widget>[
                    const Expanded(
                      child: Text('Set up', style: AppType.sectionHeader),
                    ),
                    Text(
                      'Step $_step of 4',
                      style: AppType.caption.copyWith(
                        fontWeight: FontWeight.w600,
                        fontFeatures: const <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),
                LinearProgressIndicator(
                  value: _step / 4,
                  minHeight: 4,
                  borderRadius: BorderRadius.circular(2),
                  backgroundColor: AppColors.surfaceRaised,
                  color: AppColors.accent,
                ),
                const SizedBox(height: AppSpacing.xl),
                if (_step == 1) ..._stepOne(),
                if (_step == 2) ..._stepTwo(),
                if (_step == 3) ..._stepThree(),
                if (_step == 4) ..._stepFour(),
                const SizedBox(height: AppSpacing.lg),
                if (_step < 3 || (_step == 3 && !_agreementPage)) ...<Widget>[
                  PrimaryButton(label: 'Continue', onPressed: _next),
                ],
                if (_step == 2 || _step == 3) ...<Widget>[
                  const SizedBox(height: AppSpacing.md),
                  SecondaryButton(
                    label: 'Back',
                    onPressed: () {
                      setState(() {
                        if (_step == 3 && _agreementPage) {
                          _agreementPage = false;
                        } else {
                          _step = _step - 1;
                          _agreementPage = false;
                        }
                      });
                      _pageScroll.jumpTo(0);
                    },
                  ),
                ],
                const SizedBox(height: AppSpacing.huge),
              ],
            ),
            _errorPill(),
          ],
        ),
      ),
    );
  }

  /// Step 1 list page (Nur): same clean settings-style rows as
  /// Step 2 — symbol, title, current-value subtitle, chevron.
  /// Every section's controls live inside its own page.
  List<Widget> _stepOne() {
    final String city = _cityController.text.trim();
    final String timezone = _timezoneController.text.trim();
    final AnchorSchedule? previewSchedule = _previewSchedule();
    final String anchorSubtitle =
        previewSchedule == null || previewSchedule.anchors.isEmpty
        ? 'Detect location first'
        : '${previewSchedule.anchors.first.name} '
              '${previewSchedule.anchors.first.timeLabel}';
    return <Widget>[
      const Text('90 days. One direction.', style: AppType.title),
      const SizedBox(height: AppSpacing.sm),
      const Text(
        'Choose your anchors now. Once you sign, rules can only become '
        'stricter — never weaker — until the 90 days end.',
        style: AppType.bodySecondary,
      ),
      const SizedBox(height: AppSpacing.lg),
      SettingsRow(
        icon: CustomIconName.spark,
        title: 'Faith / spiritual mode',
        subtitle: _faithMode.label,
        onTap: () => _openSection(
          icon: CustomIconName.spark,
          title: 'Faith / spiritual mode',
          subtitle: 'Your prayer times follow this.',
          content: _faithSection,
        ),
      ),
      if (_faithMode == FaithMode.islam)
        SettingsRow(
          icon: CustomIconName.calculator,
          title: 'Calculation method',
          locked: true,
          subtitle:
              '${_islamicMethod.label}'
              '${_hanafiAsr ? ', Hanafi Asr' : ''}',
          onTap: () => _openSection(
            icon: CustomIconName.calculator,
            title: 'Calculation method',
            subtitle: 'How prayer times are calculated.',
            locked: true,
            content: _calculationSection,
          ),
        ),
      SettingsRow(
        icon: CustomIconName.calendar,
        title: 'Seasonal observance',
        subtitle: _seasonalObservance ? 'On' : 'Off',
        onTap: () => _openSection(
          icon: CustomIconName.calendar,
          title: 'Seasonal observance',
          subtitle: 'Ramadan, Lent, Ekadashi and special days — one switch.',
          content: _seasonalSection,
        ),
      ),
      SettingsRow(
        icon: CustomIconName.locationPin,
        title: 'Location & timezone',
        locked: true,
        subtitle: city.isEmpty && timezone.isEmpty
            ? 'Not detected yet'
            : <String>[
                if (city.isNotEmpty) city,
                if (timezone.isNotEmpty) timezone,
              ].join(', '),
        onTap: () => _openSection(
          icon: CustomIconName.locationPin,
          title: 'Location & timezone',
          subtitle: 'Detect fills this for you. It locks at signing.',
          locked: true,
          content: _locationSection,
        ),
      ),
      SettingsRow(
        icon: CustomIconName.shieldPlain,
        title: 'Confirm this is really yours',
        subtitle: _timezoneConfirmed ? 'Confirmed' : 'Not confirmed',
        onTap: () => _openSection(
          icon: CustomIconName.shieldPlain,
          title: 'Confirm this is really yours',
          subtitle: 'Your prayer and lock times come from this place.',
          content: _confirmSection,
        ),
      ),
      SettingsRow(
        icon: CustomIconName.clock,
        title: "Today's anchors",
        subtitle: anchorSubtitle,
        last: true,
        onTap: () => _openSection(
          icon: CustomIconName.clock,
          title: "Today's anchors",
          subtitle:
              'Tap a time to change it, within its limit. '
              'It locks at signing.',
          content: _anchorsSection,
        ),
      ),
    ];
  }

  /// Anchor preview from the Step 1 values alone: location must be
  /// real; goal/deep-work placeholders never leave this preview.
  AnchorSchedule? _previewSchedule({bool withOffsets = true}) {
    final double? latitude = double.tryParse(_latitudeController.text.trim());
    final double? longitude = double.tryParse(_longitudeController.text.trim());
    final int? offset = int.tryParse(_offsetController.text.trim());
    final String timezone = _timezoneController.text.trim();
    if (latitude == null ||
        latitude < -90 ||
        latitude > 90 ||
        longitude == null ||
        longitude < -180 ||
        longitude > 180 ||
        (latitude == 0 && longitude == 0) ||
        offset == null ||
        offset < -720 ||
        offset > 840 ||
        !timezone.contains('/')) {
      return null;
    }
    final DateTime now = DateTime.now();
    try {
      final DisciplineContract preview = DisciplineContract(
        id: 'preview',
        faithMode: _faithMode,
        goal: 'Preview',
        startDate: DateTime.utc(now.year, now.month, now.day),
        blockedApps: const <String>{},
        gamingLimitMinutes: 0,
        notificationBlockWindows: const <BlockWindow>[],
        deepWorkBlocks: <DeepWorkBlock>[
          DeepWorkBlock(startMinute: 9 * 60, durationMinutes: 60),
        ],
        strictness: 3,
        emergencyContacts: const <String>[],
        timezoneId: timezone,
        timezoneOffsetMinutes: offset,
        latitude: latitude,
        longitude: longitude,
        seasonalObservance: _seasonalObservance,
        islamicMethod: _islamicMethod,
        asrShadowFactor: _hanafiAsr ? 2 : 1,
        anchorOffsetsMinutes: withOffsets
            ? _anchorOffsetsMinutes
            : const <String, int>{},
      );
      return scheduleFor(preview, now);
    } on Object {
      return null;
    }
  }

  List<Widget> _faithSection() {
    return <Widget>[
      FixedSelectGrid(
        labels: <String>[
          for (final FaithMode mode in FaithMode.values) mode.label,
        ],
        selected: <bool>[
          for (final FaithMode mode in FaithMode.values) _faithMode == mode,
        ],
        onTap: (int index) {
          _mutate(() => _faithMode = FaithMode.values[index]);
        },
      ),
    ];
  }

  List<Widget> _calculationSection() {
    return <Widget>[
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          FixedSelectGrid(
            labels: <String>[
              for (final IslamicCalculationMethod method
                  in IslamicCalculationMethod.values)
                method.label,
            ],
            selected: <bool>[
              for (final IslamicCalculationMethod method
                  in IslamicCalculationMethod.values)
                _islamicMethod == method,
            ],
            onTap: (int index) {
              _mutate(
                () => _islamicMethod = IslamicCalculationMethod.values[index],
              );
            },
          ),
          const SizedBox(height: AppSpacing.sm),
          ToggleRow(
            label: 'Hanafi Asr time',
            icon: CustomIconName.clock,
            subtitle:
                'On = Asr a little later (Hanafi). Off = Asr earlier. '
                'This locks at signing.',
            value: _hanafiAsr,
            onChanged: (bool value) => _mutate(() => _hanafiAsr = value),
          ),
        ],
      ),
    ];
  }

  List<Widget> _seasonalSection() {
    return <Widget>[
      ToggleRow(
        label: 'Seasonal fasting & special days',
        subtitle: 'You can turn this on later. Once on, it never turns off.',
        value: _seasonalObservance,
        onChanged: (bool value) {
          _mutate(() => _seasonalObservance = value);
        },
      ),
    ];
  }

  List<Widget> _locationSection() {
    return <Widget>[
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SecondaryButton(
            label: _locating ? 'Detecting location…' : 'Detect my location',
            busy: _locating,
            onPressed: _locating ? null : _detectLocation,
          ),
          if (_locationNote != null) ...<Widget>[
            const SizedBox(height: AppSpacing.md),
            Text(_locationNote!, style: AppType.bodySecondary),
          ],
          const SizedBox(height: AppSpacing.lg),
          AppTextField(
            controller: _cityController,
            label: 'Your city',
            hint: 'Dhaka',
            helperText: 'Detect fills this. You can also write it yourself.',
          ),
          AppTextField(
            controller: _timezoneController,
            label: 'IANA timezone',
            hint: 'Asia/Dhaka (Bangladesh)',
            helperText: 'Detect fills this. For Bangladesh it is Asia/Dhaka.',
          ),
          const SizedBox(height: AppSpacing.sm),
          AppTextField(
            controller: _offsetController,
            label: 'UTC offset in minutes',
            hint: '360',
            helperText: 'Filled from this phone. Bangladesh is 360.',
            keyboardType: TextInputType.number,
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: AppTextField(
                  controller: _latitudeController,
                  label: 'Latitude',
                  hint: '22.6847',
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                    signed: true,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: AppTextField(
                  controller: _longitudeController,
                  label: 'Longitude',
                  hint: '90.6524',
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                    signed: true,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    ];
  }

  List<Widget> _confirmSection() {
    return <Widget>[
      InkWell(
        borderRadius: BorderRadius.circular(AppRadii.lg),
        onTap: () => _mutate(() => _timezoneConfirmed = !_timezoneConfirmed),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
          child: Row(
            children: <Widget>[
              // Shield button: plain grey shield; tap -> blue + tick.
              AnimatedContainer(
                duration: const Duration(milliseconds: 250),
                width: 52,
                height: 52,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: _timezoneConfirmed
                      ? AppColors.acceptedBlue
                      : AppColors.surfaceRaised,
                  shape: BoxShape.circle,
                ),
                child: Stack(
                  alignment: Alignment.center,
                  children: <Widget>[
                    CustomIcon(
                      CustomIconName.shieldPlain,
                      size: 28,
                      color: _timezoneConfirmed
                          ? AppColors.onAccent
                          : AppColors.textSecondary,
                    ),
                    if (_timezoneConfirmed)
                      const Icon(
                        Icons.check,
                        size: 16,
                        color: AppColors.onAccent,
                      ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    Text(
                      'This place is mine',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    SizedBox(height: 3),
                    Text(
                      'Tap the shield to confirm. After signing, it '
                      'cannot be changed for 90 days.',
                      style: AppType.bodySecondary,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ];
  }

  /// Today's anchors, editable within limits (Nur): the edit is an
  /// OFFSET from the calculated daily time, never a fixed clock
  /// time, so prayer times keep moving with the sun every day.
  /// Bounds: within 90 minutes of calculated, after the previous
  /// anchor + 15 minutes, before the next anchor - 15 minutes,
  /// whichever is tighter.
  List<Widget> _anchorsSection() {
    final AnchorSchedule? chosen = _previewSchedule();
    final AnchorSchedule? calculated = _previewSchedule(withOffsets: false);
    if (chosen == null || calculated == null) {
      return const <Widget>[
        Text(
          'Detect your location first. Your fixed times for today '
          'will show here.',
          style: AppType.bodySecondary,
        ),
      ];
    }
    final Map<String, Anchor> calculatedById = <String, Anchor>{
      for (final Anchor a in calculated.anchors) a.id: a,
    };
    return <Widget>[
      const Text(
        'Times move a little every day with the sun. Your change '
        'is kept as minutes before or after the calculated time, '
        'so it moves with it. Lock starts from your time.',
        style: AppType.bodySecondary,
      ),
      const SizedBox(height: AppSpacing.sm),
      for (int i = 0; i < chosen.anchors.length; i++)
        _anchorRow(chosen, calculatedById, i),
    ];
  }

  Widget _anchorRow(
    AnchorSchedule chosen,
    Map<String, Anchor> calculatedById,
    int index,
  ) {
    final Anchor anchor = chosen.anchors[index];
    final Anchor calc = calculatedById[anchor.id] ?? anchor;
    final int offset = _anchorOffsetsMinutes[anchor.id] ?? 0;
    final int calcAbs = calc.absoluteStartMinute;
    int lowAbs = calcAbs - 90;
    int highAbs = calcAbs + 90;
    if (index > 0) {
      final int prev = chosen.anchors[index - 1].absoluteStartMinute + 15;
      if (prev > lowAbs) lowAbs = prev;
    }
    if (index + 1 < chosen.anchors.length) {
      final int next = chosen.anchors[index + 1].absoluteStartMinute - 15;
      if (next < highAbs) highAbs = next;
    }
    if (lowAbs > highAbs) {
      lowAbs = calcAbs;
      highAbs = calcAbs;
    }
    final String offsetLabel = offset == 0
        ? 'calculated time'
        : '${offset > 0 ? '+' : ''}${offset}m';
    return Container(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.border, width: 0.7)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          TimePickerRow(
            label: anchor.name,
            minuteOfDay: anchor.minuteOfDay,
            onChanged: (int picked) {
              int diff = picked - calc.minuteOfDay;
              if (diff > 720) diff -= 1440;
              if (diff < -720) diff += 1440;
              final int wantedAbs = calcAbs + diff;
              final int clampedAbs = wantedAbs.clamp(lowAbs, highAbs);
              _mutate(() {
                final int newOffset = clampedAbs - calcAbs;
                if (newOffset == 0) {
                  _anchorOffsetsMinutes.remove(anchor.id);
                } else {
                  _anchorOffsetsMinutes[anchor.id] = newOffset;
                }
              });
              if (clampedAbs != wantedAbs) {
                _showError(
                  '${anchor.name} can be '
                  '${formatMinute12(lowAbs)} - ${formatMinute12(highAbs)} '
                  'only.',
                );
              }
            },
          ),
          Text(
            'Calculated today ${calc.timeLabel}, your time '
            '${anchor.timeLabel} ($offsetLabel). '
            'Limit ${formatMinute12(lowAbs)} - '
            '${formatMinute12(highAbs)}.',
            style: AppType.caption,
          ),
          if (offset != 0)
            TextButton(
              onPressed: () =>
                  _mutate(() => _anchorOffsetsMinutes.remove(anchor.id)),
              child: const Text('Use calculated time'),
            ),
        ],
      ),
    );
  }

  final TextEditingController _websiteController = TextEditingController();

  /// Blocked websites + unlock task section.
  List<Widget> _websiteSection() {
    final List<String> sites = _blockedWebsites.toList()..sort();
    return <Widget>[
      const Text(
        'Block a whole site, or only part of it. '
        'youtube.com/shorts blocks Shorts, youtube.com stays open.',
        style: AppType.bodySecondary,
      ),
      const SizedBox(height: AppSpacing.md),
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
      SecondaryButton(
        label: 'Add blocked website',
        onPressed: () {
          final String? site = normalizeBlockedWebsite(_websiteController.text);
          if (site == null) {
            showAppMessage(
              context,
              'Write a real website, like youtube.com/shorts.',
            );
            return;
          }
          _mutate(() {
            _blockedWebsites.add(site);
            _websiteController.clear();
          });
        },
      ),
      const SizedBox(height: AppSpacing.xl),
      const Text('Unlock task', style: AppType.sectionHeader),
      const SizedBox(height: AppSpacing.sm),
      const Text(
        'Before an emergency key can be spent. '
        'After signing it can only get harder.',
        style: AppType.bodySecondary,
      ),
      const SizedBox(height: AppSpacing.md),
      for (final UnlockTask task in UnlockTask.values)
        SettingsRow(
          icon: CustomIconName.key,
          title: task.label,
          subtitle: task.description,
          last: task == UnlockTask.sentence,
          onTap: () => _mutate(() => _unlockTask = task),
        ),
      RuleRow(label: 'Chosen unlock task', value: _unlockTask.label),
    ];
  }

  /// Step 2 list page (Nur): clean settings-style rows only —
  /// symbol, title, short current-value subtitle, chevron. Every
  /// section's details and controls live inside its own page.
  List<Widget> _stepTwo() {
    final String goal = _goalController.text.trim();
    final int blockedCount = _blockedApps.length;
    final int gamingCount = _gamingApps.length;
    final int allowedCount = _whitelistApps.length;
    final int contactCount = _emergencyContacts.length;
    return <Widget>[
      const Text('Goal & non-negotiables', style: AppType.title),
      const SizedBox(height: AppSpacing.sm),
      const Text(
        'Choose carefully. After signing, these rules can only become '
        'stricter for 90 days.',
        style: AppType.bodySecondary,
      ),
      const SizedBox(height: AppSpacing.lg),
      SettingsRow(
        icon: CustomIconName.flag,
        title: 'Your 90-day goal',
        subtitle: goal.isEmpty ? 'Not written yet' : goal,
        onTap: () => _openSection(
          icon: CustomIconName.flag,
          title: 'Your 90-day goal',
          subtitle: 'What you will achieve in 90 days.',
          content: _goalSection,
        ),
      ),
      SettingsRow(
        icon: CustomIconName.lock,
        title: 'Block social / short-form apps',
        subtitle: blockedCount == 0
            ? 'No apps blocked yet'
            : '$blockedCount ${blockedCount == 1 ? 'app' : 'apps'} blocked'
                  '${_blockShortVideo ? ', Reels / Shorts blocked' : ''}',
        onTap: () => _openSection(
          icon: CustomIconName.lock,
          title: 'Block social / short-form apps',
          subtitle: 'These apps stay blocked in locked time.',
          content: _blockSection,
        ),
      ),
      SettingsRow(
        icon: CustomIconName.timer,
        title: 'Delay to open',
        subtitle: _delaySeconds == 0
            ? 'Off. Blocked apps never open'
            : 'Breathe $_delaySeconds seconds, then '
                  '$delaySessionMinutes minutes',
        onTap: () => _openSection(
          icon: CustomIconName.timer,
          title: 'Delay to open',
          subtitle: 'A breathing pause before a blocked app opens.',
          content: _delaySection,
        ),
      ),
      SettingsRow(
        icon: CustomIconName.lock,
        title: 'Blocked websites',
        subtitle: _blockedWebsites.isEmpty
            ? 'No websites blocked'
            : '${_blockedWebsites.length} blocked, '
                  'unlock task: ${_unlockTask.label}',
        onTap: () => _openSection(
          icon: CustomIconName.lock,
          title: 'Blocked websites',
          subtitle: 'Sites blocked in browsers, unlock task.',
          content: _websiteSection,
        ),
      ),
      SettingsRow(
        icon: CustomIconName.gamepad,
        title: 'Gaming caps',
        subtitle:
            '${formatDurationMinutes(_gamingLimitMinutes)}/day'
            '${gamingCount == 0 ? '' : ', $gamingCount gaming ${gamingCount == 1 ? 'app' : 'apps'}'}',
        onTap: () => _openSection(
          icon: CustomIconName.gamepad,
          title: 'Gaming caps',
          subtitle: 'How much gaming is allowed.',
          content: _gamingSection,
        ),
      ),
      SettingsRow(
        icon: CustomIconName.shieldCheck,
        title: 'Always-allowed apps',
        locked: true,
        subtitle: allowedCount == 0
            ? 'None chosen'
            : '$allowedCount ${allowedCount == 1 ? 'app' : 'apps'} always open',
        onTap: () => _openSection(
          icon: CustomIconName.shieldCheck,
          title: 'Always-allowed apps',
          subtitle: 'These always stay open. Locked at signing.',
          locked: true,
          content: _whitelistSection,
        ),
      ),
      SettingsRow(
        icon: CustomIconName.bellOff,
        title: 'Notification block windows',
        subtitle: _notificationWindows.isEmpty
            ? 'No silent time'
            : _windowLabel12(_notificationWindows.first) +
                  (_notificationWindows.length > 1
                      ? ', +${_notificationWindows.length - 1} more'
                      : ''),
        onTap: () => _openSection(
          icon: CustomIconName.bellOff,
          title: 'Notification block windows',
          subtitle: 'Notifications stay silent in this time.',
          content: _notificationSection,
        ),
      ),
      SettingsRow(
        icon: CustomIconName.timer,
        title: 'Deep work blocks',
        subtitle: _deepWorkBlocks.isEmpty
            ? 'Not added yet'
            : '${_deepWorkBlocks.length} '
                  '${_deepWorkBlocks.length == 1 ? 'block' : 'blocks'}, '
                  '${formatMinute12(_deepWorkBlocks.first.startMinute)}',
        onTap: () => _openSection(
          icon: CustomIconName.timer,
          title: 'Deep work blocks',
          subtitle: 'Your focused work time. Add at least one.',
          content: _deepWorkSection,
        ),
      ),
      SettingsRow(
        icon: CustomIconName.lock,
        title: 'My lock time',
        subtitle: _customLockWindows.isEmpty
            ? 'Optional. Your own daily lock.'
            : _windowLabel12(_customLockWindows.first) +
                  (_customLockWindows.length > 1
                      ? ', +${_customLockWindows.length - 1} more'
                      : ''),
        onTap: () => _openSection(
          icon: CustomIconName.lock,
          title: 'My lock time',
          subtitle: 'Your own lock, every day. Optional.',
          content: _customLockSection,
        ),
      ),
      SettingsRow(
        icon: CustomIconName.shield,
        title: 'Strictness',
        subtitle: 'Level $_strictness, ${strictnessLabel(_strictness)}',
        onTap: () => _openSection(
          icon: CustomIconName.shield,
          title: 'Strictness',
          subtitle: 'How hard the lock will be. 5 is the hardest.',
          content: _strictnessSection,
        ),
      ),
      SettingsRow(
        icon: CustomIconName.layers,
        title: 'Import my rules',
        subtitle: 'Paste rules from another phone. Review before signing',
        onTap: () => _openSection(
          icon: CustomIconName.layers,
          title: 'Import my rules',
          subtitle: 'Rules only. Nothing signs itself.',
          content: _importSection,
        ),
      ),
      SettingsRow(
        icon: CustomIconName.phone,
        title: 'Emergency contacts',
        subtitle: contactCount == 0
            ? 'Not added'
            : '$contactCount ${contactCount == 1 ? 'person' : 'people'}',
        last: true,
        onTap: () => _openSection(
          icon: CustomIconName.phone,
          title: 'Emergency contacts',
          subtitle: 'Two different people who can always reach you.',
          content: _contactsSection,
        ),
      ),
    ];
  }

  /// Opens one Step 1/2 section as its own page: back arrow, symbol +
  /// title, the section's explanation and controls, Done button.
  /// State stays in this screen; [_revision] keeps page and list
  /// showing the same values, and the error pill works here too.
  Future<void> _openSection({
    required CustomIconName icon,
    required String title,
    required String subtitle,
    required List<Widget> Function() content,
    bool locked = false,
  }) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (BuildContext pageContext) {
          return Scaffold(
            backgroundColor: AppColors.background,
            body: SafeArea(
              child: Stack(
                children: <Widget>[
                  ListenableBuilder(
                    listenable: _revision,
                    builder: (BuildContext context, Widget? child) {
                      return Column(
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
                                    onTap: () =>
                                        Navigator.of(pageContext).pop(),
                                    customBorder: const CircleBorder(),
                                    child: const SizedBox(
                                      width: 44,
                                      height: 44,
                                      child: Center(
                                        child: CustomIcon(
                                          CustomIconName.arrowLeft,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: AppSpacing.md),
                                Padding(
                                  padding: const EdgeInsets.only(top: 8),
                                  child: Tooltip(
                                    message: title,
                                    child: CustomIcon(icon, size: 24),
                                  ),
                                ),
                                const SizedBox(width: AppSpacing.md),
                                Expanded(
                                  child: Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: <Widget>[
                                        Row(
                                          children: <Widget>[
                                            Flexible(
                                              child: Text(
                                                title,
                                                style: AppType.sectionTitle,
                                              ),
                                            ),
                                            if (locked) ...<Widget>[
                                              const SizedBox(width: 6),
                                              const CustomIcon(
                                                CustomIconName.lock,
                                                size: 17,
                                              ),
                                            ],
                                          ],
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          subtitle,
                                          style: AppType.sectionSubtitle,
                                        ),
                                      ],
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
                              children: content(),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(
                              AppSpacing.xl,
                              AppSpacing.sm,
                              AppSpacing.xl,
                              AppSpacing.lg,
                            ),
                            child: PrimaryButton(
                              label: 'Done',
                              onPressed: () => Navigator.of(pageContext).pop(),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                  _errorPill(),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (mounted) {
      // Refresh list subtitles (goal text, contacts, counts).
      setState(() {});
    }
  }

  /// Floating top error pill, shared by the main page and section
  /// pages. One error at a time (Nur).
  Widget _errorPill() {
    return Positioned(
      // Below the page header so it never covers the back button;
      // ErrorBanner's own xl margin aligns it with the content.
      top: 68,
      left: 0,
      right: 0,
      child: IgnorePointer(
        ignoring: _error == null,
        child: AnimatedSlide(
          offset: _error == null ? const Offset(0, -1.5) : Offset.zero,
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeOutCubic,
          child: AnimatedOpacity(
            opacity: _error == null ? 0 : 1,
            duration: const Duration(milliseconds: 250),
            child: _error == null
                ? const SizedBox.shrink()
                : GestureDetector(
                    onTap: () => setState(_clearError),
                    child: Material(
                      color: Colors.transparent,
                      child: ErrorBanner(_error!),
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  List<Widget> _goalSection() {
    return <Widget>[
      const Text(
        'One clear goal for the next 90 days. After signing it '
        'cannot change, so write what you truly want.',
        style: AppType.bodySecondary,
      ),
      const SizedBox(height: AppSpacing.lg),
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          TextField(
            controller: _goalController,
            minLines: 5,
            maxLines: 8,
            maxLength: 120,
            textCapitalization: TextCapitalization.sentences,
            style: AppType.body.copyWith(fontSize: 17, height: 1.45),
            decoration: const InputDecoration(
              hintText: 'Pray on time, study 4 hours daily, no games',
              counterText: '',
              contentPadding: EdgeInsets.all(AppSpacing.lg),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Align(
            alignment: Alignment.centerRight,
            child: ValueListenableBuilder<TextEditingValue>(
              valueListenable: _goalController,
              builder:
                  (BuildContext context, TextEditingValue value, Widget? _) {
                    return Text(
                      '${value.text.length} / 120',
                      style: AppType.caption,
                    );
                  },
            ),
          ),
        ],
      ),
    ];
  }

  List<Widget> _blockSection() {
    // Suggestions that are not installed stay hidden once the
    // phone's app list is known; until then (or if listing fails)
    // every suggestion shows, so selection is never blocked.
    final List<MapEntry<String, String>> visiblePresets = socialPresetApps
        .entries
        .where(
          (MapEntry<String, String> preset) =>
              !_installedAppsReady || _installedPackages.contains(preset.value),
        )
        .toList();
    return <Widget>[
      const Text(
        'Apps on your phone that waste your time start already '
        'marked. Tap one to cancel it. In locked time these apps '
        'stay blocked, and after signing you can only add more.',
        style: AppType.bodySecondary,
      ),
      const SizedBox(height: AppSpacing.lg),
      if (_installedAppsLoading)
        const Padding(
          padding: EdgeInsets.only(bottom: AppSpacing.md),
          child: Row(
            children: <Widget>[
              SizedBox(
                width: AppSpacing.lg,
                height: AppSpacing.lg,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              SizedBox(width: AppSpacing.md),
              Text('Finding apps on your phone…', style: AppType.bodySecondary),
            ],
          ),
        ),
      const Text('Smart suggestions', style: AppType.sectionHeader),
      const SizedBox(height: AppSpacing.md),
      if (visiblePresets.isEmpty)
        const Text(
          'None of the suggested apps are on this phone. '
          'Choose your apps below.',
          style: AppType.bodySecondary,
        )
      else
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: <Widget>[
            for (final MapEntry<String, String> preset in visiblePresets)
              _suggestionPill(
                packageName: preset.value,
                label: preset.key,
                selected: _presetApps.contains(preset.value),
                onTap: () {
                  _mutate(() {
                    _blockSelectionTouched = true;
                    if (_presetApps.contains(preset.value)) {
                      _presetApps.remove(preset.value);
                    } else {
                      _presetApps.add(preset.value);
                    }
                  });
                },
              ),
          ],
        ),
      const SizedBox(height: AppSpacing.lg),
      _selectedAppChips(_customBlockedApps, (String pkg) {
        _blockSelectionTouched = true;
        _customBlockedApps.remove(pkg);
      }),
      PlusAddButton(
        label: 'Add app from phone',
        onPressed: _installedAppsReady ? _chooseBlockedApps : null,
      ),
      if (!_installedAppsLoading && !_installedAppsReady)
        const Padding(
          padding: EdgeInsets.only(top: AppSpacing.sm),
          child: Text(
            'App list is not available here. Use the suggestions above.',
            style: AppType.caption,
          ),
        ),
      ToggleRow(
        label: 'Block Reels, Shorts and feed scrolling',
        icon: CustomIconName.lock,
        offIcon: CustomIconName.lockOpen,
        subtitle:
            'You can enter Facebook to reach Messenger and X to '
            'watch long video, but Reels, Shorts and feed '
            'scrolling are blocked. For YouTube lessons there is '
            'Study mode on Today: watching allowed, Shorts and '
            'scrolling still blocked. '
            'You can turn this on later. Once on, it never turns off.',
        value: _blockShortVideo,
        onChanged: (bool value) {
          _mutate(() => _blockShortVideo = value);
        },
      ),
      if (_blockShortVideo) ...<Widget>[
        const SizedBox(height: AppSpacing.lg),
        const AnimatedScrollHero(),
        const SizedBox(height: AppSpacing.lg),
        const Text('Select plan', style: AppType.sectionHeader),
        const SizedBox(height: AppSpacing.sm),
        const Text(
          'After signing the plan can only get stricter.',
          style: AppType.bodySecondary,
        ),
        const SizedBox(height: AppSpacing.md),
        ScrollPlanCards(
          selected: _scrollPlan,
          onTap: (ScrollPlan plan) => _mutate(() => _scrollPlan = plan),
        ),
        const SizedBox(height: AppSpacing.lg),
        const Text('Daily reels limit', style: AppType.sectionHeader),
        const SizedBox(height: AppSpacing.sm),
        const Text(
          'Scrolls per day across Facebook, Instagram, YouTube '
          'and X. After signing it can only go down.',
          style: AppType.bodySecondary,
        ),
        const SizedBox(height: AppSpacing.md),
        FixedSelectGrid(
          labels: const <String>[
            '10 a day',
            '20 a day',
            '50 a day',
            'No limit',
          ],
          selected: <bool>[
            _reelsDailyLimit == 10,
            _reelsDailyLimit == 20,
            _reelsDailyLimit == 50,
            _reelsDailyLimit == 0,
          ],
          onTap: (int i) =>
              _mutate(() => _reelsDailyLimit = const <int>[10, 20, 50, 0][i]),
        ),
        const SizedBox(height: AppSpacing.lg),
        const Text('Social time a day', style: AppType.sectionHeader),
        const SizedBox(height: AppSpacing.sm),
        const Text(
          'All blocked social apps together share this time. '
          'After signing it can only go down.',
          style: AppType.bodySecondary,
        ),
        const SizedBox(height: AppSpacing.md),
        FixedSelectGrid(
          labels: const <String>['30 min', '1 hour', '2 hours', 'No limit'],
          selected: <bool>[
            _socialDailyLimitMinutes == 30,
            _socialDailyLimitMinutes == 60,
            _socialDailyLimitMinutes == 120,
            _socialDailyLimitMinutes == 0,
          ],
          onTap: (int i) => _mutate(
            () => _socialDailyLimitMinutes = const <int>[30, 60, 120, 0][i],
          ),
        ),
      ],
    ];
  }

  /// Delay-to-open plan (idea adapted from Nudge; original
  /// code): chosen here, before signing. Off is the hard block.
  /// After signing the delay can only get longer, and a hard
  /// block can never become a delay.
  List<Widget> _delaySection() {
    return <Widget>[
      const Text(
        'When you tap a blocked app, the lock screen makes you '
        'breathe and wait. Then you may open it for '
        '$delaySessionMinutes minutes, or walk away. When the '
        'minutes end, the lock screen returns by itself. '
        'Prayer, deep work, my lock time and night lock never '
        'open this way. Choose carefully: after signing, the '
        'wait can only get longer.',
        style: AppType.bodySecondary,
      ),
      const SizedBox(height: AppSpacing.lg),
      FixedSelectGrid(
        labels: const <String>[
          'Off, hard block',
          'Wait 10 seconds',
          'Wait 30 seconds',
          'Wait 60 seconds',
        ],
        selected: <bool>[
          for (final int option in delaySecondOptions)
            _delaySeconds == option,
        ],
        onTap: (int i) =>
            _mutate(() => _delaySeconds = delaySecondOptions[i]),
      ),
      const SizedBox(height: AppSpacing.md),
      Text(
        _delaySeconds == 0
            ? 'Blocked apps never open during the contract.'
            : 'Breathe $_delaySeconds seconds, then open for '
                  '$delaySessionMinutes minutes. Walking away is '
                  'counted as a win on Today.',
        style: AppType.bodySecondary,
      ),
    ];
  }

  /// Import rules exported from another phone. This only
  /// prefills the draft: every value stays reviewable and
  /// changeable until signing, and nothing signs itself.
  List<Widget> _importSection() {
    return <Widget>[
      ImportRulesSection(
        explanation:
            'Paste a rules text exported from Military Proton. '
            'It fills this setup with those rules. Check every '
            'section after importing: what you sign is what '
            'locks for 90 days.',
        buttonLabel: 'Import these rules',
        onImport: _applyImportedRules,
      ),
    ];
  }

  Future<String?> _applyImportedRules(ImportedRules rules) async {
    final Set<String> blocked = rules.blockedApps ?? _blockedApps;
    final Set<String> gaming = rules.gamingApps ?? _gamingApps;
    final Set<String> whitelist = rules.whitelistApps ?? _whitelistApps;
    if (whitelist.intersection(blocked).isNotEmpty ||
        whitelist.intersection(gaming).isNotEmpty) {
      return 'An always-allowed app is also blocked in those '
          'rules. Nothing was imported.';
    }
    _mutate(() {
      _blockSelectionTouched = true;
      if (rules.faithMode != null) _faithMode = rules.faithMode!;
      if (rules.blockedApps != null) {
        _presetApps
          ..clear()
          ..addAll(
            rules.blockedApps!.where(socialPresetApps.values.contains),
          );
        _customBlockedApps
          ..clear()
          ..addAll(
            rules.blockedApps!.where(
              (String app) =>
                  !socialPresetApps.values.contains(app) &&
                  !isProtectedPackage(app),
            ),
          );
      }
      if (rules.gamingApps != null) {
        _customGamingApps
          ..clear()
          ..addAll(
            rules.gamingApps!.where(
              (String app) => !isProtectedPackage(app),
            ),
          );
      }
      if (rules.whitelistApps != null) {
        _customWhitelistApps
          ..clear()
          ..addAll(
            rules.whitelistApps!.where(
              (String app) => !isProtectedPackage(app),
            ),
          );
      }
      if (rules.gamingLimitMinutes != null) {
        _gamingLimitMinutes = rules.gamingLimitMinutes!;
      }
      if (rules.gamingWeeklyLimitMinutes != null) {
        _gamingWeeklyLimitMinutes = rules.gamingWeeklyLimitMinutes!;
      }
      if (rules.blockShortVideo != null) {
        _blockShortVideo = rules.blockShortVideo!;
      }
      if (rules.scrollPlan != null) _scrollPlan = rules.scrollPlan!;
      if (rules.blockedWebsites != null) {
        _blockedWebsites
          ..clear()
          ..addAll(rules.blockedWebsites!);
      }
      if (rules.unlockTask != null) _unlockTask = rules.unlockTask!;
      if (rules.delaySeconds != null) _delaySeconds = rules.delaySeconds!;
      if (rules.reelsDailyLimit != null) {
        _reelsDailyLimit = rules.reelsDailyLimit!;
      }
      if (rules.socialDailyLimitMinutes != null) {
        _socialDailyLimitMinutes = rules.socialDailyLimitMinutes!;
      }
      if (rules.notificationBlockWindows != null) {
        _notificationWindows
          ..clear()
          ..addAll(rules.notificationBlockWindows!);
      }
      if (rules.deepWorkBlocks != null) {
        _deepWorkBlocks
          ..clear()
          ..addAll(rules.deepWorkBlocks!);
      }
      if (rules.customLockWindows != null) {
        _customLockWindows
          ..clear()
          ..addAll(rules.customLockWindows!);
      }
      if (rules.strictness != null) _strictness = rules.strictness!;
      if (rules.seasonalObservance != null) {
        _seasonalObservance = rules.seasonalObservance!;
      }
      if (rules.islamicMethod != null) {
        _islamicMethod = rules.islamicMethod!;
      }
      if (rules.asrShadowFactor != null) {
        _hanafiAsr = rules.asrShadowFactor == 2;
      }
    });
    if (mounted) {
      showAppMessage(
        context,
        'Rules imported. Review every section before signing.',
      );
    }
    return null;
  }

  List<Widget> _gamingSection() {
    return <Widget>[
      const Text(
        'Pick your games, then set how much gaming time is allowed. '
        'All games together share the limit. After signing the '
        'limit can only go down.',
        style: AppType.bodySecondary,
      ),
      const SizedBox(height: AppSpacing.lg),
      _selectedAppChips(_customGamingApps, _customGamingApps.remove),
      PlusAddButton(
        label: 'Add gaming app',
        onPressed: _installedAppsReady ? _chooseGamingApps : null,
      ),
      if (!_installedAppsLoading && !_installedAppsReady)
        const Padding(
          padding: EdgeInsets.only(top: AppSpacing.sm),
          child: Text(
            'App list is not available here on this phone.',
            style: AppType.caption,
          ),
        ),
      const SizedBox(height: AppSpacing.sm),
      ValueSliderRow(
        label: 'Maximum gaming per day',
        subtitle: 'All gaming apps together, every day.',
        valueText: formatDurationMinutes(_gamingLimitMinutes),
        value: _gamingLimitMinutes.toDouble(),
        min: 0,
        max: 240,
        divisions: 48,
        step: 5,
        onChanged: (double value) {
          _mutate(() {
            _gamingLimitMinutes = value.round();
            if (_gamingWeeklyLimitMinutes < _gamingLimitMinutes) {
              _gamingWeeklyLimitMinutes = _gamingLimitMinutes;
            }
            if (_gamingWeeklyLimitMinutes > _gamingLimitMinutes * 7) {
              _gamingWeeklyLimitMinutes = _gamingLimitMinutes * 7;
            }
          });
        },
      ),
      const SizedBox(height: AppSpacing.lg),
      ValueSliderRow(
        label: 'Maximum gaming per week',
        subtitle:
            'All gaming apps together, every week. '
            'At most the daily limit times 7.',
        valueText: formatDurationMinutes(_gamingWeeklyLimitMinutes),
        value: _gamingWeeklyLimitMinutes.toDouble(),
        min: 0,
        max: (_gamingLimitMinutes * 7).toDouble().clamp(30, 1680),
        divisions: 56,
        step: 30,
        onChanged: (double value) {
          _mutate(() {
            final int picked = value.round();
            _gamingWeeklyLimitMinutes = picked < _gamingLimitMinutes
                ? _gamingLimitMinutes
                : (picked > _gamingLimitMinutes * 7
                      ? _gamingLimitMinutes * 7
                      : picked);
          });
        },
      ),
    ];
  }

  List<Widget> _whitelistSection() {
    return <Widget>[
      const Text(
        'Apps that always stay open, even in locked windows. '
        'Chosen only now and locked at signing — this list can '
        'never be widened later, so choose carefully.',
        style: AppType.bodySecondary,
      ),
      const SizedBox(height: AppSpacing.lg),
      _selectedAppChips(_customWhitelistApps, _customWhitelistApps.remove),
      PlusAddButton(
        label: 'Add always-allowed app',
        onPressed: _installedAppsReady ? _chooseWhitelistApps : null,
      ),
      if (!_installedAppsLoading && !_installedAppsReady)
        const Padding(
          padding: EdgeInsets.only(top: AppSpacing.sm),
          child: Text(
            'App list is not available here on this phone.',
            style: AppType.caption,
          ),
        ),
    ];
  }

  List<String> warningsFor(BlockWindow window) {
    final AnchorSchedule? schedule = _previewSchedule();
    return customLockOverlapWarnings(
      window,
      deepWorkBlocks: _deepWorkBlocks,
      anchorWindows: <(String, BlockWindow)>[
        if (schedule != null)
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

  List<Widget> _notificationSection() {
    final int total = _notificationWindows.fold<int>(
      0,
      (int sum, BlockWindow w) => sum + w.durationMinutes,
    );
    return <Widget>[
      const Text(
        'Lights out at 10:00 PM. The phone stays silent all '
        'night, so the morning starts with no notifications '
        'waiting. Emergency calls, alarms and bank codes '
        'always come through.',
        style: AppType.bodySecondary,
      ),
      const SizedBox(height: AppSpacing.lg),
      Text(
        'Silent ${formatDurationMinutes(total)} a day in total.',
        style: AppType.bodySecondary,
      ),
      const SizedBox(height: AppSpacing.xl),
      for (int i = 0; i < _notificationWindows.length; i++) ...<Widget>[
        if (i > 0) const SizedBox(height: AppSpacing.xl),
        Stack(
          clipBehavior: Clip.none,
          children: <Widget>[
            Container(
              padding: const EdgeInsets.all(AppSpacing.lg),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(AppRadii.md),
                border: Border.all(color: AppColors.border),
              ),
              child: WindowPickerRow(
                window: _notificationWindows[i],
                onChanged: (BlockWindow window) {
                  final bool duplicate = _notificationWindows
                      .asMap()
                      .entries
                      .any(
                        (MapEntry<int, BlockWindow> e) =>
                            e.key != i &&
                            e.value.startMinute == window.startMinute &&
                            e.value.endMinute == window.endMinute,
                      );
                  if (duplicate) {
                    _showError('This silent time is already added.');
                    return;
                  }
                  _mutate(() => _notificationWindows[i] = window);
                },
              ),
            ),
            Positioned(
              top: -16,
              right: -12,
              child: Material(
                color: AppColors.danger,
                shape: const CircleBorder(),
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: () {
                    _mutate(() => _notificationWindows.removeAt(i));
                  },
                  child: const SizedBox(
                    width: 44,
                    height: 44,
                    child: Icon(
                      Icons.close,
                      size: 18,
                      color: AppColors.onAccent,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
      const SizedBox(height: AppSpacing.md),
      SecondaryButton(
        label: 'Add silent time',
        onPressed: () {
          final bool duplicate = _notificationWindows.any(
            (BlockWindow w) =>
                w.startMinute == 21 * 60 && w.endMinute == 22 * 60,
          );
          if (duplicate) {
            _showError(
              'This time is already added. Change its time '
              'first, then add another.',
            );
            return;
          }
          _mutate(
            () => _notificationWindows.add(
              BlockWindow(
                startMinute: 21 * 60,
                endMinute: 22 * 60,
                label: 'Wind down',
              ),
            ),
          );
        },
      ),
    ];
  }

  List<Widget> _deepWorkSection() {
    return <Widget>[
      const Text(
        'Your focused work time. In this time the phone locks. '
        'Add at least one block.',
        style: AppType.bodySecondary,
      ),
      const SizedBox(height: AppSpacing.xl),
      for (int i = 0; i < _deepWorkBlocks.length; i++) ...<Widget>[
        if (i > 0) const SizedBox(height: AppSpacing.xl),
        Stack(
          clipBehavior: Clip.none,
          children: <Widget>[
            Container(
              padding: const EdgeInsets.all(AppSpacing.lg),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(AppRadii.md),
                border: Border.all(color: AppColors.border),
              ),
              child: WindowPickerRow(
                window: _deepWorkBlocks[i].asWindow,
                onChanged: (BlockWindow window) {
                  if (window.durationMinutes < 15 ||
                      window.durationMinutes > 12 * 60 ||
                      window.isFullDay) {
                    _showError('Deep work: 15 minutes to 12 hours.');
                    return;
                  }
                  final bool duplicate = _deepWorkBlocks.asMap().entries.any(
                    (MapEntry<int, DeepWorkBlock> e) =>
                        e.key != i &&
                        e.value.startMinute == window.startMinute &&
                        e.value.durationMinutes == window.durationMinutes,
                  );
                  if (duplicate) {
                    _showError('This deep work time is already added.');
                    return;
                  }
                  _mutate(
                    () => _deepWorkBlocks[i] = DeepWorkBlock(
                      startMinute: window.startMinute,
                      durationMinutes: window.durationMinutes,
                    ),
                  );
                },
              ),
            ),
            Positioned(
              top: -16,
              right: -12,
              child: Material(
                color: AppColors.danger,
                shape: const CircleBorder(),
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: () {
                    _mutate(() => _deepWorkBlocks.removeAt(i));
                  },
                  child: const SizedBox(
                    width: 44,
                    height: 44,
                    child: Icon(
                      Icons.close,
                      size: 18,
                      color: AppColors.onAccent,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
      const SizedBox(height: AppSpacing.md),
      SecondaryButton(
        label: 'Add deep work time',
        onPressed: () {
          final bool duplicate = _deepWorkBlocks.any(
            (DeepWorkBlock b) =>
                b.startMinute == 9 * 60 && b.durationMinutes == 90,
          );
          if (duplicate) {
            _showError(
              'This time is already added. Change its time '
              'first, then add another.',
            );
            return;
          }
          _mutate(
            () => _deepWorkBlocks.add(
              DeepWorkBlock(startMinute: 9 * 60, durationMinutes: 90),
            ),
          );
        },
      ),
    ];
  }

  List<Widget> _customLockSection() {
    return <Widget>[
      const Text(
        'Your own lock time, every day. In this time the whole '
        'phone locks and stays silent. Only emergency calls '
        'come through. Sit and study, or do your work. '
        'After signing you can only add or extend it.',
        style: AppType.bodySecondary,
      ),
      const SizedBox(height: AppSpacing.xl),
      for (int i = 0; i < _customLockWindows.length; i++) ...<Widget>[
        if (i > 0) const SizedBox(height: AppSpacing.xl),
        Stack(
          clipBehavior: Clip.none,
          children: <Widget>[
            Container(
              padding: const EdgeInsets.all(AppSpacing.lg),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(AppRadii.md),
                border: Border.all(color: AppColors.border),
              ),
              child: WindowPickerRow(
                window: _customLockWindows[i],
                onChanged: (BlockWindow window) {
                  if (window.durationMinutes < 15 ||
                      window.durationMinutes > 12 * 60 ||
                      window.isFullDay) {
                    _showError('My lock time: 15 minutes to 12 hours.');
                    return;
                  }
                  _mutate(() => _customLockWindows[i] = window);
                },
              ),
            ),
            Positioned(
              top: -16,
              right: -12,
              child: Material(
                color: AppColors.danger,
                shape: const CircleBorder(),
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: () {
                    _mutate(() => _customLockWindows.removeAt(i));
                  },
                  child: const SizedBox(
                    width: 44,
                    height: 44,
                    child: Icon(
                      Icons.close,
                      size: 18,
                      color: AppColors.onAccent,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        for (final String warning in warningsFor(_customLockWindows[i]))
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: Text(
              warning,
              style: AppType.bodySecondary.copyWith(color: AppColors.danger),
            ),
          ),
      ],
      const SizedBox(height: AppSpacing.md),
      SecondaryButton(
        label: 'Add bedtime lock 10:30 PM - 5:00 AM',
        onPressed: () {
          final bool duplicate = _customLockWindows.any(
            (BlockWindow w) =>
                w.startMinute == 22 * 60 + 30 && w.endMinute == 5 * 60,
          );
          if (duplicate) {
            _showError('Bedtime lock is already added.');
            return;
          }
          _mutate(
            () => _customLockWindows.add(
              BlockWindow(
                startMinute: 22 * 60 + 30,
                endMinute: 5 * 60,
                label: 'Bedtime',
              ),
            ),
          );
        },
      ),
      const SizedBox(height: AppSpacing.md),
      PlusAddButton(
        label: 'Add my lock time',
        onPressed: () {
          final bool duplicate = _customLockWindows.any(
            (BlockWindow w) =>
                w.startMinute == 19 * 60 && w.endMinute == 20 * 60,
          );
          if (duplicate) {
            _showError(
              'This time is already added. Change its time '
              'first, then add another.',
            );
            return;
          }
          _mutate(
            () => _customLockWindows.add(
              BlockWindow(
                startMinute: 19 * 60,
                endMinute: 20 * 60,
                label: 'My lock time',
              ),
            ),
          );
        },
      ),
    ];
  }

  List<Widget> _strictnessSection() {
    return <Widget>[
      const Text(
        'How hard the lock will be when you try to open a blocked '
        'app. Level 1 is the lightest, level 5 Military is the '
        'hardest. After signing you can only raise it, never '
        'lower it.',
        style: AppType.bodySecondary,
      ),
      const SizedBox(height: AppSpacing.lg),
      FixedSelectGrid(
        labels: <String>[
          for (int level = 1; level <= 5; level++)
            '$level, ${strictnessLabel(level)}',
        ],
        selected: <bool>[
          for (int level = 1; level <= 5; level++) _strictness == level,
        ],
        onTap: (int index) {
          _mutate(() => _strictness = index + 1);
        },
      ),
    ];
  }

  List<Widget> _contactsSection() {
    return <Widget>[
      const Text(whitelistSummary, style: AppType.bodySecondary),
      const SizedBox(height: AppSpacing.lg),
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          AppTextField(
            controller: _contactOneController,
            label: 'Emergency contact 1 (phone)',
            hint: '+8801712345678',
            keyboardType: TextInputType.phone,
          ),
          AppTextField(
            controller: _contactTwoController,
            label: 'Emergency contact 2 (phone)',
            hint: '+8801812345678',
            keyboardType: TextInputType.phone,
          ),
        ],
      ),
      const SizedBox(height: AppSpacing.sm),
      const Text(
        'Two different people. Their calls always come through, '
        'even in locked time.',
        style: AppType.caption,
      ),
    ];
  }

  /// Notification windows with exact duplicates removed, for the
  /// summary display only (contract data unchanged).
  List<BlockWindow> _dedupedWindows(DisciplineContract contract) {
    final Set<String> seen = <String>{};
    return <BlockWindow>[
      for (final BlockWindow w in contract.notificationBlockWindows)
        if (seen.add('${w.startMinute}-${w.endMinute}-${w.label}')) w,
    ];
  }

  String _windowLabel12(BlockWindow window) {
    final int hours = window.durationMinutes ~/ 60;
    final int minutes = window.durationMinutes % 60;
    final String duration = minutes == 0
        ? '${hours}h'
        : '${hours}h ${minutes}m';
    final String range =
        '${formatMinute12(window.startMinute)} – '
        '${formatMinute12(window.endMinute)}';
    return window.label.isEmpty
        ? '$range ($duration)'
        : '${window.label}: $range ($duration)';
  }

  /// One agreement promise: custom icon in a light tile, bold lead
  /// phrase, one short plain sentence (Nur: no bullet wall).
  Widget _agreementRow(
    CustomIconName icon,
    String title,
    String body, {
    bool last = false,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: BoxDecoration(
        border: last
            ? null
            : const Border(
                bottom: BorderSide(color: AppColors.border, width: 0.7),
              ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: CustomIcon(icon, size: 24),
          ),
          const SizedBox(width: AppSpacing.lg),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  title,
                  style: AppType.body.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 3),
                Text(
                  body,
                  style: AppType.bodySecondary.copyWith(
                    fontSize: 13,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _stepThree() =>
      _agreementPage ? _agreementPageWidgets() : _summaryPageWidgets();

  /// Page 1 of Step 3 (Nur): locked rules as flat text rows, one
  /// below another, hairline between, NO card, nothing at sides.
  List<Widget> _summaryPageWidgets() {
    final List<String> errors = <String>[];
    final DisciplineContract? contract = _buildContract(errors);
    return <Widget>[
      const Text('Your exact locked rules', style: AppType.title),
      const SizedBox(height: AppSpacing.md),
      const Text(
        'Fully offline: no account, no login, nothing leaves this '
        'phone. Your contract is stored encrypted on this device.',
        style: AppType.bodySecondary,
      ),
      const SizedBox(height: AppSpacing.md),
      if (contract == null)
        ErrorBanner(errors.first)
      else ...<Widget>[
        RuleRow(label: 'Goal', value: contract.goal),
        RuleRow(label: 'Faith mode', value: contract.faithMode.label),
        if (contract.faithMode == FaithMode.islam)
          RuleRow(
            label: 'Calculation',
            value:
                '${contract.islamicMethod.label}, '
                'Asr factor ${contract.asrShadowFactor}',
          ),
        RuleRow(
          label: 'Period',
          value:
              '${contract.startDate.year}-'
              '${contract.startDate.month.toString().padLeft(2, '0')}-'
              '${contract.startDate.day.toString().padLeft(2, '0')}'
              ', 90 days',
        ),
        for (final Anchor anchor in scheduleFor(
          contract,
          DateTime.now(),
        ).anchors)
          RuleRow(
            label: anchor.name,
            value: (contract.anchorOffsetsMinutes[anchor.id] ?? 0) == 0
                ? anchor.timeLabel
                : '${anchor.timeLabel} '
                      '(${contract.anchorOffsetsMinutes[anchor.id]! > 0 ? '+' : ''}'
                      '${contract.anchorOffsetsMinutes[anchor.id]}m from '
                      'calculated, moves daily)',
          ),
        RuleRow(label: 'Blocked apps', value: _appNames(contract.blockedApps)),
        RuleRow(
          label: 'Blocked websites',
          value: contract.blockedWebsites.isEmpty
              ? 'None'
              : (contract.blockedWebsites.toList()..sort()).join(', '),
        ),
        RuleRow(label: 'Unlock task', value: contract.unlockTask.label),
        RuleRow(
          label: 'Delay to open',
          value: delayLabel(contract.delaySeconds),
        ),
        RuleRow(
          label: 'Social time a day',
          value: contract.socialDailyLimitMinutes == 0
              ? 'No limit'
              : '${formatDurationMinutes(contract.socialDailyLimitMinutes)} '
                    'across blocked social apps',
        ),
        RuleRow(
          label: 'Daily reels limit',
          value: contract.reelsDailyLimit == 0
              ? 'No limit'
              : '${contract.reelsDailyLimit} scrolls a day',
        ),
        RuleRow(label: 'Gaming apps', value: _appNames(contract.gamingApps)),
        RuleRow(
          label: 'Always-allowed apps',
          value: _appNames(contract.whitelistApps),
        ),
        RuleRow(
          label: 'Gaming caps',
          value:
              '${formatDurationMinutes(contract.gamingLimitMinutes)}/day, '
              '${formatDurationMinutes(contract.gamingWeeklyLimitMinutes)}/week',
        ),
        RuleRow(
          label: 'Short-video block',
          value: contract.blockShortVideo
              ? 'On, ${contract.scrollPlan.label} plan. '
                    '${contract.scrollPlan.description}'
              : 'Off',
        ),
        for (final BlockWindow window in _dedupedWindows(contract))
          RuleRow(
            label: 'Notifications blocked',
            value: _windowLabel12(window),
          ),
        for (final DeepWorkBlock block in contract.deepWorkBlocks)
          RuleRow(
            label: block.label,
            value:
                '${formatMinute12(block.startMinute)} – '
                '${formatMinute12(block.startMinute + block.durationMinutes)}'
                ', ${formatDurationMinutes(block.durationMinutes)}',
          ),
        for (final BlockWindow window in contract.customLockWindows)
          RuleRow(
            label: 'My lock time',
            value: '${_windowLabel12(window)}, every day',
          ),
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
        RuleRow(label: 'Timezone', value: contract.timezoneId),
        for (final String contact in contract.emergencyContacts)
          RuleRow(label: 'Emergency contact', value: contact),
      ],
    ];
  }

  /// Page 2 of Step 3 (Nur): the agreement as its own page —
  /// flat rows, no card, then Terms, MILITARY, accept, Sign.
  List<Widget> _agreementPageWidgets() {
    return <Widget>[
      const Text('The binding agreement', style: AppType.title),
      const SizedBox(height: AppSpacing.lg),
      const Text('For the next 90 days', style: AppType.sectionTitle),
      const SizedBox(height: AppSpacing.xs),
      const Text('Read this once. Then sign.', style: AppType.sectionSubtitle),
      const SizedBox(height: AppSpacing.lg),
      _agreementRow(
        CustomIconName.lock,
        'Locked for 90 days',
        'Faith, goal and times cannot change. Emergency '
            'contacts can be updated any time: safety first.',
      ),
      _agreementRow(
        CustomIconName.tightenUp,
        'Only tighter, never weaker',
        'Add blocked apps, extend windows, lower gaming time. '
            'Nothing can be removed or loosened.',
      ),
      _agreementRow(
        CustomIconName.flame,
        'No pause, no skip',
        'No freeze, repair or streak reset. A missed day '
            'breaks the streak.',
      ),
      _agreementRow(
        CustomIconName.clock,
        'Time cannot be cheated',
        'Changing the phone clock or timezone is caught '
            'and logged on this phone.',
      ),
      _agreementRow(
        CustomIconName.shieldCheck,
        'Offline and private',
        'Everything stays on this phone. Clearing storage or '
            'uninstalling removes it all — there is no copy '
            'anywhere else.',
      ),
      _agreementRow(
        CustomIconName.key,
        '3 emergency keys',
        'One key cancels only the lock you are in, until it '
            'would have ended. Prayer lock cannot be opened '
            'with a key. At most one key per week. Strict '
            'double confirm. No refill.',
      ),
      _agreementRow(
        CustomIconName.phone,
        'Emergency always open',
        'Calls, dialer, alarms, bank codes and your contacts '
            'always work.',
        last: true,
      ),
      const SizedBox(height: AppSpacing.lg),
      const Text('Terms & Conditions', style: AppType.sectionTitle),
      const SizedBox(height: AppSpacing.sm),
      const Text(
        'By signing, you agree: rules can only be tightened, '
        'never weakened or time-shifted for 90 days. There is no '
        'pause, skip, freeze or streak reset. Blocked apps, '
        'windows and limits can only become stricter. You have '
        '3 emergency keys for the 90 days; one key cancels '
        'only the current lock session, until it would have '
        'ended, with a strict double confirm. Prayer lock '
        'cannot be opened with a key, and at most one key '
        'can be used per week. Emergency '
        'calls, alarms, bank codes and your contacts always work. '
        'Everything stays offline on this phone; clearing storage '
        'or uninstalling removes the contract.',
        style: AppType.bodySecondary,
      ),
      const SizedBox(height: AppSpacing.lg),
      // Ghost-letter signing (Nur): light grey MILITARY sits in the
      // box; each correct letter typed turns dark exactly on its
      // ghost. Wrong letters never fill. Uppercase enforced.
      Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.lg,
        ),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(AppRadii.lg),
          border: Border.all(
            color: _signPhraseOk ? AppColors.success : AppColors.border,
            width: _signPhraseOk ? 1.6 : 1,
          ),
        ),
        child: Column(
          children: <Widget>[
            const Text('Type MILITARY to sign', style: AppType.caption),
            const SizedBox(height: AppSpacing.md),
            Stack(
              children: <Widget>[
                LayoutBuilder(
                  builder: (BuildContext context, BoxConstraints constraints) {
                    // 8 fixed 34px cells overflow narrow phones; shrink
                    // the cells to fit, never the tap area.
                    final double cell =
                        ((constraints.maxWidth - 7 * 6) / signingPhrase.length)
                            .clamp(0, 34)
                            .toDouble();
                    return Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: <Widget>[
                        for (int i = 0; i < signingPhrase.length; i++)
                          _ghostLetter(i, cell),
                      ],
                    );
                  },
                ),
                Positioned.fill(
                  child: Opacity(
                    opacity: 0,
                    child: TextField(
                      controller: _signingController,
                      textCapitalization: TextCapitalization.characters,
                      autocorrect: false,
                      enableSuggestions: false,
                      showCursor: false,
                      enableInteractiveSelection: false,
                      inputFormatters: <TextInputFormatter>[
                        _SigningPhraseFormatter(),
                      ],
                      decoration: const InputDecoration(
                        border: InputBorder.none,
                        filled: false,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      const SizedBox(height: AppSpacing.lg),
      // Accept row at the very bottom, above Sign (Nur).
      InkWell(
        borderRadius: BorderRadius.circular(AppRadii.md),
        onTap: () => setState(() => _agreementAccepted = !_agreementAccepted),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
          child: Row(
            children: <Widget>[
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: _agreementAccepted
                      ? AppColors.accent
                      : AppColors.surface,
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                  border: Border.all(
                    color: _agreementAccepted
                        ? AppColors.accent
                        : AppColors.textMuted,
                    width: 1.6,
                  ),
                ),
                child: _agreementAccepted
                    ? const Icon(
                        Icons.check,
                        size: 18,
                        color: AppColors.onAccent,
                      )
                    : null,
              ),
              const SizedBox(width: AppSpacing.md),
              const Expanded(
                child: Text(
                  'I accept this agreement',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: AppSpacing.lg),
      SizedBox(
        width: double.infinity,
        child: FilledButton(
          onPressed: _signReady ? _sign : null,
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.accent,
            foregroundColor: AppColors.onAccent,
            disabledBackgroundColor: AppColors.surfaceRaised,
            disabledForegroundColor: AppColors.textMuted,
            minimumSize: const Size.fromHeight(56),
            padding: const EdgeInsets.symmetric(vertical: 14),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadii.md),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              CustomIcon(
                CustomIconName.lock,
                size: 20,
                color: _signReady ? AppColors.onAccent : AppColors.textMuted,
              ),
              const SizedBox(width: AppSpacing.sm),
              const Flexible(
                child: Text(
                  'Sign the 90-day contract',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.button,
                ),
              ),
            ],
          ),
        ),
      ),
    ];
  }

  /// One ghost letter cell: light grey until typed, then dark and
  /// bold exactly on its ghost; green when the word is complete.
  Widget _ghostLetter(int index, double cellWidth) {
    final String typed = _signingController.text.toUpperCase();
    final bool filled = index < typed.length;
    final bool isNext = index == typed.length;
    return Container(
      width: cellWidth,
      height: 48,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: filled ? AppColors.surfaceRaised : Colors.transparent,
        borderRadius: BorderRadius.circular(AppRadii.sm),
        border: Border.all(
          color: _signPhraseOk
              ? AppColors.success
              : isNext
              ? AppColors.accent
              : AppColors.border,
          width: isNext || _signPhraseOk ? 1.6 : 1,
        ),
      ),
      child: Text(
        signingPhrase[index],
        style: TextStyle(
          fontSize: cellWidth < 30 ? 20 : 24,
          fontWeight: filled ? FontWeight.w800 : FontWeight.w600,
          color: _signPhraseOk
              ? AppColors.success
              : filled
              ? AppColors.textPrimary
              : AppColors.textMuted.withValues(alpha: 0.45),
        ),
      ),
    );
  }

  List<Widget> _stepFour() {
    return <Widget>[
      const Text('Permission setup', style: AppType.title),
      const SizedBox(height: AppSpacing.sm),
      const Text(
        'Contract signed. Now give these permissions so the lock can work.',
        style: AppType.bodySecondary,
      ),
      const SizedBox(height: AppSpacing.lg),
      PermissionSetup(platform: widget.platform, onFinish: widget.onFinished),
    ];
  }
}

/// Premium locking moment (Nur): white overlay, black lock circle
/// with a rotating ring, step lines appearing one by one with green
/// checks. Presentation of the real local signing: [signFuture] runs
/// concurrently; failure pops immediately with the error, success
/// waits until the steps finish (or keeps the last step spinning
/// until the future returns).
class _LockingOverlay extends StatefulWidget {
  const _LockingOverlay({required this.signFuture});

  final Future<String?> signFuture;

  @override
  State<_LockingOverlay> createState() => _LockingOverlayState();
}

class _LockingOverlayState extends State<_LockingOverlay>
    with SingleTickerProviderStateMixin {
  static const List<String> _steps = <String>[
    'Saving contract',
    'Locking apps',
    'Notification windows',
    'Day 1 of 90',
  ];

  late final AnimationController _ring;
  Timer? _stepTimer;
  int _step = 0;
  bool _futureDone = false;
  String? _failure;
  bool _popped = false;

  @override
  void initState() {
    super.initState();
    _ring = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat();
    widget.signFuture.then((String? failure) {
      _futureDone = true;
      _failure = failure;
      if (failure != null) {
        _pop(failure);
      } else {
        _maybeFinish();
      }
    });
    _stepTimer = Timer.periodic(const Duration(milliseconds: 700), (_) {
      if (!mounted) {
        return;
      }
      if (_step < _steps.length - 1) {
        setState(() => _step++);
      }
      _maybeFinish();
    });
  }

  void _maybeFinish() {
    if (_futureDone && _failure == null && _step >= _steps.length - 1) {
      // Brief beat on the final check, then Step 4.
      Timer(const Duration(milliseconds: 450), () => _pop(null));
    }
  }

  void _pop(String? result) {
    if (_popped || !mounted) {
      return;
    }
    _popped = true;
    Navigator.of(context).pop(result);
  }

  @override
  void dispose() {
    _stepTimer?.cancel();
    _ring.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool allDone = _futureDone && _failure == null;
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: AppColors.background,
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.xl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                SizedBox(
                  width: 132,
                  height: 132,
                  child: Stack(
                    alignment: Alignment.center,
                    children: <Widget>[
                      AnimatedBuilder(
                        animation: _ring,
                        builder: (BuildContext context, Widget? child) {
                          return Transform.rotate(
                            angle: _ring.value * 2 * math.pi,
                            child: CustomPaint(
                              size: const Size(132, 132),
                              painter: _RingPainter(
                                color: allDone
                                    ? AppColors.success
                                    : AppColors.accent,
                              ),
                            ),
                          );
                        },
                      ),
                      Container(
                        width: 92,
                        height: 92,
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          color: AppColors.accent,
                        ),
                        child: const Center(
                          child: CustomIcon(
                            CustomIconName.lock,
                            size: 44,
                            color: AppColors.onAccent,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.xl),
                const Text('Locking your contract', style: AppType.title),
                const SizedBox(height: AppSpacing.lg),
                SizedBox(
                  width: 240,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      for (int i = 0; i < _steps.length; i++)
                        AnimatedOpacity(
                          duration: const Duration(milliseconds: 300),
                          opacity: i <= _step ? 1 : 0.25,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 5),
                            child: Row(
                              children: <Widget>[
                                SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: i < _step || allDone
                                      ? const Icon(
                                          Icons.check_circle,
                                          size: 20,
                                          color: AppColors.success,
                                        )
                                      : i == _step
                                      ? const CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: AppColors.accent,
                                        )
                                      : const Icon(
                                          Icons.circle_outlined,
                                          size: 18,
                                          color: AppColors.textMuted,
                                        ),
                                ),
                                const SizedBox(width: AppSpacing.sm),
                                Text(
                                  _steps[i],
                                  style: AppType.body.copyWith(
                                    color: i <= _step
                                        ? AppColors.textPrimary
                                        : AppColors.textMuted,
                                    fontWeight: i == _step
                                        ? FontWeight.w600
                                        : FontWeight.w400,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Rotating arc ring around the lock.
class _RingPainter extends CustomPainter {
  const _RingPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final Paint paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    final Rect rect = Offset.zero & size;
    canvas.drawArc(rect.deflate(4), 0, math.pi * 1.25, false, paint);
    canvas.drawArc(
      rect.deflate(4),
      math.pi * 1.45,
      math.pi * 0.35,
      false,
      paint..color = color.withValues(alpha: 0.35),
    );
  }

  @override
  bool shouldRepaint(_RingPainter oldDelegate) => oldDelegate.color != color;
}

/// Signing input guard: uppercase only, and only the correct next
/// letters of MILITARY ever fill (wrong letter = nothing happens).
/// Backspace removes the last letter as usual.
class _SigningPhraseFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final String upper = newValue.text.toUpperCase();
    if (upper.length > signingPhrase.length ||
        !signingPhrase.startsWith(upper)) {
      return oldValue;
    }
    return TextEditingValue(
      text: upper,
      selection: TextSelection.collapsed(offset: upper.length),
    );
  }
}
