/// Shared contract factory for tests — one place, like the app itself.
library;

import 'package:military_proton/domain/contract.dart';

/// Builds a valid signed contract with overridable fields.
///
/// Note: identity fields (faith, goal, dates, timezone, location,
/// offsets, deep work, contacts, calculation method) can be overridden
/// here precisely so ratchet tests can construct illegal candidates that
/// the app's own `copyWith` cannot produce.
DisciplineContract buildContract({
  String id = 'contract-1',
  FaithMode faithMode = FaithMode.islam,
  String goal = 'Pray on time and study daily',
  DateTime? startDate,
  Set<String> blockedApps = const <String>{'com.example.game'},
  int gamingLimitMinutes = 30,
  Set<String> gamingApps = const <String>{'com.example.racer'},
  Set<String> whitelistApps = const <String>{},
  int? gamingWeeklyLimitMinutes,
  bool blockShortVideo = false,
  int delaySeconds = 0,
  List<BlockWindow>? notificationBlockWindows,
  List<DeepWorkBlock>? deepWorkBlocks,
  List<BlockWindow> customLockWindows = const <BlockWindow>[],
  int strictness = 3,
  List<String> emergencyContacts = const <String>['+8801000000000'],
  String timezoneId = 'Asia/Dhaka',
  int timezoneOffsetMinutes = 360,
  double latitude = 23.8103,
  double longitude = 90.4125,
  Map<String, int> anchorOffsetsMinutes = const <String, int>{},
  bool seasonalObservance = false,
  IslamicCalculationMethod islamicMethod = IslamicCalculationMethod.mwl,
  int asrShadowFactor = 1,
  int version = 1,
}) {
  return DisciplineContract(
    id: id,
    faithMode: faithMode,
    goal: goal,
    startDate: startDate ?? DateTime.utc(2026, 12, 24),
    blockedApps: blockedApps,
    gamingLimitMinutes: gamingLimitMinutes,
    gamingApps: gamingApps,
    whitelistApps: whitelistApps,
    gamingWeeklyLimitMinutes: gamingWeeklyLimitMinutes,
    blockShortVideo: blockShortVideo,
    delaySeconds: delaySeconds,
    notificationBlockWindows:
        notificationBlockWindows ??
        <BlockWindow>[
          BlockWindow(startMinute: 22 * 60, endMinute: 6 * 60, label: 'Night'),
        ],
    deepWorkBlocks:
        deepWorkBlocks ??
        <DeepWorkBlock>[
          DeepWorkBlock(startMinute: 9 * 60, durationMinutes: 90),
        ],
    customLockWindows: customLockWindows,
    strictness: strictness,
    emergencyContacts: emergencyContacts,
    timezoneId: timezoneId,
    timezoneOffsetMinutes: timezoneOffsetMinutes,
    latitude: latitude,
    longitude: longitude,
    anchorOffsetsMinutes: anchorOffsetsMinutes,
    seasonalObservance: seasonalObservance,
    islamicMethod: islamicMethod,
    asrShadowFactor: asrShadowFactor,
    version: version,
  );
}
