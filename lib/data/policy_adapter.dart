/// THE adapter between the one Dart contract model and every other layer.
///
/// Single-foundation rule: [DisciplineContract] is the only contract model
/// in the app. Three wire shapes are derived from it, and this file is the
/// only place that knows any of them:
///
/// 1. **Backend policy + locked config** (snake_case) — the `policy` and
///    `locked_config` documents accepted by `POST /contracts/sign` and
///    `POST /contracts/tighten` (see `docs/openapi.yaml`). Canonical rules
///    live in Postgres `locked_rules`; this document is the input that
///    creates/tightens those rows, never a second stored copy.
/// 2. **Native projection** (camelCase) — the dumb enforcement document the
///    Android blocker (Kotlin `Policy.kt`) and iOS extensions parse. It is
///    derived here, never authored anywhere else.
/// 3. **Request bodies** for the contracts Edge Function API.
///
/// Field-name mapping is documented in `docs/architecture.md`; if a name
/// changes, it changes here and in that table, nowhere else.
library;

import '../domain/anchors.dart';
import '../domain/contract.dart';
import '../domain/deep_work.dart';
import '../domain/time_guard.dart';
import '../foundation/constants.dart';

/// Backend `faith_mode` value for the contract's [FaithMode].
///
/// The backend enum is `islam | hinduism | christianity | buddhism |
/// universal`; the Dart enum names are shorter. This is the one mapping.
String backendFaithMode(FaithMode mode) {
  switch (mode) {
    case FaithMode.islam:
      return 'islam';
    case FaithMode.hindu:
      return 'hinduism';
    case FaithMode.christian:
      return 'christianity';
    case FaithMode.buddhistUniversal:
      return 'buddhism';
  }
}

/// One notification window in backend shape.
///
/// Backend windows require `start_minute != end_minute`, both in `0..1439`
/// (overnight wraps). A Dart full-day window (`start == end`) therefore
/// splits into two windows whose union is the whole day, and a Dart end of
/// 1440 becomes backend end 0 (midnight, overnight wrap).
List<Map<String, Object?>> _backendNotificationWindows(BlockWindow window) {
  Map<String, Object?> entry(int start, int end) {
    return <String, Object?>{
      'target': 'notifications:all',
      'start_minute': start,
      'end_minute': end,
    };
  }

  if (window.isFullDay) {
    return <Map<String, Object?>>[entry(0, 720), entry(720, 0)];
  }
  final int end = window.endMinute == minutesPerDay ? 0 : window.endMinute;
  return <Map<String, Object?>>[entry(window.startMinute, end)];
}

/// The backend `policy` document for [contract] (sign/tighten input).
///
/// Deep-work blocks are sent as locked clock windows
/// (`start_minute`/`end_minute`/`daily_limit_minutes` = duration), which
/// the backend stores as `minute:` anchor refs in `locked_rules`; the
/// canonical projection it derives back is byte-identical, so the
/// tighten-time comparison of locked deep-work blocks always matches.
Map<String, Object?> backendPolicy(DisciplineContract contract) {
  final List<String> sortedApps =
      contract.blockedApps.where((String p) => !isProtectedPackage(p)).toList()
        ..sort();
  final List<String> sortedGamingApps =
      contract.gamingApps.where((String p) => !isProtectedPackage(p)).toList()
        ..sort();
  return <String, Object?>{
    'blocked_apps': sortedApps,
    'notification_windows': <Map<String, Object?>>[
      for (final BlockWindow window in contract.notificationBlockWindows)
        ..._backendNotificationWindows(window),
    ],
    'deep_work_blocks': <Map<String, Object?>>[
      for (final DeepWorkBlock block in contract.deepWorkBlocks)
        <String, Object?>{
          'label': block.label,
          'start_minute': block.startMinute,
          'end_minute': block.endMinute,
          'daily_limit_minutes': block.durationMinutes,
        },
    ],
    'custom_lock_windows': <Map<String, Object?>>[
      for (final BlockWindow window in contract.customLockWindows)
        <String, Object?>{
          'start_minute': window.startMinute,
          'end_minute': window.endMinute == minutesPerDay
              ? 0
              : window.endMinute,
          'label': window.label,
        },
    ],
    'strictness': contract.strictness,
    'gaming_limit_minutes': contract.gamingLimitMinutes,
    'gaming_apps': sortedGamingApps,
    'gaming_weekly_limit_minutes': contract.gamingWeeklyLimitMinutes,
    'block_short_video': contract.effectiveBlockShortVideo,
    'delay_seconds': contract.delaySeconds,
    'whitelist_apps':
        contract.whitelistApps
            .where((String p) => !isProtectedPackage(p))
            .toList()
          ..sort(),
  };
}

/// The backend `locked_config` document for [contract] (signing only;
/// immutable afterwards).
///
/// Dart emergency contacts are phone-number strings; the backend stores
/// `{name, phone}` objects, so the adapter synthesises the display name.
/// The safety whitelist categories are always all-true — there is no
/// contract state in which they can be disabled.
Map<String, Object?> backendLockedConfig(DisciplineContract contract) {
  return <String, Object?>{
    'anchor_offsets': contract.anchorOffsetsMinutes,
    'emergency_contacts': <Map<String, Object?>>[
      for (int i = 0; i < contract.emergencyContacts.length; i++)
        <String, Object?>{
          'name': 'Emergency contact ${i + 1}',
          'phone': contract.emergencyContacts[i],
        },
    ],
    'whitelist': <String, Object?>{
      'emergency_calls': true,
      'dialer': true,
      'alarms': true,
      'otp': true,
    },
    'whitelist_apps':
        contract.whitelistApps
            .where((String p) => !isProtectedPackage(p))
            .toList()
          ..sort(),
    'islam_method': contract.islamicMethod.name,
    'asr_factor': contract.asrShadowFactor,
    // FA-04: the backend canonical locked_config preserves exactly
    // `fasting` + `digital_fast`, and its anchor engine reads
    // `fasting` for Ramadan Suhoor/Iftar (Islam), Hindu fast break,
    // and Lent fast (Christianity). Send seasonal observance in that
    // form for every faith, or Islam/Christian seasonal choices are
    // silently dropped at signing and lost on restore.
    'fasting':
        contract.faithMode != FaithMode.buddhistUniversal &&
        contract.seasonalObservance,
    'digital_fast':
        contract.faithMode == FaithMode.buddhistUniversal &&
        contract.seasonalObservance,
    'seasonal_observance': contract.seasonalObservance,
  };
}

/// Request body for `POST /functions/v1/contracts/sign`.
///
/// [deviceId] is the persisted device fingerprint: the backend binds
/// contract activation to the verified account + this device, so
/// abandoning the account does not orphan the contract (BE-03).
Map<String, Object?> signContractRequestBody(
  DisciplineContract contract, {
  String deviceId = '',
}) {
  return <String, Object?>{
    'faith_mode': backendFaithMode(contract.faithMode),
    'goal': contract.goal,
    'timezone': contract.timezoneId,
    'lat': contract.latitude,
    'lng': contract.longitude,
    'device_id': deviceId,
    'policy': backendPolicy(contract),
    'locked_config': backendLockedConfig(contract),
  };
}

/// Contract-local calendar date as `YYYY-MM-DD` for API payloads.
String contractLocalDateString(DateTime contractLocalDate) {
  return contractLocalDate.toIso8601String().substring(0, 10);
}

/// Request body for `POST /contracts/anchors/complete` (UI-03).
///
/// Carries the client contract-local [dateLocal] and the authoritative
/// [completedAtUtc] timestamp so a completion queued offline is
/// attributed to the day/window it actually happened in, not the day
/// the queue happened to flush. The server still validates the anchor
/// window against its own clock (BE-02) — these are claims it checks,
/// never values it trusts blindly.
Map<String, Object?> completeAnchorRequestBody({
  required String contractId,
  required String anchorName,
  required DateTime dateLocal,
  required DateTime completedAtUtc,
}) {
  return <String, Object?>{
    'contract_id': contractId,
    'anchor_name': anchorName,
    'date_local': contractLocalDateString(dateLocal),
    'completed_at_utc': completedAtUtc.toUtc().toIso8601String(),
  };
}

/// Request body for `POST /contracts/metrics` (UI-03): same
/// date/timestamp attribution as anchor completions, so offline
/// metrics land on the contract-local day they describe.
Map<String, Object?> dailyMetricsRequestBody({
  required String contractId,
  required int deepWorkMinutes,
  required int gamingMinutes,
  required DateTime dateLocal,
  required DateTime recordedAtUtc,
}) {
  return <String, Object?>{
    'contract_id': contractId,
    'deep_work_minutes': deepWorkMinutes,
    'gaming_minutes': gamingMinutes,
    'date_local': contractLocalDateString(dateLocal),
    'recorded_at_utc': recordedAtUtc.toUtc().toIso8601String(),
  };
}

/// Request body for `POST /contracts/streak/evaluate`: the server
/// judges elapsed days (MISSED rows, day-91 completion).
Map<String, Object?> evaluateStreakRequestBody(String contractId) {
  return <String, Object?>{'contract_id': contractId};
}

/// Request body for `POST /functions/v1/contracts/tighten`.
///
/// [signed] must carry the backend contract id (adopted at signing via
/// [contractWithBackendId]); `expected_version` is the signed version, so
/// a stale client gets `VERSION_CONFLICT` instead of silently winning.
Map<String, Object?> tightenContractRequestBody(
  DisciplineContract signed,
  DisciplineContract candidate,
) {
  return <String, Object?>{
    'contract_id': signed.id,
    'policy': backendPolicy(candidate),
    'expected_version': signed.version,
  };
}

/// Request body for `POST /functions/v1/contracts/bypass-attempt`.
Map<String, Object?> bypassAttemptRequestBody(BypassAttempt attempt) {
  return <String, Object?>{
    'contract_id': attempt.contractId,
    'reason': attempt.kind == BypassKind.clockTamper
        ? 'clock_drift'
        : attempt.kind,
    'kind': attempt.kind,
    'detail': attempt.detail,
    'client_drift_seconds': attempt.drift.inSeconds,
    'detected_at_utc': attempt.deviceUtc.toUtc().toIso8601String(),
  };
}

/// Returns [contract] with its id replaced by the backend-issued
/// [backendId] from the sign response.
///
/// The onboarding id is a local placeholder; the Postgres contract id is
/// the identity every later API call (`tighten`, `bypass-attempt`) needs.
/// This swap happens exactly once, at signing, before the contract is
/// persisted — afterwards the ratchet treats the id as immutable.
DisciplineContract contractWithBackendId(
  DisciplineContract contract,
  String backendId,
) {
  return DisciplineContract(
    id: backendId,
    faithMode: contract.faithMode,
    goal: contract.goal,
    startDate: contract.startDate,
    blockedApps: contract.blockedApps,
    gamingLimitMinutes: contract.gamingLimitMinutes,
    gamingApps: contract.gamingApps,
    whitelistApps: contract.whitelistApps,
    gamingWeeklyLimitMinutes: contract.gamingWeeklyLimitMinutes,
    blockShortVideo: contract.blockShortVideo,
    notificationBlockWindows: contract.notificationBlockWindows,
    deepWorkBlocks: contract.deepWorkBlocks,
    customLockWindows: contract.customLockWindows,
    strictness: contract.strictness,
    emergencyContacts: contract.emergencyContacts,
    timezoneId: contract.timezoneId,
    timezoneOffsetMinutes: contract.timezoneOffsetMinutes,
    latitude: contract.latitude,
    longitude: contract.longitude,
    anchorOffsetsMinutes: contract.anchorOffsetsMinutes,
    seasonalObservance: contract.seasonalObservance,
    islamicMethod: contract.islamicMethod,
    asrShadowFactor: contract.asrShadowFactor,
    version: contract.version,
  );
}

/// One window in native-projection shape.
///
/// Native windows use the same convention as Dart [BlockWindow]:
/// `startMinute == endMinute` means the full day, end is exclusive, and
/// end 1440 is written as 0 (overnight wrap to midnight).
Map<String, Object?> _nativeWindow(BlockWindow window) {
  return <String, Object?>{
    'startMinute': window.startMinute,
    'endMinute': window.endMinute == minutesPerDay ? 0 : window.endMinute,
    'label': window.label,
  };
}

/// Backend anchor-window durations by anchor id (minutes), mirroring
/// the server registry (Fajr runs to sunrise, handled separately).
/// FA-07: the native lock is the backend window, not a flat 15 min.
const Map<String, int> anchorWindowMinutes = <String, int>{
  'dhuhr': 60,
  'jumuah': 90,
  'asr': 60,
  'maghrib': 45,
  'isha': 60,
  'suhoor': 30,
  'iftar': 45,
};

/// Cap for anchor locks below strictness 4; strictness 4+ locks the
/// full backend window (max [anchorWindowMinutes] value / Fajr span).
const int anchorLockCapMinutes = 45;

/// Lock duration for [anchor] under [contract] on [schedule].
int anchorLockDuration(
  DisciplineContract contract,
  AnchorSchedule schedule,
  Anchor anchor,
) {
  final int backendWindow;
  if (anchor.id == 'fajr') {
    final int span = normaliseMinute(
      schedule.sunriseMinute - anchor.minuteOfDay,
    );
    backendWindow = span == 0 ? 60 : span;
  } else {
    backendWindow = anchorWindowMinutes[anchor.id] ?? 30;
  }
  final int engineWindow = anchor.windowDurationMinutes;
  if (engineWindow > 0) {
    if (contract.fullAnchorLock) {
      return engineWindow > 120 ? 120 : engineWindow;
    }
    return engineWindow > anchorLockCapMinutes
        ? anchorLockCapMinutes
        : engineWindow;
  }
  if (contract.fullAnchorLock) {
    return backendWindow > 120 ? 120 : backendWindow;
  }
  return backendWindow > anchorLockCapMinutes
      ? anchorLockCapMinutes
      : backendWindow;
}

/// Today's locked windows for the native projection: required anchors
/// (kind `anchor`, backend window per FA-07) plus placed deep-work
/// blocks (kind `deep_work`), all derived from the one anchor engine.
List<Map<String, Object?>> lockedWindowsFor(
  DisciplineContract contract,
  DateTime contractLocalDate,
) {
  final AnchorSchedule schedule = scheduleFor(contract, contractLocalDate);
  return <Map<String, Object?>>[
    for (final Anchor anchor in schedule.anchors)
      if (anchor.isRequired)
        <String, Object?>{
          'startMinute': anchor.minuteOfDay,
          'endMinute': normaliseMinute(
            anchor.minuteOfDay + anchorLockDuration(contract, schedule, anchor),
          ),
          'label': anchor.name,
          'kind': 'anchor',
        },
    for (final PlacedDeepWork block in generateAnchoredDeepWork(
      contract,
      contractLocalDate,
    ))
      <String, Object?>{
        'startMinute': block.startMinute,
        'endMinute': block.endMinute,
        'label': block.label,
        'kind': 'deep_work',
      },
    // My lock time last: prayer/deep-work win overlap in native
    // first-match, so key rules stay prayer-first.
    for (final BlockWindow window in contract.customLockWindows)
      <String, Object?>{
        'startMinute': window.startMinute,
        'endMinute': window.endMinute == minutesPerDay ? 0 : window.endMinute,
        'label': window.label.isEmpty ? 'My lock time' : window.label,
        'kind': 'custom_lock',
      },
  ];
}

/// The native enforcement projection v2 of [contract] — the exact JSON
/// the Android blocker (`Policy.kt`) and the iOS extensions parse.
///
/// Semantics, matching the backend's canonical rules:
/// * Blocked apps are blocked **all day** (backend `APP_BLOCK` rows have
///   no window; an all-day block can never gain one).
/// * `lockedWindows` carries today's anchor + deep-work windows so the
///   native layer can shield during prayer/deep-work even for apps that
///   are not on the blocklist. The app re-syncs on every launch/resume,
///   so windows never go stale by more than a day.
/// * `gamingPackages` is the contract's gaming-app set; the daily and
///   weekly caps apply to their combined foreground usage.
/// * `blockShortVideo` tells native to intercept Reels/Shorts surfaces
///   inside hybrid apps that are not fully blocked.
/// * `emergencyContacts` are `{name, phone}` objects; the native safety
///   whitelist (dialer, emergency, alarms, default SMS for OTPs) is
///   fixed in the native layer and always wins.
/// * `contractDay` / `anchorName` are shield display state;
///   `contractEndEpochMs` lets native stop enforcing after day 90 even
///   if the app is never opened again.
Map<String, Object?> nativePolicyProjection(
  DisciplineContract contract, {
  required bool signed,
  DateTime? nowUtc,
  Map<String, Object?>? serverTimeAnchor,
  int customLockEndEpochMs = 0,
  int studyModeEndEpochMs = 0,
  int keysUsed = 0,
  List<int> keyUseEpochsMs = const <int>[],
  int keyUnlockUntilEpochMs = 0,
}) {
  final DateTime utc = (nowUtc ?? DateTime.now().toUtc()).toUtc();
  final DateTime contractLocal = utc.add(
    Duration(minutes: contract.timezoneOffsetMinutes),
  );
  final int? day = contract.dayNumberOn(contractLocal);
  final int contractDay =
      day ??
      (contractLocal.isBefore(contract.startDate) ? 0 : contractLengthDays);
  String anchorName = '';
  List<Map<String, Object?>> lockedWindows = const <Map<String, Object?>>[];
  if (day != null) {
    final AnchorSchedule schedule = scheduleFor(contract, contractLocal);
    final int minuteOfDay = contractLocal.hour * 60 + contractLocal.minute;
    anchorName = schedule.nextAfter(minuteOfDay)?.name ?? '';
    lockedWindows = lockedWindowsFor(contract, contractLocal);
  }
  final List<String> sortedApps =
      contract.blockedApps.where((String p) => !isProtectedPackage(p)).toList()
        ..sort();
  final List<String> sortedGamingApps =
      contract.gamingApps.where((String p) => !isProtectedPackage(p)).toList()
        ..sort();
  return <String, Object?>{
    'projectionVersion': 2,
    'version': contract.version,
    'signed': signed,
    'contractId': contract.id,
    'contractDay': contractDay,
    'anchorName': anchorName,
    'timezoneId': contract.timezoneId,
    // FA-01: local-midnight boundaries in the locked timezone,
    // expressed as UTC epoch — never UTC midnight of the stored date.
    'contractStartEpochMs': contract.contractStartEpochMs,
    'contractEndEpochMs': contract.contractEndEpochMs,
    // OS-01/FA-02: verified server epoch + monotonic pairing. Null
    // until the first attestation; native fails closed on its last
    // anchor instead of trusting the wall clock.
    'serverTimeAnchor': serverTimeAnchor,
    'strictness': contract.strictness,
    'blockedPackages': sortedApps,
    'gamingPackages': sortedGamingApps,
    'gamingDailyLimitMinutes': contract.gamingLimitMinutes,
    'gamingWeeklyLimitMinutes': contract.gamingWeeklyLimitMinutes,
    'blockShortVideo': contract.effectiveBlockShortVideo,
    'scrollPlan': contract.strictness >= 5
        ? 'blockAll'
        : contract.scrollPlan.name,
    'blockedWebsites': contract.blockedWebsites.toList()..sort(),
    'unlockTask': contract.unlockTask.name,
    'delaySeconds': contract.delaySeconds,
    'reelsDailyLimit': contract.reelsDailyLimit,
    'socialDailyLimitMinutes': contract.socialDailyLimitMinutes,
    'whitelistPackages':
        contract.whitelistApps
            .where((String p) => !isProtectedPackage(p))
            .toList()
          ..sort(),
    'emergencyContacts': <Map<String, Object?>>[
      for (int i = 0; i < contract.emergencyContacts.length; i++)
        <String, Object?>{
          'name': 'Emergency contact ${i + 1}',
          'phone': contract.emergencyContacts[i],
        },
    ],
    'blockWindows': sortedApps.isEmpty
        ? const <Map<String, Object?>>[]
        : <Map<String, Object?>>[
            <String, Object?>{
              'startMinute': 0,
              'endMinute': 0,
              'label': 'All day',
            },
          ],
    'notificationBlockWindows': contract.allDayNotificationBlock
        ? const <Map<String, Object?>>[
            <String, Object?>{
              'startMinute': 0,
              'endMinute': 0,
              'label': 'All day (strictness 5)',
            },
          ]
        : <Map<String, Object?>>[
            for (final BlockWindow window in contract.notificationBlockWindows)
              _nativeWindow(window),
          ],
    'lockedWindows': lockedWindows,
    // Custom lock (Nur): everything except emergency calls/contacts
    // is shielded until this epoch. 0 = none. Tighten-only natively.
    'customLockEndEpochMs': customLockEndEpochMs,
    // Study mode (Nur): YouTube watch permission for one session.
    // Native still shields Shorts and feed scrolling, and locked /
    // custom-lock windows override it. 0 = no session.
    'studyModeEndEpochMs': studyModeEndEpochMs,
    // Emergency keys (Nur): 3 for the whole 90 days, no refill.
    // keysUsed only ever increases (native ratchet);
    // keyUseEpochsMs is the audit trail; keyUnlockUntilEpochMs
    // is the live key unlock, until that lock would have ended.
    'keysUsed': keysUsed,
    'keyUseEpochsMs': keyUseEpochsMs,
    'keyUnlockUntilEpochMs': keyUnlockUntilEpochMs,
    // Fixed nightly window, minutes of day in contract timezone.
    'nightLockStartMinute': 30,
    'nightLockEndMinute': 180,
  };
}

/// Reverse mapping for reinstall restore: rebuilds the one
/// [DisciplineContract] from the backend's active-contract payload.
///
/// Accepted shapes (the contracts API owns the wire; this is the one
/// place that knows it):
/// * `{contract: {...}, locked_rules: [...]}` or the contract object
///   itself, with `policy` / `locked_config` documents as sent at
///   signing, and/or normalised `locked_rules` rows
///   (`rule_type`, `target_identifier`, `daily_limit_minutes`,
///   `window_start_anchor`, `window_end_anchor`).
///
/// Locked rules win over the policy document when both are present —
/// they are the canonical store. Throws [FormatException] on a payload
/// that cannot produce a valid contract; callers must not guess.
DisciplineContract contractFromBackendPayload(Map<String, Object?> payload) {
  final Map<String, Object?> contract = _asMap(payload['contract']) ?? payload;
  final Map<String, Object?> policy =
      _asMap(contract['policy']) ?? _asMap(payload['policy']) ?? const {};
  final Map<String, Object?> lockedConfig =
      _asMap(contract['locked_config']) ??
      _asMap(payload['locked_config']) ??
      const {};
  final List<Map<String, Object?>> rules = <Map<String, Object?>>[
    for (final Object? raw in _asList(payload['locked_rules']))
      if (_asMap(raw) != null) _asMap(raw)!,
    for (final Object? raw in _asList(contract['locked_rules']))
      if (_asMap(raw) != null) _asMap(raw)!,
  ];

  final Set<String> blockedApps = <String>{
    ..._stringSet(policy['blocked_apps']),
  };
  final Set<String> gamingApps = <String>{..._stringSet(policy['gaming_apps'])};
  int gamingDaily = _asInt(policy['gaming_limit_minutes']) ?? 0;
  int? gamingWeekly = _asInt(policy['gaming_weekly_limit_minutes']);
  final List<BlockWindow> notificationWindows = <BlockWindow>[];
  final List<DeepWorkBlock> deepWorkBlocks = <DeepWorkBlock>[];
  final List<BlockWindow> customLockWindows = <BlockWindow>[
    for (final Object? raw in _asList(policy['custom_lock_windows']))
      if (_asMap(raw) != null)
        BlockWindow(
          startMinute: _asInt(_asMap(raw)!['start_minute']) ?? 0,
          endMinute: _asInt(_asMap(raw)!['end_minute']) ?? 0,
          label: _asString(_asMap(raw)!['label']) ?? 'My lock time',
        ),
  ];

  for (final Object? raw in _asList(policy['notification_windows'])) {
    final Map<String, Object?>? window = _asMap(raw);
    if (window != null) {
      notificationWindows.add(
        BlockWindow(
          startMinute: _asInt(window['start_minute']) ?? 0,
          endMinute: _asInt(window['end_minute']) ?? 0,
          label: _asString(window['label']) ?? 'Notifications',
        ),
      );
    }
  }
  for (final Object? raw in _asList(policy['deep_work_blocks'])) {
    final Map<String, Object?>? block = _asMap(raw);
    if (block != null) {
      deepWorkBlocks.add(
        DeepWorkBlock(
          startMinute: _asInt(block['start_minute']) ?? 0,
          durationMinutes: _asInt(block['daily_limit_minutes']) ?? 60,
          label: _asString(block['label']) ?? 'Deep work',
        ),
      );
    }
  }

  // Canonical locked_rules override/extend the policy document.
  for (final Map<String, Object?> rule in rules) {
    final String type = (_asString(rule['rule_type']) ?? '').toUpperCase();
    final String target = _asString(rule['target_identifier']) ?? '';
    switch (type) {
      case 'APP_BLOCK':
        if (target.isNotEmpty) {
          blockedApps.add(target);
        }
      case 'GAMING_CAP':
        if (target.isNotEmpty && target != 'gaming:all') {
          gamingApps.add(target);
        }
        final int? cap = _asInt(rule['daily_limit_minutes']);
        if (cap != null) {
          gamingDaily = cap;
        }
        gamingWeekly ??= _asInt(rule['weekly_limit_minutes']);
      case 'NOTIF_BLOCK':
        final int? start = _anchorRefMinute(rule['window_start_anchor']);
        final int? end = _anchorRefMinute(rule['window_end_anchor']);
        if (start != null && end != null) {
          final BlockWindow window = BlockWindow(
            startMinute: start,
            endMinute: end,
            label: 'Notifications',
          );
          if (!notificationWindows.contains(window)) {
            notificationWindows.add(window);
          }
        }
      case 'DEEP_WORK':
        final int? start = _anchorRefMinute(rule['window_start_anchor']);
        final int? duration = _asInt(rule['daily_limit_minutes']);
        if (start != null && duration != null && duration > 0) {
          final DeepWorkBlock block = DeepWorkBlock(
            startMinute: start,
            durationMinutes: duration,
            label: target.isEmpty ? 'Deep work' : target,
          );
          if (!deepWorkBlocks.contains(block)) {
            deepWorkBlocks.add(block);
          }
        }
      default:
        break;
    }
  }

  final List<String> contacts = <String>[
    for (final Object? raw in _asList(lockedConfig['emergency_contacts']))
      if (_asMap(raw) != null)
        _asString(_asMap(raw)!['phone']) ?? ''
      else if (raw is String)
        raw,
  ].where((String phone) => phone.isNotEmpty).toList();

  final int timezoneOffsetMinutes =
      _asInt(contract['timezone_offset_minutes']) ??
      _asInt(lockedConfig['timezone_offset_minutes']) ??
      0;
  final String startRaw =
      _asString(contract['start_date_utc']) ??
      _asString(contract['start_date']) ??
      _asString(contract['starts_on']) ??
      '';
  final DateTime? startInstant = DateTime.tryParse(startRaw);
  if (startInstant == null) {
    throw FormatException('Restore payload has no contract start: $payload');
  }
  // FA-01: backend start_date_utc is contract-local midnight in UTC.
  // Convert back to the contract-local calendar date — taking UTC
  // fields shifted the restored contract a day early east of UTC.
  final DateTime startDate = contractLocalDate(
    startInstant,
    timezoneOffsetMinutes,
  );

  return DisciplineContract(
    id: _asString(contract['id']) ?? '',
    faithMode: _faithModeFromBackend(
      _asString(contract['faith_mode']) ?? 'universal',
    ),
    goal: _asString(contract['goal']) ?? 'Restored contract',
    startDate: startDate,
    blockedApps: blockedApps,
    gamingLimitMinutes: gamingDaily,
    gamingApps: gamingApps,
    whitelistApps: <String>{
      ..._asList(policy['whitelist_apps']).map(_asString).whereType<String>(),
      ..._asList(lockedConfig['whitelist_apps'])
          .map(_asString)
          .whereType<String>(),
    },
    gamingWeeklyLimitMinutes: gamingWeekly,
    blockShortVideo: policy['block_short_video'] == true,
    scrollPlan: ScrollPlan.fromWireName(_asString(policy['scroll_plan'])),
    blockedWebsites: _stringSet(policy['blocked_websites']),
    unlockTask: UnlockTask.fromWireName(_asString(policy['unlock_task'])),
    delaySeconds: delaySecondOptions.contains(_asInt(policy['delay_seconds']))
        ? _asInt(policy['delay_seconds'])!
        : 0,
    reelsDailyLimit: _asInt(policy['reels_daily_limit']) ?? 0,
    socialDailyLimitMinutes:
        _asInt(policy['social_daily_limit_minutes']) ?? 0,
    notificationBlockWindows: notificationWindows,
    deepWorkBlocks: deepWorkBlocks,
    customLockWindows: customLockWindows,
    strictness:
        _asInt(policy['strictness']) ?? _asInt(contract['strictness']) ?? 3,
    emergencyContacts: contacts.take(2).toList(),
    timezoneId:
        _asString(contract['timezone']) ??
        _asString(contract['timezone_id']) ??
        'UTC',
    timezoneOffsetMinutes: timezoneOffsetMinutes,
    latitude:
        _asDouble(contract['lat']) ?? _asDouble(contract['latitude']) ?? 0,
    longitude:
        _asDouble(contract['lng']) ?? _asDouble(contract['longitude']) ?? 0,
    anchorOffsetsMinutes: _intMap(lockedConfig['anchor_offsets']),
    // FA-04: restore seasonal for every faith. Backend canonical
    // config carries fasting (Islam/Hindu/Christian) + digital_fast
    // (Buddhist); seasonal_observance/ramadan/lent accepted too so a
    // payload in any of those shapes round-trips.
    seasonalObservance:
        lockedConfig['seasonal_observance'] == true ||
        lockedConfig['fasting'] == true ||
        lockedConfig['digital_fast'] == true ||
        lockedConfig['ramadan'] == true ||
        lockedConfig['lent'] == true,
    islamicMethod: IslamicCalculationMethod.fromWireName(
      _asString(lockedConfig['islam_method']) ?? 'mwl',
    ),
    asrShadowFactor: _asInt(lockedConfig['asr_factor']) ?? 1,
    version: _asInt(contract['version']) ?? 1,
  );
}

FaithMode _faithModeFromBackend(String value) {
  switch (value.toLowerCase()) {
    case 'islam':
      return FaithMode.islam;
    case 'hinduism':
    case 'hindu':
      return FaithMode.hindu;
    case 'christianity':
    case 'christian':
      return FaithMode.christian;
    default:
      return FaithMode.buddhistUniversal;
  }
}

/// Parses a backend anchor ref (`minute:1320`, `fajr+45`) to a minute.
/// Only `minute:` refs are clock windows; named anchors return null.
int? _anchorRefMinute(Object? value) {
  if (value is num) {
    return normaliseMinute(value.toInt());
  }
  if (value is String && value.startsWith('minute:')) {
    final int? minute = int.tryParse(value.substring('minute:'.length));
    return minute == null ? null : normaliseMinute(minute);
  }
  return null;
}

Map<String, Object?>? _asMap(Object? value) {
  if (value is Map<String, Object?>) {
    return value;
  }
  if (value is Map<Object?, Object?>) {
    return value.map(
      (Object? key, Object? item) => MapEntry<String, Object?>('$key', item),
    );
  }
  return null;
}

List<Object?> _asList(Object? value) {
  return value is List<Object?> ? value : const <Object?>[];
}

String? _asString(Object? value) => value is String ? value : null;

int? _asInt(Object? value) {
  if (value is int) {
    return value;
  }
  if (value is double && value == value.truncateToDouble()) {
    return value.toInt();
  }
  return null;
}

double? _asDouble(Object? value) {
  return value is num ? value.toDouble() : null;
}

Set<String> _stringSet(Object? value) {
  return <String>{
    for (final Object? item in _asList(value))
      if (item is String && item.trim().isNotEmpty) item.trim().toLowerCase(),
  };
}

Map<String, int> _intMap(Object? value) {
  final Map<String, Object?>? map = _asMap(value);
  if (map == null) {
    return const <String, int>{};
  }
  return <String, int>{
    for (final MapEntry<String, Object?> entry in map.entries)
      if (_asInt(entry.value) != null) entry.key: _asInt(entry.value)!,
  };
}
