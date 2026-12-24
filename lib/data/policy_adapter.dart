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
import '../domain/time_guard.dart';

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
  final List<String> sortedApps = contract.blockedApps.toList()..sort();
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
    'strictness': contract.strictness,
    'gaming_limit_minutes': contract.gamingLimitMinutes,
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
    'islam_method': contract.islamicMethod.name,
    'asr_factor': contract.asrShadowFactor,
    'fasting':
        contract.faithMode == FaithMode.hindu && contract.seasonalObservance,
    'digital_fast': contract.faithMode == FaithMode.buddhistUniversal &&
        contract.seasonalObservance,
  };
}

/// Request body for `POST /functions/v1/contracts/sign`.
Map<String, Object?> signContractRequestBody(DisciplineContract contract) {
  return <String, Object?>{
    'faith_mode': backendFaithMode(contract.faithMode),
    'goal': contract.goal,
    'timezone': contract.timezoneId,
    'lat': contract.latitude,
    'lng': contract.longitude,
    'policy': backendPolicy(contract),
    'locked_config': backendLockedConfig(contract),
  };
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
    'reason': 'clock_drift',
    'client_drift_seconds': attempt.drift.inSeconds,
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
    notificationBlockWindows: contract.notificationBlockWindows,
    deepWorkBlocks: contract.deepWorkBlocks,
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
    'endMinute':
        window.endMinute == minutesPerDay ? 0 : window.endMinute,
    'label': window.label,
  };
}

/// The native enforcement projection of [contract] — the exact JSON the
/// Android blocker (`Policy.kt`) and the iOS extensions parse.
///
/// Semantics, matching the backend's canonical rules:
/// * Blocked apps are blocked **all day** (backend `APP_BLOCK` rows have
///   no window; an all-day block can never gain one). The projection
///   therefore carries one full-day block window when any app is blocked.
/// * Notification windows are the contract's windows, verbatim.
/// * The gaming cap is a global daily minute limit. The contract has no
///   per-package gaming list, so `gamingPackages` is empty and the cap is
///   reported/accounted server-side; native per-package gaming
///   enforcement activates only if a gaming package list is ever added to
///   the one contract model (documented in `docs/architecture.md`).
/// * `whitelistPackages` is empty: emergency contacts are phone numbers,
///   not packages. The native safety whitelist (dialer, emergency, alarms,
///   default SMS for OTPs) is fixed in the native layer and always wins.
/// * `contractDay` / `anchorName` are display state for the shield,
///   computed at sync time from the one anchor engine; the app re-syncs
///   on every launch so they never go stale by more than a day.
/// * `contractEndEpochMs` lets the native layer stop enforcing after
///   day 90 even if the app is never opened again.
Map<String, Object?> nativePolicyProjection(
  DisciplineContract contract, {
  required bool signed,
  DateTime? nowUtc,
}) {
  final DateTime utc = (nowUtc ?? DateTime.now().toUtc()).toUtc();
  final DateTime contractLocal =
      utc.add(Duration(minutes: contract.timezoneOffsetMinutes));
  final int? day = contract.dayNumberOn(contractLocal);
  final int contractDay = day ?? (contractLocal.isBefore(contract.startDate)
      ? 0
      : contractLengthDays);
  String anchorName = '';
  if (day != null) {
    final AnchorSchedule schedule = scheduleFor(contract, contractLocal);
    final int minuteOfDay = contractLocal.hour * 60 + contractLocal.minute;
    anchorName = schedule.nextAfter(minuteOfDay)?.name ?? '';
  }
  final List<String> sortedApps = contract.blockedApps.toList()..sort();
  return <String, Object?>{
    'version': contract.version,
    'signed': signed,
    'contractId': contract.id,
    'contractDay': contractDay,
    'anchorName': anchorName,
    'contractStartEpochMs': contract.startDate.millisecondsSinceEpoch,
    'contractEndEpochMs':
        contract.endDateExclusive.millisecondsSinceEpoch,
    'strictness': contract.strictness,
    'blockedPackages': sortedApps,
    'gamingPackages': const <String>[],
    'gamingDailyLimitMinutes': contract.gamingLimitMinutes,
    'whitelistPackages': const <String>[],
    'blockWindows': sortedApps.isEmpty
        ? const <Map<String, Object?>>[]
        : <Map<String, Object?>>[
            <String, Object?>{
              'startMinute': 0,
              'endMinute': 0,
              'label': 'All day',
            },
          ],
    'notificationBlockWindows': <Map<String, Object?>>[
      for (final BlockWindow window in contract.notificationBlockWindows)
        _nativeWindow(window),
    ],
  };
}
