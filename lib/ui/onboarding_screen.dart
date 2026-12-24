/// Onboarding: choose faith mode, set the goal and initial rules, review
/// the agreement, and sign it by typing the signing phrase.
///
/// Everything chosen here becomes locked at signing. This screen is the
/// only place in the app where rules can be freely edited — after
/// signing, the contract screen offers tighten-only actions.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../domain/anchors.dart';
import '../domain/contract.dart';
import '../foundation/constants.dart';
import '../foundation/tokens.dart';
import '../foundation/widgets.dart';

/// Callback invoked with the fully built contract when the user signs.
/// Returns an error message to display, or null on success.
typedef SignCallback = Future<String?> Function(DisciplineContract contract);

/// The onboarding + signing flow.
class OnboardingScreen extends StatefulWidget {
  /// Creates the onboarding screen.
  const OnboardingScreen({required this.onSign, super.key});

  /// Signing handler owned by the app root (backend + persistence).
  final SignCallback onSign;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  FaithMode _faithMode = FaithMode.islam;
  int _strictness = 3;
  bool _seasonalObservance = false;
  IslamicCalculationMethod _islamicMethod = IslamicCalculationMethod.mwl;
  bool _hanafiAsr = false;
  int _gamingLimitMinutes = 30;
  final List<BlockWindow> _notificationWindows = <BlockWindow>[
    BlockWindow(startMinute: 22 * 60, endMinute: 6 * 60, label: 'Night'),
  ];
  int _deepWorkStartMinute = 9 * 60;
  int _deepWorkDurationMinutes = 90;
  final List<DeepWorkBlock> _deepWorkBlocks = <DeepWorkBlock>[];
  bool _agreementAccepted = false;
  bool _signing = false;
  String? _error;

  final TextEditingController _goalController = TextEditingController();
  final TextEditingController _blockedAppsController = TextEditingController();
  final TextEditingController _contactOneController = TextEditingController();
  final TextEditingController _contactTwoController = TextEditingController();
  final TextEditingController _timezoneController =
      TextEditingController(text: 'Asia/Dhaka');
  final TextEditingController _latitudeController =
      TextEditingController(text: '23.8103');
  final TextEditingController _longitudeController =
      TextEditingController(text: '90.4125');
  final TextEditingController _offsetController =
      TextEditingController(text: '360');
  final TextEditingController _signingController = TextEditingController();

  @override
  void dispose() {
    _goalController.dispose();
    _blockedAppsController.dispose();
    _contactOneController.dispose();
    _contactTwoController.dispose();
    _timezoneController.dispose();
    _latitudeController.dispose();
    _longitudeController.dispose();
    _offsetController.dispose();
    _signingController.dispose();
    super.dispose();
  }

  Set<String> get _blockedApps {
    return _blockedAppsController.text
        .split(RegExp(r'[\n,]'))
        .map((String app) => app.trim().toLowerCase())
        .where((String app) => app.isNotEmpty)
        .toSet();
  }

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

    // UUID v4 layout.
    return '${hex(4)}-${hex(2)}-4${hex(2).substring(1)}-'
        '${(8 + random.nextInt(4)).toRadixString(16)}${hex(2).substring(1)}-'
        '${hex(6)}';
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
      errors.add('Timezone is required (e.g. Asia/Dhaka).');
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
      setState(() => _error = errors.join('\n'));
      return;
    }
    setState(() {
      _signing = true;
      _error = null;
    });
    final String? failure = await widget.onSign(contract);
    if (!mounted) {
      return;
    }
    setState(() {
      _signing = false;
      _error = failure;
    });
  }

  @override
  Widget build(BuildContext context) {
    final List<String> previewErrors = <String>[];
    final DisciplineContract? preview = _buildContract(previewErrors);
    final AnchorSchedule? previewSchedule = preview == null
        ? null
        : scheduleFor(preview, DateTime.now());

    return Scaffold(
      appBar: AppBar(title: const Text(appName)),
      body: ListView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        children: <Widget>[
          const Text('90 days. One direction.', style: AppType.title),
          const SizedBox(height: AppSpacing.sm),
          const Text(
            'Choose your anchors and your restrictions now. Once you '
            'sign, rules can only become stricter — never weaker — '
            'until the 90 days end.',
            style: AppType.bodySecondary,
          ),
          const SectionHeader('Faith / spiritual mode'),
          Wrap(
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
          if (_faithMode == FaithMode.islam) ...<Widget>[
            const SectionHeader('Calculation method (locked)'),
            Wrap(
              spacing: AppSpacing.sm,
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
            ToggleRow(
              label: 'Hanafi Asr (shadow factor 2)',
              subtitle: 'Off = majority Asr (shadow factor 1). '
                  'Locked after signing.',
              value: _hanafiAsr,
              onChanged: (bool value) {
                setState(() => _hanafiAsr = value);
              },
            ),
          ],
          ToggleRow(
            label: _faithMode.seasonalLabel,
            subtitle: 'Can be switched on later. Never off.',
            value: _seasonalObservance,
            onChanged: (bool value) {
              setState(() => _seasonalObservance = value);
            },
          ),
          const SectionHeader('Your 90-day goal'),
          AppTextField(
            controller: _goalController,
            label: 'Goal',
            hint: 'e.g. Pray on time, study 4 hours daily, no games',
            maxLines: 2,
          ),
          const SectionHeader('Blocked apps'),
          AppTextField(
            controller: _blockedAppsController,
            label: 'Package names, one per line',
            hint: 'com.example.game\ncom.example.social',
            helperText:
                'More can be added after signing. None can be removed.',
            maxLines: 4,
          ),
          const SectionHeader('Gaming limit'),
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
                    setState(
                      () => _deepWorkDurationMinutes = value.round(),
                    );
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
                    value:
                        '${formatMinute(_deepWorkBlocks[i].startMinute)} · '
                        '${_deepWorkBlocks[i].durationMinutes} min',
                    trailing: IconButton(
                      icon: const Icon(
                        Icons.close,
                        color: AppColors.textMuted,
                      ),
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
          const SectionHeader('Location & timezone (locked)'),
          AppTextField(
            controller: _timezoneController,
            label: 'IANA timezone',
            hint: 'Asia/Dhaka',
          ),
          AppTextField(
            controller: _offsetController,
            label: 'UTC offset in minutes',
            hint: '360 for UTC+6',
            keyboardType: TextInputType.number,
          ),
          AppTextField(
            controller: _latitudeController,
            label: 'Latitude',
            keyboardType:
                const TextInputType.numberWithOptions(decimal: true),
          ),
          AppTextField(
            controller: _longitudeController,
            label: 'Longitude',
            keyboardType:
                const TextInputType.numberWithOptions(decimal: true),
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
          const SectionHeader('The agreement'),
          const AppCard(
            child: Text(
              'Military Proton — I understand that for 90 days from today:\n\n'
              '• My faith mode, goal, anchor rules, deep-work blocks, '
              'timezone, and emergency contacts cannot change.\n'
              '• Blocked apps cannot be removed; notification blocking '
              'cannot shrink; my gaming limit cannot rise; strictness '
              'cannot fall.\n'
              '• I may only tighten: add blocked apps, extend block '
              'windows, lower the gaming limit, raise strictness.\n'
              '• There is no pause, skip, or streak reset. A missed day '
              'breaks the streak permanently.\n'
              '• Server time is authoritative; changing my device clock '
              'changes nothing.\n'
              '• Emergency calls, dialer, alarms, bank/SMS codes, and my '
              'emergency contacts always remain available.',
              style: AppType.body,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          ToggleRow(
            label: 'I accept this agreement',
            value: _agreementAccepted,
            onChanged: (bool value) {
              setState(() => _agreementAccepted = value);
            },
          ),
          AppTextField(
            controller: _signingController,
            label: 'Type $signingPhrase to sign',
          ),
          if (_error != null) ...<Widget>[
            ErrorBanner(_error!),
            const SizedBox(height: AppSpacing.md),
          ],
          PrimaryButton(
            label: 'Sign the 90-day contract',
            busy: _signing,
            onPressed: _sign,
          ),
          const SizedBox(height: AppSpacing.huge),
        ],
      ),
    );
  }
}
