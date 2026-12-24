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

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;

import '../data/contract_store.dart';
import '../domain/anchors.dart';
import '../domain/contract.dart';
import '../foundation/constants.dart';
import '../foundation/custom_icons.dart';
import '../foundation/tokens.dart';
import '../foundation/widgets.dart';
import 'login_screen.dart';
import 'permission_setup.dart';

/// Callback invoked with the built contract when the user signs.
/// Returns an error message to display, or null on success.
typedef SignCallback = Future<String?> Function(DisciplineContract contract);

/// Social / short-form preset packages offered in Step 2. Defined once.
const Map<String, String> socialPresetApps = <String, String>{
  'Facebook': 'com.facebook.katana',
  'Instagram': 'com.instagram.android',
  'TikTok': 'com.zhiliaoapp.musically',
  'YouTube': 'com.google.android.youtube',
  'X (Twitter)': 'com.twitter.android',
  'Snapchat': 'com.snapchat.android',
  'Reddit': 'com.reddit.frontpage',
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

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  @override
  void initState() {
    super.initState();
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
      setState(() {
        _faithMode = draft.faithMode;
        _strictness = draft.strictness;
        _seasonalObservance = draft.seasonalObservance;
        _islamicMethod = draft.islamicMethod;
        _hanafiAsr = draft.asrShadowFactor == 2;
        _gamingLimitMinutes = draft.gamingLimitMinutes;
        _gamingWeeklyLimitMinutes = draft.gamingWeeklyLimitMinutes;
        _blockShortVideo = draft.blockShortVideo;
        _presetApps
          ..clear()
          ..addAll(draft.blockedApps.where(socialPresetApps.values.contains));
        _blockedAppsController.text = draft.blockedApps
            .where((String app) => !socialPresetApps.values.contains(app))
            .join(', ');
        _gamingAppsController.text = draft.gamingApps.join(', ');
        _whitelistAppsController.text = draft.whitelistApps.join(', ');
        _notificationWindows
          ..clear()
          ..addAll(draft.notificationBlockWindows);
        _deepWorkBlocks
          ..clear()
          ..addAll(draft.deepWorkBlocks);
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
  FaithMode _faithMode = FaithMode.islam;
  int _strictness = 3;
  bool _seasonalObservance = false;
  IslamicCalculationMethod _islamicMethod = IslamicCalculationMethod.mwl;
  bool _hanafiAsr = false;
  int _gamingLimitMinutes = 30;
  int _gamingWeeklyLimitMinutes = 120;
  bool _blockShortVideo = true;
  final Set<String> _presetApps = <String>{};

  /// Apps picked from the phone list (blocked / gaming), merged into
  /// [_blockedApps] / [_gamingApps] beside presets + manual text.
  final Set<String> _customBlockedApps = <String>{};
  final Set<String> _customGamingApps = <String>{};
  final Set<String> _customWhitelistApps = <String>{};

  /// Launchable installed apps for the picker + preset filtering.
  /// Null until loaded; empty means unavailable (iOS / failure), in
  /// which case preset chips stay visible as the honest fallback.
  List<({String label, String packageName})>? _installedApps;
  bool _installedAppsLoading = false;
  final List<BlockWindow> _notificationWindows = <BlockWindow>[
    BlockWindow(startMinute: 22 * 60, endMinute: 6 * 60, label: 'Night'),
  ];
  int _deepWorkStartMinute = 9 * 60;
  int _deepWorkDurationMinutes = 90;
  final List<DeepWorkBlock> _deepWorkBlocks = <DeepWorkBlock>[];
  bool _agreementAccepted = false;
  bool _timezoneConfirmed = false;
  bool _locationDetected = false;
  bool _signing = false;
  bool _locating = false;
  String? _error;
  Timer? _errorTimer;
  final List<String> _errorQueue = <String>[];

  // Section keys so a validation error can scroll the user straight
  // to the part that is not filled yet (Nur).
  final GlobalKey _locationKey = GlobalKey();
  final GlobalKey _goalKey = GlobalKey();
  final GlobalKey _deepWorkKey = GlobalKey();
  final GlobalKey _contactsKey = GlobalKey();

  void _scrollToSection(GlobalKey key) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final BuildContext? target = key.currentContext;
      if (target != null) {
        Scrollable.ensureVisible(
          target,
          duration: const Duration(milliseconds: 450),
          curve: Curves.easeInOut,
          alignment: 0.05,
        );
      }
    });
  }

  /// Shows [message] as a floating banner at the TOP of the page,
  /// animated in, auto-dismissing after a few seconds (Nur: errors
  /// buried at the bottom are never seen).
  /// One error at a time: first message shows, then the next
  /// (Nur: never a bag of errors together).
  void _showError(String message) => _showErrors(<String>[message]);

  void _showErrors(List<String> messages) {
    _errorQueue
      ..clear()
      ..addAll(messages);
    _showNextError();
  }

  void _showNextError() {
    _errorTimer?.cancel();
    if (_errorQueue.isEmpty) {
      if (mounted) {
        setState(() => _error = null);
      }
      return;
    }
    setState(() => _error = _errorQueue.removeAt(0));
    _errorTimer = Timer(const Duration(milliseconds: 3000), () {
      if (!mounted) {
        return;
      }
      if (_errorQueue.isEmpty) {
        setState(() => _error = null);
      } else {
        // Brief gap so the change is visible, then the next one.
        setState(() => _error = null);
        _errorTimer = Timer(const Duration(milliseconds: 350), _showNextError);
      }
    });
  }

  void _clearError() {
    _errorTimer?.cancel();
    _errorQueue.clear();
    _error = null;
  }

  String? _locationNote;

  final TextEditingController _goalController = TextEditingController();
  final TextEditingController _blockedAppsController = TextEditingController();
  final TextEditingController _gamingAppsController = TextEditingController();
  final TextEditingController _contactOneController = TextEditingController();
  final TextEditingController _contactTwoController = TextEditingController();
  // FA-11: no hardcoded city defaults. Location must be detected or
  // entered manually and confirmed; (0, 0) is rejected.
  final TextEditingController _cityController = TextEditingController();
  final TextEditingController _timezoneController = TextEditingController();
  final TextEditingController _latitudeController = TextEditingController();
  final TextEditingController _longitudeController = TextEditingController();
  final TextEditingController _offsetController = TextEditingController();
  final TextEditingController _whitelistAppsController =
      TextEditingController();
  final TextEditingController _signingController = TextEditingController();

  @override
  void dispose() {
    _errorTimer?.cancel();
    _goalController.dispose();
    _blockedAppsController.dispose();
    _gamingAppsController.dispose();
    _contactOneController.dispose();
    _contactTwoController.dispose();
    _cityController.dispose();
    _whitelistAppsController.dispose();
    _timezoneController.dispose();
    _latitudeController.dispose();
    _longitudeController.dispose();
    _offsetController.dispose();
    _signingController.removeListener(_onSigningTextChanged);
    _signingController.dispose();
    super.dispose();
  }

  Set<String> _parseApps(String text) {
    return text
        .split(RegExp(r'[\n,]'))
        .map((String app) => app.trim().toLowerCase())
        .where((String app) => app.isNotEmpty)
        .toSet();
  }

  Set<String> get _blockedApps {
    return <String>{
      ..._presetApps,
      ..._customBlockedApps,
      ..._parseApps(_blockedAppsController.text),
    };
  }

  Set<String> get _gamingApps {
    return <String>{
      ..._customGamingApps,
      ..._parseApps(_gamingAppsController.text),
    };
  }

  bool get _installedAppsReady =>
      _installedApps != null && _installedApps!.isNotEmpty;

  Set<String> get _installedPackages => <String>{
    for (final ({String label, String packageName}) app
        in _installedApps ?? const <({String label, String packageName})>[])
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
    for (final ({String label, String packageName}) app
        in _installedApps ?? const <({String label, String packageName})>[]) {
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
    final List<({String label, String packageName})> apps = await widget
        .platform
        .getInstalledApps();
    if (!mounted) {
      return;
    }
    setState(() {
      _installedApps = apps;
      _installedAppsLoading = false;
    });
  }

  /// One app picker for both blocked and gaming selection: search,
  /// checkbox list of installed apps, Done applies. Returns the new
  /// selection, or null when dismissed without Done.
  Future<Set<String>?> _pickApps({
    required String title,
    required Set<String> initial,
  }) async {
    final List<({String label, String packageName})> apps =
        _installedApps ?? const <({String label, String packageName})>[];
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
            final List<({String label, String packageName})> visible = apps
                .where(
                  (({String label, String packageName}) app) =>
                      q.isEmpty ||
                      app.label.toLowerCase().contains(q) ||
                      app.packageName.toLowerCase().contains(q),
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
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(title, style: AppType.title),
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
                        prefixIcon: Icon(Icons.search),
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
                                final ({String label, String packageName}) app =
                                    visible[index];
                                final bool checked = selected.contains(
                                  app.packageName,
                                );
                                return Material(
                                  color: Colors.transparent,
                                  child: CheckboxListTile(
                                    contentPadding: EdgeInsets.zero,
                                    controlAffinity:
                                        ListTileControlAffinity.leading,
                                    title: Text(app.label, style: AppType.body),
                                    subtitle: Text(
                                      app.packageName,
                                      style: AppType.caption,
                                    ),
                                    value: checked,
                                    onChanged: (bool? value) {
                                      setSheetState(() {
                                        if (value ?? false) {
                                          selected.add(app.packageName);
                                        } else {
                                          selected.remove(app.packageName);
                                        }
                                      });
                                    },
                                  ),
                                );
                              },
                            ),
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    PrimaryButton(
                      label: 'Done',
                      onPressed: () => Navigator.of(sheetContext).pop(selected),
                    ),
                  ],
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
    setState(() {
      _presetApps
        ..clear()
        ..addAll(picked.where(socialPresetApps.values.contains));
      final Set<String> manual = _parseApps(_blockedAppsController.text)
          .where(picked.contains)
          .toSet();
      _blockedAppsController.text = manual.join(', ');
      _customBlockedApps
        ..clear()
        ..addAll(
          picked.where(
            (String pkg) =>
                !socialPresetApps.values.contains(pkg) && !manual.contains(pkg),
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
    setState(() {
      final Set<String> manual = _parseApps(_gamingAppsController.text)
          .where(picked.contains)
          .toSet();
      _gamingAppsController.text = manual.join(', ');
      _customGamingApps
        ..clear()
        ..addAll(picked.where((String pkg) => !manual.contains(pkg)));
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
    setState(() {
      final Set<String> manual = _parseApps(_whitelistAppsController.text)
          .where(picked.contains)
          .toSet();
      _whitelistAppsController.text = manual.join(', ');
      _customWhitelistApps
        ..clear()
        ..addAll(picked.where((String pkg) => !manual.contains(pkg)));
    });
  }

  /// Advanced manual package entry, collapsed by default: ordinary
  /// users pick apps by name and never need package names.
  Widget _advancedPackageField({
    required TextEditingController controller,
    required String hint,
    required String helperText,
  }) {
    return Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        childrenPadding: EdgeInsets.zero,
        title: const Text(
          'Advanced: type package name',
          style: AppType.caption,
        ),
        children: <Widget>[
          AppTextField(
            controller: controller,
            label: 'Package names, one per line',
            hint: hint,
            helperText: helperText,
            maxLines: 3,
          ),
        ],
      ),
    );
  }

  /// Removable chips for picker-chosen apps (removal is allowed
  /// before signing; after signing the ratchet forbids it).
  Widget _selectedAppChips(
    Set<String> packages,
    void Function(String packageName) onRemove,
  ) {
    if (packages.isEmpty) {
      return const SizedBox.shrink();
    }
    final List<String> sorted = packages.toList()..sort();
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Wrap(
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.sm,
        children: <Widget>[
          for (final String pkg in sorted)
            InputChip(
              label: Text(_labelForPackage(pkg)),
              selected: true,
              onDeleted: () => setState(() => onRemove(pkg)),
            ),
        ],
      ),
    );
  }

  Set<String> get _whitelistApps => <String>{
    ..._customWhitelistApps,
    ..._parseApps(_whitelistAppsController.text),
  };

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
      errors.add('Set your 90-day goal.');
    } else if (_goalController.text.trim().length > 120) {
      errors.add('Goal is too long. Write it in one short line.');
    }
    if (latitude == null || latitude < -90 || latitude > 90) {
      errors.add('Latitude must be a number in -90..90.');
    }
    if (longitude == null || longitude < -180 || longitude > 180) {
      errors.add('Longitude must be a number in -180..180.');
    }
    if (offset == null || offset < -720 || offset > 840) {
      errors.add('Timezone offset must be minutes in -720..840.');
    }
    if (_timezoneController.text.trim().isEmpty) {
      errors.add('Enter your timezone. Write Asia/Dhaka for Bangladesh.');
    } else if (!_timezoneController.text.trim().contains('/')) {
      errors.add('Timezone is not complete. Write it like Asia/Dhaka.');
    }
    if (!_timezoneConfirmed) {
      errors.add('Confirm the timezone is yours — it locks at signing.');
    }
    if (!_locationDetected && _cityController.text.trim().isEmpty) {
      errors.add('Detect your location or enter your city with coordinates.');
    }
    if (latitude == 0 && longitude == 0) {
      errors.add('Coordinates (0, 0) are not a real location.');
    }
    if (_deepWorkBlocks.isEmpty) {
      errors.add('Add at least one deep-work block.');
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
      errors.add(
        'Emergency contact 1 and 2 cannot be the same number. '
        'Give two different people.',
      );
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
        notificationBlockWindows: _notificationWindows,
        deepWorkBlocks: _deepWorkBlocks,
        strictness: _strictness,
        emergencyContacts: _emergencyContacts,
        timezoneId: _timezoneController.text.trim(),
        timezoneOffsetMinutes: offset!,
        latitude: latitude!,
        longitude: longitude!,
        seasonalObservance: _seasonalObservance,
        islamicMethod: _islamicMethod,
        asrShadowFactor: _hanafiAsr ? 2 : 1,
      );
    } on ArgumentError catch (error) {
      errors.add('${error.message}');
      return null;
    }
  }

  Future<void> _detectLocation() async {
    setState(() {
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
        setState(() => _locating = false);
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
    setState(() {
      _locating = false;
      if (detectError != null) {
        _locationNote = detectError;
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
            : 'Location detected: ${parts.join(' · ')}. Check the '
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
      setState(() {});
    }
  }

  Future<void> _sign() async {
    final List<String> errors = <String>[];
    if (!_agreementAccepted) {
      errors.add('Accept the agreement to continue.');
    }
    if (_signingController.text.trim().toUpperCase() != signingPhrase) {
      errors.add('Type $signingPhrase to sign the contract.');
    }
    final DisciplineContract? contract = _buildContract(errors);
    if (contract == null || errors.isNotEmpty) {
      _showErrors(errors);
      return;
    }
    setState(() {
      _signing = true;
      _clearError();
    });
    // Premium locking moment (Nur): the overlay presents the real
    // local signing steps while onSign runs concurrently. Failure
    // stops it immediately; success waits for the steps to finish.
    final String? failure = await showDialog<String?>(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext context) =>
          _LockingOverlay(signFuture: widget.onSign(contract)),
    );
    if (!mounted) {
      return;
    }
    setState(() {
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
      setState(() {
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
        errors.add(
          'Detect your location or enter real city coordinates first.',
        );
      } else if (lat < -90 || lat > 90) {
        errors.add(
          'Latitude is wrong. It must be between -90 and 90. '
          'Tap Detect my location to fill the real number.',
        );
      } else if (lng < -180 || lng > 180) {
        errors.add(
          'Longitude is wrong. It must be between -180 and 180. '
          'Tap Detect my location to fill the real number.',
        );
      }
      if (_timezoneController.text.trim().isEmpty || !_timezoneConfirmed) {
        errors.add('Enter and confirm your IANA timezone.');
      } else if (!_timezoneController.text.trim().contains('/')) {
        errors.add('Timezone is not complete. Write it like Asia/Dhaka.');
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
      // Take the user to the first part that is not filled yet.
      if (_step == 1) {
        _scrollToSection(_locationKey);
      } else if (_goalController.text.trim().isEmpty) {
        _scrollToSection(_goalKey);
      } else if (_deepWorkBlocks.isEmpty) {
        _scrollToSection(_deepWorkKey);
      } else if (errors.any((String e) => e.contains('same number'))) {
        _scrollToSection(_contactsKey);
      }
      return;
    }
    setState(() {
      _clearError();
      _step = _step < 3 ? _step + 1 : _step;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Stack(
          children: <Widget>[
            ListView(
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
                Text('Step $_step of 4', style: AppType.sectionHeader),
                const SizedBox(height: AppSpacing.sm),
                LinearProgressIndicator(
                  value: _step / 4,
                  minHeight: 6,
                  borderRadius: BorderRadius.circular(AppRadii.pill),
                  backgroundColor: AppColors.surfaceRaised,
                  color: AppColors.accent,
                ),
                const SizedBox(height: AppSpacing.lg),
                if (_step == 1) ..._stepOne(),
                if (_step == 2) ..._stepTwo(),
                if (_step == 3) ..._stepThree(),
                if (_step == 4) ..._stepFour(),
                const SizedBox(height: AppSpacing.lg),
                if (_step < 3) ...<Widget>[
                  PrimaryButton(label: 'Continue', onPressed: _next),
                ],
                if (_step == 2 || _step == 3) ...<Widget>[
                  const SizedBox(height: AppSpacing.md),
                  SecondaryButton(
                    label: 'Back',
                    onPressed: () => setState(() => _step = _step - 1),
                  ),
                ],
                const SizedBox(height: AppSpacing.huge),
              ],
            ),
            Positioned(
              top: AppSpacing.md,
              left: AppSpacing.lg,
              right: AppSpacing.lg,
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
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _stepOne() {
    final List<String> previewErrors = <String>[];
    final DisciplineContract? preview = _buildContract(previewErrors);
    final AnchorSchedule? previewSchedule = preview == null
        ? null
        : scheduleFor(preview, DateTime.now());
    return <Widget>[
      const Text('90 days. One direction.', style: AppType.title),
      const SizedBox(height: AppSpacing.sm),
      const Text(
        'Choose your anchors now. Once you sign, rules can only become '
        'stricter — never weaker — until the 90 days end.',
        style: AppType.bodySecondary,
      ),
      const SectionHeader(
        'Faith / spiritual mode',
        number: 1,
        icon: CustomIconName.spark,
        subtitle: 'Your prayer times follow this.',
      ),
      AppCard(
        child: FixedSelectGrid(
          labels: <String>[
            for (final FaithMode mode in FaithMode.values) mode.label,
          ],
          selected: <bool>[
            for (final FaithMode mode in FaithMode.values) _faithMode == mode,
          ],
          onTap: (int index) {
            setState(() => _faithMode = FaithMode.values[index]);
          },
        ),
      ),
      if (_faithMode == FaithMode.islam) ...<Widget>[
        const SectionHeader(
          'Calculation method',
          locked: true,
          icon: CustomIconName.calculator,
          subtitle: 'How prayer times are calculated.',
        ),
        AppCard(
          child: Column(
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
                  setState(
                    () =>
                        _islamicMethod = IslamicCalculationMethod.values[index],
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
                onChanged: (bool value) => setState(() => _hanafiAsr = value),
              ),
            ],
          ),
        ),
      ],
      const SectionHeader(
        'Seasonal observance',
        icon: CustomIconName.calendar,
        subtitle: 'Ramadan, Lent, Ekadashi and special days — one switch.',
      ),
      AppCard(
        child: ToggleRow(
          label: 'Seasonal fasting & special days',
          subtitle: 'You can turn this on later. Once on, it never turns off.',
          value: _seasonalObservance,
          onChanged: (bool value) {
            setState(() => _seasonalObservance = value);
          },
        ),
      ),
      SectionHeader(
        'Location & timezone',
        locked: true,
        key: _locationKey,
        number: 2,
        icon: CustomIconName.locationPin,
        subtitle: 'Detect fills this for you. It locks at signing.',
      ),
      AppCard(
        child: Column(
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
      ),
      const SizedBox(height: AppSpacing.xl),
      AppCard(
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadii.lg),
          onTap: () => setState(() => _timezoneConfirmed = !_timezoneConfirmed),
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
                      'Confirm this is really yours',
                      style: TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    SizedBox(height: 3),
                    Text(
                      'Your prayer and lock times come from this place. '
                      'After signing, it cannot be changed for 90 days.',
                      style: AppType.bodySecondary,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      if (previewSchedule != null) ...<Widget>[
        const SectionHeader(
          "Today's anchors (preview)",
          icon: CustomIconName.clock,
          subtitle: 'Your fixed times for today.',
        ),
        AppCard(
          child: Column(
            children: <Widget>[
              for (final Anchor anchor in previewSchedule.anchors)
                RuleRow(label: anchor.name, value: anchor.timeLabel),
            ],
          ),
        ),
      ],
    ];
  }

  List<Widget> _stepTwo() {
    // Presets that are not installed stay hidden once the phone's
    // app list is known; until then (or if listing fails) every
    // preset shows, so selection is never blocked.
    final List<MapEntry<String, String>> visiblePresets = socialPresetApps
        .entries
        .where(
          (MapEntry<String, String> preset) =>
              !_installedAppsReady ||
              _installedPackages.contains(preset.value) ||
              _presetApps.contains(preset.value),
        )
        .toList();
    return <Widget>[
      const Text('Goal & non-negotiables', style: AppType.title),
      const SizedBox(height: AppSpacing.sm),
      const Text(
        'Choose carefully. After signing, these rules can only become '
        'stricter for 90 days.',
        style: AppType.bodySecondary,
      ),
      SectionHeader(
        'Your 90-day goal',
        key: _goalKey,
        number: 1,
        icon: CustomIconName.flag,
        subtitle: 'What you will achieve in 90 days.',
      ),
      AppCard(
        child: AppTextField(
          controller: _goalController,
          label: 'Goal',
          hint: 'Pray on time, study 4 hours daily, no games',
          maxLines: 2,
          maxLength: 120,
        ),
      ),
      const SectionHeader(
        'Block social / short-form apps',
        number: 2,
        icon: CustomIconName.lock,
        subtitle: 'These apps stay blocked in locked time.',
      ),
      AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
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
                    Text(
                      'Finding apps on your phone…',
                      style: AppType.bodySecondary,
                    ),
                  ],
                ),
              ),
            if (visiblePresets.isEmpty)
              const Text(
                'None of the suggested apps are on this phone. '
                'Choose your apps below.',
                style: AppType.bodySecondary,
              )
            else
              FixedSelectGrid(
                labels: <String>[
                  for (final MapEntry<String, String> preset in visiblePresets)
                    preset.key,
                ],
                selected: <bool>[
                  for (final MapEntry<String, String> preset in visiblePresets)
                    _presetApps.contains(preset.value),
                ],
                onTap: (int index) {
                  final String pkg = visiblePresets[index].value;
                  setState(() {
                    if (_presetApps.contains(pkg)) {
                      _presetApps.remove(pkg);
                    } else {
                      _presetApps.add(pkg);
                    }
                  });
                },
              ),
            const SizedBox(height: AppSpacing.lg),
            _selectedAppChips(_customBlockedApps, _customBlockedApps.remove),
            BigAddButton(
              label: 'Add custom app',
              onPressed: _installedAppsReady ? _chooseBlockedApps : null,
            ),
            if (!_installedAppsLoading && !_installedAppsReady)
              const Padding(
                padding: EdgeInsets.only(top: AppSpacing.sm),
                child: Text(
                  'App list is not available here. Use the suggestions '
                  'above, or open Advanced below.',
                  style: AppType.caption,
                ),
              ),
            _advancedPackageField(
              controller: _blockedAppsController,
              hint: 'com.facebook.katana',
              helperText:
                  'After signing you can add more. You cannot remove any.',
            ),
            ToggleRow(
              label: 'Block short video (Reels / Shorts)',
              icon: CustomIconName.lock,
              offIcon: CustomIconName.lockOpen,
              subtitle:
                  'Stops Reels and Shorts inside apps. '
                  'You can turn this on later. Once on, it never turns off.',
              value: _blockShortVideo,
              onChanged: (bool value) {
                setState(() => _blockShortVideo = value);
              },
            ),
          ],
        ),
      ),
      const SectionHeader(
        'Gaming caps',
        number: 3,
        icon: CustomIconName.gamepad,
        subtitle: 'How much gaming is allowed.',
      ),
      AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _selectedAppChips(_customGamingApps, _customGamingApps.remove),
            BigAddButton(
              label: 'Add gaming app',
              onPressed: _installedAppsReady ? _chooseGamingApps : null,
            ),
            _advancedPackageField(
              controller: _gamingAppsController,
              hint: 'com.dts.freefireth',
              helperText: 'All games together share this time limit.',
            ),
            const SizedBox(height: AppSpacing.sm),
            ValueSliderRow(
              label: 'Maximum gaming per day',
              subtitle: 'All gaming apps together, every day.',
              valueText: '$_gamingLimitMinutes min',
              value: _gamingLimitMinutes.toDouble(),
              min: 0,
              max: 240,
              divisions: 48,
              step: 5,
              onChanged: (double value) {
                setState(() => _gamingLimitMinutes = value.round());
              },
            ),
            const SizedBox(height: AppSpacing.lg),
            ValueSliderRow(
              label: 'Maximum gaming per week',
              subtitle: 'All gaming apps together, every week.',
              valueText: '$_gamingWeeklyLimitMinutes min',
              value: _gamingWeeklyLimitMinutes.toDouble(),
              min: 0,
              max: 1680,
              divisions: 56,
              step: 30,
              onChanged: (double value) {
                setState(() => _gamingWeeklyLimitMinutes = value.round());
              },
            ),
          ],
        ),
      ),
      const SectionHeader(
        'Always-allowed apps',
        locked: true,
        number: 4,
        icon: CustomIconName.shieldCheck,
        subtitle: 'These always stay open. Locked at signing.',
      ),
      AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Text(
              'Apps that always stay open, even in locked windows. '
              'Chosen only now and locked at signing — this list can '
              'never be widened later.',
              style: AppType.bodySecondary,
            ),
            const SizedBox(height: AppSpacing.lg),
            _selectedAppChips(
              _customWhitelistApps,
              _customWhitelistApps.remove,
            ),
            BigAddButton(
              label: 'Add always-allowed app',
              onPressed: _installedAppsReady ? _chooseWhitelistApps : null,
            ),
            _advancedPackageField(
              controller: _whitelistAppsController,
              hint: 'com.bKash.customerapp',
              helperText:
                  'Choose now. This locks at signing and cannot change.',
            ),
          ],
        ),
      ),
      const SectionHeader(
        'Notification block windows',
        number: 5,
        icon: CustomIconName.bellOff,
        subtitle: 'Notifications stay silent in this time.',
      ),
      AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            for (int i = 0; i < _notificationWindows.length; i++) ...<Widget>[
              if (i > 0) const Divider(),
              WindowPickerRow(
                window: _notificationWindows[i],
                onChanged: (BlockWindow window) {
                  setState(() => _notificationWindows[i] = window);
                },
              ),
              Align(
                alignment: Alignment.centerRight,
                child: InkWell(
                  onTap: () {
                    setState(() => _notificationWindows.removeAt(i));
                  },
                  customBorder: const CircleBorder(),
                  child: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: AppColors.dangerSurface,
                      border: Border.all(color: AppColors.danger),
                    ),
                    child: const Icon(
                      Icons.close,
                      size: 18,
                      color: AppColors.danger,
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.md),
            SecondaryButton(
              label: 'Add notification window',
              onPressed: () {
                final bool duplicate = _notificationWindows.any(
                  (BlockWindow w) =>
                      w.startMinute == 13 * 60 && w.endMinute == 15 * 60,
                );
                if (duplicate) {
                  _showError(
                    'This window is already added. Change its time '
                    'first, then add another.',
                  );
                  return;
                }
                setState(() {
                  _notificationWindows.add(
                    BlockWindow(
                      startMinute: 13 * 60,
                      endMinute: 15 * 60,
                      label: 'Focus',
                    ),
                  );
                });
              },
            ),
          ],
        ),
      ),
      SectionHeader(
        'Deep work blocks',
        key: _deepWorkKey,
        number: 6,
        icon: CustomIconName.timer,
        subtitle: 'Your focused work time. Add at least one.',
      ),
      AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            TimePickerRow(
              label: 'Starts at',
              minuteOfDay: _deepWorkStartMinute,
              onChanged: (int minute) {
                setState(() => _deepWorkStartMinute = minute);
              },
            ),
            const SizedBox(height: AppSpacing.md),
            ValueSliderRow(
              label: 'Deep work duration',
              subtitle:
                  'How long each deep-work block lasts. '
                  'Blocked apps stay blocked during it.',
              valueText: '$_deepWorkDurationMinutes min',
              value: _deepWorkDurationMinutes.toDouble(),
              min: 30,
              max: 480,
              divisions: 30,
              step: 15,
              onChanged: (double value) {
                setState(() => _deepWorkDurationMinutes = value.round());
              },
            ),
            const SizedBox(height: AppSpacing.md),
            SecondaryButton(
              label: 'Add deep-work block',
              onPressed: () {
                setState(() {
                  _deepWorkBlocks.add(
                    DeepWorkBlock(
                      startMinute: _deepWorkStartMinute,
                      durationMinutes: _deepWorkDurationMinutes,
                    ),
                  );
                });
              },
            ),
            for (int i = 0; i < _deepWorkBlocks.length; i++)
              RuleRow(
                label: _deepWorkBlocks[i].label,
                value:
                    '${formatMinute12(_deepWorkBlocks[i].startMinute)} · '
                    '${_deepWorkBlocks[i].durationMinutes} min',
                trailing: IconButton(
                  icon: const Icon(Icons.close, color: AppColors.textMuted),
                  onPressed: () {
                    setState(() => _deepWorkBlocks.removeAt(i));
                  },
                ),
              ),
          ],
        ),
      ),
      const SectionHeader(
        'Strictness',
        number: 7,
        icon: CustomIconName.shield,
        subtitle: 'How hard the lock will be. 5 is the hardest.',
      ),
      AppCard(
        child: FixedSelectGrid(
          columns: 3,
          labels: <String>[
            for (int level = 1; level <= 5; level++)
              '$level · ${strictnessLabel(level)}',
          ],
          selected: <bool>[
            for (int level = 1; level <= 5; level++) _strictness == level,
          ],
          onTap: (int index) {
            setState(() => _strictness = index + 1);
          },
        ),
      ),
      SectionHeader(
        'Emergency contacts (max 2)',
        key: _contactsKey,
        number: 8,
        icon: CustomIconName.phone,
        subtitle: 'Two different people who can always reach you.',
      ),
      AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Text(whitelistSummary, style: AppType.bodySecondary),
            const SizedBox(height: AppSpacing.lg),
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
      padding: const EdgeInsets.symmetric(vertical: 16),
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
            child: CustomIcon(icon, size: 26),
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
                const SizedBox(height: 3),
                Text(
                  body,
                  style: AppType.bodySecondary.copyWith(
                    fontSize: 13.5,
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

  List<Widget> _stepThree() {
    final List<String> errors = <String>[];
    final DisciplineContract? contract = _buildContract(errors);
    return <Widget>[
      const Text('The binding agreement', style: AppType.title),
      const SizedBox(height: AppSpacing.md),
      const Text(
        'Fully offline: no account, no login, nothing leaves this '
        'phone. Your contract is stored encrypted on this device.',
        style: AppType.bodySecondary,
      ),
      const SizedBox(height: AppSpacing.md),
      const ErrorBanner(
        'Rules can ONLY be tightened, NEVER weakened or time-shifted for 90 days',
      ),
      const SectionHeader('Your exact locked rules'),
      if (contract == null)
        ErrorBanner(errors.join('\n'))
      else
        AppCard(
          child: Column(
            children: <Widget>[
              RuleRow(label: 'Goal', value: contract.goal),
              RuleRow(label: 'Faith mode', value: contract.faithMode.label),
              if (contract.faithMode == FaithMode.islam)
                RuleRow(
                  label: 'Calculation',
                  value:
                      '${contract.islamicMethod.label} · '
                      'Asr factor ${contract.asrShadowFactor}',
                ),
              RuleRow(
                label: 'Period',
                value:
                    '${contract.startDate.year}-'
                    '${contract.startDate.month.toString().padLeft(2, '0')}-'
                    '${contract.startDate.day.toString().padLeft(2, '0')}'
                    ' · 90 days',
              ),
              RuleRow(
                label: 'Blocked apps',
                value: _appNames(contract.blockedApps),
              ),
              RuleRow(
                label: 'Gaming apps',
                value: _appNames(contract.gamingApps),
              ),
              RuleRow(
                label: 'Always-allowed apps',
                value: _appNames(contract.whitelistApps),
              ),
              RuleRow(
                label: 'Gaming caps',
                value:
                    '${contract.gamingLimitMinutes} min/day · '
                    '${contract.gamingWeeklyLimitMinutes} min/week',
              ),
              RuleRow(
                label: 'Short-video block',
                value: contract.blockShortVideo ? 'On' : 'Off',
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
                      '${formatMinute12(block.startMinute)} · '
                      '${block.durationMinutes} min',
                ),
              RuleRow(
                label: 'Strictness',
                value:
                    '${contract.strictness} · '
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
          ),
        ),
      const SizedBox(height: AppSpacing.md),
      AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Text('For the next 90 days', style: AppType.sectionTitle),
            const SizedBox(height: AppSpacing.xs),
            const Text(
              'Read this once. Then sign.',
              style: AppType.sectionSubtitle,
            ),
            const SizedBox(height: AppSpacing.lg),
            _agreementRow(
              CustomIconName.lock,
              'Locked for 90 days',
              'Faith, goal, times and contacts cannot change.',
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
              CustomIconName.phone,
              'Emergency always open',
              'Calls, dialer, alarms, bank codes and your contacts '
                  'always work.',
              last: true,
            ),
          ],
        ),
      ),
      const SizedBox(height: AppSpacing.md),
      Material(
        color: Colors.transparent,
        child: CheckboxListTile(
          title: const Text('I accept this agreement', style: AppType.body),
          value: _agreementAccepted,
          activeColor: AppColors.accent,
          checkColor: AppColors.onAccent,
          contentPadding: EdgeInsets.zero,
          onChanged: (bool? value) {
            setState(() => _agreementAccepted = value ?? false);
          },
        ),
      ),
      Container(
        padding: const EdgeInsets.all(AppSpacing.lg),
        decoration: BoxDecoration(
          color: AppColors.surfaceRaised,
          borderRadius: BorderRadius.circular(AppRadii.lg),
          border: Border.all(
            color: _signPhraseOk ? AppColors.success : AppColors.border,
            width: _signPhraseOk ? 1.6 : 1,
          ),
        ),
        child: Column(
          children: <Widget>[
            const Text('Type $signingPhrase to sign', style: AppType.caption),
            const SizedBox(height: AppSpacing.sm),
            TextField(
              controller: _signingController,
              textAlign: TextAlign.center,
              textCapitalization: TextCapitalization.characters,
              style: AppType.title.copyWith(
                fontSize: 24,
                letterSpacing: 6,
                color: _signPhraseOk
                    ? AppColors.success
                    : AppColors.textPrimary,
              ),
              decoration: InputDecoration(
                hintText: signingPhrase,
                hintStyle: AppType.title.copyWith(
                  fontSize: 24,
                  letterSpacing: 6,
                  color: AppColors.textMuted,
                ),
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
                suffixIcon: _signPhraseOk
                    ? const Icon(Icons.check_circle, color: AppColors.success)
                    : null,
              ),
            ),
          ],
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
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadii.pill),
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
              const Text('Sign the 90-day contract', style: AppType.button),
            ],
          ),
        ),
      ),
    ];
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
    'Saving your contract',
    'Locking blocked apps',
    'Setting notification windows',
    'Starting Day 1 of 90',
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
      child: Dialog.fullscreen(
        backgroundColor: AppColors.background,
        child: Center(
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
                for (int i = 0; i < _steps.length; i++)
                  AnimatedOpacity(
                    duration: const Duration(milliseconds: 300),
                    opacity: i <= _step ? 1 : 0.25,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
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
