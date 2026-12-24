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
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../data/contract_store.dart';
import '../domain/anchors.dart';
import '../domain/contract.dart';
import '../foundation/constants.dart';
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
    if (_offsetController.text.isEmpty) {
      _offsetController.text =
          DateTime.now().timeZoneOffset.inMinutes.toString();
    }
    _restoreDraft();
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
          ..addAll(
            draft.blockedApps.where(socialPresetApps.values.contains),
          );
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
        _contactOneController.text =
            draft.emergencyContacts.isNotEmpty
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
        _locationNote = 'Draft restored from your last setup session. '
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

  /// Shows [message] as a floating banner at the TOP of the page,
  /// animated in, auto-dismissing after a few seconds (Nur: errors
  /// buried at the bottom are never seen).
  void _showError(String message) {
    _errorTimer?.cancel();
    setState(() => _error = message);
    _errorTimer = Timer(const Duration(milliseconds: 4500), () {
      if (mounted) {
        setState(() => _error = null);
      }
    });
  }

  void _clearError() {
    _errorTimer?.cancel();
    _error = null;
  }
  String? _locationNote;

  final TextEditingController _goalController = TextEditingController();
  final TextEditingController _blockedAppsController =
      TextEditingController();
  final TextEditingController _gamingAppsController = TextEditingController();
  final TextEditingController _contactOneController = TextEditingController();
  final TextEditingController _contactTwoController = TextEditingController();
  // FA-11: no hardcoded city defaults. Location must be detected or
  // entered manually and confirmed; (0, 0) is rejected.
  final TextEditingController _cityController = TextEditingController();
  final TextEditingController _timezoneController = TextEditingController();
  final TextEditingController _latitudeController = TextEditingController();
  final TextEditingController _longitudeController =
      TextEditingController();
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
    return <String>{..._presetApps, ..._parseApps(_blockedAppsController.text)};
  }

  Set<String> get _gamingApps => _parseApps(_gamingAppsController.text);

  Set<String> get _whitelistApps =>
      _parseApps(_whitelistAppsController.text);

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
    final double? longitude =
        double.tryParse(_longitudeController.text.trim());
    final int? offset = int.tryParse(_offsetController.text.trim());
    if (_goalController.text.trim().isEmpty) {
      errors.add('Set your 90-day goal.');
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
      errors.add(
        'Timezone is not complete. Write it like Asia/Dhaka.',
      );
    }
    if (!_timezoneConfirmed) {
      errors.add('Confirm the timezone is yours — it locks at signing.');
    }
    if (!_locationDetected && _cityController.text.trim().isEmpty) {
      errors.add(
        'Detect your location or enter your city with coordinates.',
      );
    }
    if (latitude == 0 && longitude == 0) {
      errors.add('Coordinates (0, 0) are not a real location.');
    }
    if (_deepWorkBlocks.isEmpty) {
      errors.add('Add at least one deep-work block.');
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
    })? location = await widget.platform.getLocation();
    if (!mounted) {
      return;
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
            _ => location.latitude == null || location.longitude == null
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
        _longitudeController.text =
            location.longitude!.toStringAsFixed(4);
        if (location.city != null && location.city!.isNotEmpty) {
          _cityController.text = location.city!;
        }
        if (location.timezoneId != null &&
            location.timezoneId!.isNotEmpty) {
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
          if (location.timezoneId != null &&
              location.timezoneId!.isNotEmpty)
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
      _showError(errors.join('\n'));
      return;
    }
    setState(() {
      _signing = true;
      _clearError();
    });
    final String? failure = await widget.onSign(contract);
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

  void _next() {
    final List<String> errors = <String>[];
    if (_step == 1) {
      // FA-11 gate before leaving location step.
      final double? lat = double.tryParse(_latitudeController.text.trim());
      final double? lng =
          double.tryParse(_longitudeController.text.trim());
      if (lat == null || lng == null || (lat == 0 && lng == 0)) {
        errors.add(
          'Detect your location or enter real city coordinates first.',
        );
      }
      if (_timezoneController.text.trim().isEmpty ||
          !_timezoneConfirmed) {
        errors.add('Enter and confirm your IANA timezone.');
      } else if (!_timezoneController.text.trim().contains('/')) {
        errors.add(
          'Timezone is not complete. Write it like Asia/Dhaka.',
        );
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
      _showError(errors.join('\n'));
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
      appBar: AppBar(title: const Text(appName)),
      body: Stack(
        children: <Widget>[
          ListView(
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
                offset: _error == null
                    ? const Offset(0, -1.5)
                    : Offset.zero,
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
    );
  }

  List<Widget> _stepOne() {
    final List<String> previewErrors = <String>[];
    final DisciplineContract? preview = _buildContract(previewErrors);
    final AnchorSchedule? previewSchedule =
        preview == null ? null : scheduleFor(preview, DateTime.now());
    return <Widget>[
      const Text('90 days. One direction.', style: AppType.title),
      const SizedBox(height: AppSpacing.sm),
      const Text(
        'Choose your anchors now. Once you sign, rules can only become '
        'stricter — never weaker — until the 90 days end.',
        style: AppType.bodySecondary,
      ),
      const SectionHeader('Faith / spiritual mode'),
      AppCard(
        child: Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: <Widget>[
            for (final FaithMode mode in FaithMode.values)
              ChoiceChip(
                label: Text(mode.label),
                selected: _faithMode == mode,
                onSelected: (bool selected) {
                  if (selected) {
                    setState(() => _faithMode = mode);
                  }
                },
              ),
          ],
        ),
      ),
      if (_faithMode == FaithMode.islam) ...<Widget>[
        const SectionHeader('Calculation method (locked)'),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: <Widget>[
                  for (final IslamicCalculationMethod method
                      in IslamicCalculationMethod.values)
                    ChoiceChip(
                      label: Text(method.label),
                      selected: _islamicMethod == method,
                      onSelected: (bool selected) {
                        if (selected) {
                          setState(() => _islamicMethod = method);
                        }
                      },
                    ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              ToggleRow(
                label: 'Hanafi Asr (shadow factor 2)',
                subtitle: 'Off = majority Asr (shadow factor 1). Locked.',
                value: _hanafiAsr,
                onChanged: (bool value) =>
                    setState(() => _hanafiAsr = value),
              ),
              ToggleRow(
                label: _faithMode.seasonalLabel,
                subtitle: 'Can be switched on later. Never off.',
                value: _seasonalObservance,
                onChanged: (bool value) {
                  setState(() => _seasonalObservance = value);
                },
              ),
            ],
          ),
        ),
      ] else ...<Widget>[
        const SectionHeader('Seasonal observance'),
        AppCard(
          child: ToggleRow(
            label: _faithMode.seasonalLabel,
            subtitle: 'Can be switched on later. Never off.',
            value: _seasonalObservance,
            onChanged: (bool value) {
              setState(() => _seasonalObservance = value);
            },
          ),
        ),
      ],
      const SectionHeader('Location & timezone (locked)'),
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
              hint: 'Write your city name',
              helperText: 'Filled automatically when you detect location.',
            ),
            AppTextField(
              controller: _timezoneController,
              label: 'IANA timezone',
              hint: 'Write Asia/Dhaka for Bangladesh',
              helperText: 'Format: Region/City. Detect fills this for you.',
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text(
                'This is my timezone and location',
                style: AppType.body,
              ),
              subtitle: const Text(
                'Anchor times derive from these and lock at signing.',
                style: AppType.caption,
              ),
              value: _timezoneConfirmed,
              onChanged: (bool? value) {
                setState(() => _timezoneConfirmed = value ?? false);
              },
            ),
            const SizedBox(height: AppSpacing.sm),
            AppTextField(
              controller: _offsetController,
              label: 'UTC offset in minutes',
              hint: 'Write 360 for Bangladesh',
              helperText: 'Prefilled from this phone. 60 minutes = 1 hour.',
              keyboardType: TextInputType.number,
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Expanded(
                  child: AppTextField(
                    controller: _latitudeController,
                    label: 'Latitude',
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
      if (previewSchedule != null) ...<Widget>[
        const SectionHeader("Today's anchors (preview)"),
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
    return <Widget>[
      const Text('Goal & non-negotiables', style: AppType.title),
      const SectionHeader('Your 90-day goal'),
      AppTextField(
        controller: _goalController,
        label: 'Goal',
        hint: 'Pray on time, study 4 hours daily, no games',
        maxLines: 2,
      ),
      const SectionHeader('Block social / short-form apps'),
      Wrap(
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.sm,
        children: <Widget>[
          for (final MapEntry<String, String> preset
              in socialPresetApps.entries)
            FilterChip(
              label: Text(preset.key),
              selected: _presetApps.contains(preset.value),
              onSelected: (bool selected) {
                setState(() {
                  if (selected) {
                    _presetApps.add(preset.value);
                  } else {
                    _presetApps.remove(preset.value);
                  }
                });
              },
            ),
        ],
      ),
      const SizedBox(height: AppSpacing.md),
      AppTextField(
        controller: _blockedAppsController,
        label: 'More package names, one per line',
        hint: 'com.example.social',
        helperText: 'More can be added after signing. None removed.',
        maxLines: 3,
      ),
      ToggleRow(
        label: 'Block short video (Reels / Shorts)',
        subtitle: 'Intercepts short-video surfaces inside apps that '
            'are not fully blocked. Can switch on later, never off.',
        value: _blockShortVideo,
        onChanged: (bool value) {
          setState(() => _blockShortVideo = value);
        },
      ),
      const SectionHeader('Gaming caps'),
      AppTextField(
        controller: _gamingAppsController,
        label: 'Gaming package names, one per line',
        hint: 'com.example.game',
        helperText: 'Caps apply to their combined foreground time.',
        maxLines: 3,
      ),
      const SectionHeader('Always-allowed apps (signing only)'),
      AppTextField(
        controller: _whitelistAppsController,
        label: 'Whitelist package names, one per line',
        hint: 'com.example.banking',
        helperText: 'Chosen only now and locked at signing — '
            'whitelist can never be widened later.',
        maxLines: 2,
      ),
      RuleRow(
        label: 'Maximum gaming per day',
        value: '$_gamingLimitMinutes min',
      ),
      Slider(
        value: _gamingLimitMinutes.toDouble(),
        max: 240,
        divisions: 48,
        label: '$_gamingLimitMinutes min',
        onChanged: (double value) {
          setState(() => _gamingLimitMinutes = value.round());
        },
      ),
      RuleRow(
        label: 'Maximum gaming per week',
        value: '$_gamingWeeklyLimitMinutes min',
      ),
      Slider(
        value: _gamingWeeklyLimitMinutes.toDouble(),
        max: 1680,
        divisions: 56,
        label: '$_gamingWeeklyLimitMinutes min',
        onChanged: (double value) {
          setState(() => _gamingWeeklyLimitMinutes = value.round());
        },
      ),
      const SectionHeader('Notification block windows'),
      for (int i = 0; i < _notificationWindows.length; i++)
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              WindowPickerRow(
                window: _notificationWindows[i],
                onChanged: (BlockWindow window) {
                  setState(() => _notificationWindows[i] = window);
                },
              ),
              TextButton(
                onPressed: () {
                  setState(() => _notificationWindows.removeAt(i));
                },
                child: const Text('Remove window (before signing only)'),
              ),
            ],
          ),
        ),
      const SizedBox(height: AppSpacing.md),
      SecondaryButton(
        label: 'Add notification window',
        onPressed: () {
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
      const SectionHeader('Deep work blocks'),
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
            RuleRow(
              label: 'Duration',
              value: '$_deepWorkDurationMinutes min',
            ),
            Slider(
              value: _deepWorkDurationMinutes.toDouble(),
              min: 30,
              max: 480,
              divisions: 30,
              label: '$_deepWorkDurationMinutes min',
              onChanged: (double value) {
                setState(() => _deepWorkDurationMinutes = value.round());
              },
            ),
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
                value: '${formatMinute(_deepWorkBlocks[i].startMinute)} · '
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
      const SectionHeader('Strictness'),
      Wrap(
        spacing: AppSpacing.sm,
        children: <Widget>[
          for (int level = 1; level <= 5; level++)
            ChoiceChip(
              label: Text('$level · ${strictnessLabel(level)}'),
              selected: _strictness == level,
              onSelected: (bool selected) {
                if (selected) {
                  setState(() => _strictness = level);
                }
              },
            ),
        ],
      ),
      const SectionHeader('Emergency contacts (max 2)'),
      const Text(whitelistSummary, style: AppType.bodySecondary),
      const SizedBox(height: AppSpacing.md),
      AppTextField(
        controller: _contactOneController,
        label: 'Emergency contact 1 (phone)',
        keyboardType: TextInputType.phone,
      ),
      AppTextField(
        controller: _contactTwoController,
        label: 'Emergency contact 2 (phone)',
        keyboardType: TextInputType.phone,
      ),
    ];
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
                  value: '${contract.islamicMethod.label} · '
                      'Asr factor ${contract.asrShadowFactor}',
                ),
              RuleRow(
                label: 'Period',
                value: '${contract.startDate.year}-'
                    '${contract.startDate.month.toString().padLeft(2, '0')}-'
                    '${contract.startDate.day.toString().padLeft(2, '0')}'
                    ' · 90 days',
              ),
              RuleRow(
                label: 'Blocked apps',
                value: contract.blockedApps.isEmpty
                    ? 'None'
                    : (contract.blockedApps.toList()..sort()).join('\n'),
              ),
              RuleRow(
                label: 'Gaming apps',
                value: contract.gamingApps.isEmpty
                    ? 'None'
                    : (contract.gamingApps.toList()..sort()).join('\n'),
              ),
              RuleRow(
                label: 'Gaming caps',
                value: '${contract.gamingLimitMinutes} min/day · '
                    '${contract.gamingWeeklyLimitMinutes} min/week',
              ),
              RuleRow(
                label: 'Short-video block',
                value: contract.blockShortVideo ? 'On' : 'Off',
              ),
              for (final BlockWindow window
                  in contract.notificationBlockWindows)
                RuleRow(
                  label: 'Notifications blocked',
                  value: blockWindowLabel(window),
                ),
              for (final DeepWorkBlock block in contract.deepWorkBlocks)
                RuleRow(
                  label: block.label,
                  value: '${formatMinute(block.startMinute)} · '
                      '${block.durationMinutes} min',
                ),
              RuleRow(
                label: 'Strictness',
                value: '${contract.strictness} · '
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
      const AppCard(
        child: Text(
          'I understand that for 90 days from today:\n\n'
          '• My faith mode, goal, anchor rules, deep-work blocks, '
          'timezone, location, and emergency contacts cannot change.\n'
          '• Blocked and gaming apps cannot be removed; notification '
          'blocking cannot shrink; gaming caps cannot rise; '
          'strictness cannot fall; short-video blocking cannot '
          'switch off.\n'
          '• I may only tighten: add blocked/gaming apps, extend '
          'windows, lower caps, raise strictness.\n'
          '• There is no pause, skip, freeze, repair, or streak '
          'reset. A missed day breaks the streak permanently.\n'
          '• Time is anchored on-device (monotonic clock); changing '
          'my device clock or timezone is detected and logged '
          'locally.\n'
          '• Clearing app storage or uninstalling removes '
          'enforcement and all local data — there is no server '
          'copy. That is the accepted offline limit.\n'
          '• Emergency calls, dialer, alarms, bank/SMS codes, and my '
          'emergency contacts always remain available.',
          style: AppType.body,
        ),
      ),
      const SizedBox(height: AppSpacing.md),
      CheckboxListTile(
        title: const Text('I accept this agreement', style: AppType.body),
        value: _agreementAccepted,
        activeColor: AppColors.accent,
        checkColor: AppColors.onAccent,
        contentPadding: EdgeInsets.zero,
        onChanged: (bool? value) {
          setState(() => _agreementAccepted = value ?? false);
        },
      ),
      AppTextField(
        controller: _signingController,
        label: 'Type $signingPhrase to sign',
      ),
      PrimaryButton(
        label: 'Sign the 90-day contract',
        busy: _signing,
        onPressed: _sign,
      ),
    ];
  }

  List<Widget> _stepFour() {
    return <Widget>[
      const Text('Permission setup', style: AppType.title),
      const SizedBox(height: AppSpacing.sm),
      const Text(
        'Contract signed. Now arm the enforcement layer.',
        style: AppType.bodySecondary,
      ),
      const SizedBox(height: AppSpacing.lg),
      PermissionSetup(
        platform: widget.platform,
        onFinish: widget.onFinished,
      ),
    ];
  }
}
