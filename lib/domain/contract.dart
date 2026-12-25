/// Immutable domain models for the Military Proton discipline contract.
///
/// A [DisciplineContract] is the signed, binding rule set for one 90-day
/// period. Instances are deeply immutable: every collection is copied into
/// an unmodifiable view at construction time, and the only way to derive a
/// new contract is [DisciplineContract.copyWith], whose output must still
/// pass `validateTightening` (see `ratchet.dart`) before it may replace the
/// signed contract anywhere — client, native policy store, or backend.
library;

/// The faith / spiritual mode selected at onboarding.
///
/// The mode selects which anchor engine generates the daily schedule
/// (see `anchors.dart`). It is locked for the whole contract period.
enum FaithMode {
  islam,
  hindu,
  christian,
  buddhistUniversal;

  /// Human-readable label for UI surfaces.
  String get label {
    switch (this) {
      case FaithMode.islam:
        return 'Islam';
      case FaithMode.hindu:
        return 'Hinduism';
      case FaithMode.christian:
        return 'Christianity';
      case FaithMode.buddhistUniversal:
        return 'Buddhism / Universal';
    }
  }

  /// Label for the seasonal observance toggle of this mode.
  String get seasonalLabel {
    switch (this) {
      case FaithMode.islam:
        return 'Ramadan mode (Suhoor / Iftar anchors)';
      case FaithMode.hindu:
        return 'Fasting mode';
      case FaithMode.christian:
        return 'Lent mode';
      case FaithMode.buddhistUniversal:
        return 'Digital fast (sunset to sunrise)';
    }
  }

  /// Parses the stable wire name produced by [Enum.name].
  static FaithMode fromWireName(String name) {
    for (final FaithMode mode in FaithMode.values) {
      if (mode.name == name) {
        return mode;
      }
    }
    throw FormatException('Unknown faith mode: $name');
  }
}

/// Islamic prayer-time calculation method, chosen at onboarding and
/// locked at signing. Angles are solar depression degrees below horizon.
enum IslamicCalculationMethod {
  /// Muslim World League: Fajr 18°, Isha 17°.
  mwl(fajrAngleDegrees: 18, ishaAngleDegrees: 17, label: 'MWL (18°/17°)'),

  /// University of Islamic Sciences, Karachi: Fajr 18°, Isha 18°.
  karachi(
    fajrAngleDegrees: 18,
    ishaAngleDegrees: 18,
    label: 'Karachi (18°/18°)',
  );

  const IslamicCalculationMethod({
    required this.fajrAngleDegrees,
    required this.ishaAngleDegrees,
    required this.label,
  });

  /// Fajr solar depression angle.
  final double fajrAngleDegrees;

  /// Isha solar depression angle.
  final double ishaAngleDegrees;

  /// Display label, defined once here and rendered everywhere.
  final String label;

  /// Parses the stable wire name produced by [Enum.name].
  static IslamicCalculationMethod fromWireName(String name) {
    for (final IslamicCalculationMethod method
        in IslamicCalculationMethod.values) {
      if (method.name == name) {
        return method;
      }
    }
    throw FormatException('Unknown Islamic calculation method: $name');
  }
}

/// Minutes in a day; the modulus for all minute-of-day arithmetic.
const int minutesPerDay = 1440;

/// Length of one contract period, in days.
const int contractLengthDays = 90;

/// Normalises [minute] into the range `0..1439`.
int normaliseMinute(int minute) {
  final int result = minute % minutesPerDay;
  return result < 0 ? result + minutesPerDay : result;
}

/// A daily time window expressed in minutes of day.
///
/// [startMinute] is in `0..1439`. [endMinute] is in `0..1440` and is
/// exclusive. A window whose end is earlier than its start wraps past
/// midnight (an overnight window, e.g. 22:00–06:00). A window whose start
/// equals its end covers the full 24 hours.
class BlockWindow {
  /// Creates a window, validating the minute ranges.
  BlockWindow({
    required this.startMinute,
    required this.endMinute,
    this.label = '',
  }) {
    if (startMinute < 0 || startMinute >= minutesPerDay) {
      throw ArgumentError.value(
        startMinute,
        'startMinute',
        'must be in 0..1439',
      );
    }
    if (endMinute < 0 || endMinute > minutesPerDay) {
      throw ArgumentError.value(endMinute, 'endMinute', 'must be in 0..1440');
    }
  }

  /// Decodes a window previously encoded with [toJson].
  factory BlockWindow.fromJson(Map<String, Object?> json) {
    return BlockWindow(
      startMinute: _requireInt(json, 'startMinute'),
      endMinute: _requireInt(json, 'endMinute'),
      label: _optionalString(json, 'label') ?? '',
    );
  }

  /// Inclusive start, minutes after midnight, `0..1439`.
  final int startMinute;

  /// Exclusive end, minutes after midnight, `0..1440`.
  ///
  /// Values earlier than [startMinute] mean the window wraps past midnight.
  final int endMinute;

  /// Optional human-readable label, e.g. "Night silence".
  final String label;

  /// True when the window wraps past midnight.
  bool get isOvernight => endMinute < startMinute;

  /// True when the window covers the entire day.
  bool get isFullDay => startMinute == endMinute;

  /// Length of the window in minutes, `1..1440`.
  int get durationMinutes {
    if (isFullDay) {
      return minutesPerDay;
    }
    if (isOvernight) {
      return (minutesPerDay - startMinute) + endMinute;
    }
    return endMinute - startMinute;
  }

  /// The window as one or two non-wrapping `[start, end)` segments inside
  /// a single day. Overnight windows split at midnight; a full-day window
  /// is the single segment `[0, 1440)`.
  List<(int, int)> get segments {
    if (isFullDay) {
      return const <(int, int)>[(0, minutesPerDay)];
    }
    if (isOvernight) {
      return <(int, int)>[
        (startMinute, minutesPerDay),
        if (endMinute > 0) (0, endMinute),
      ];
    }
    return <(int, int)>[(startMinute, endMinute)];
  }

  /// Whether [minuteOfDay] (any integer; normalised internally) falls
  /// inside this window.
  bool containsMinute(int minuteOfDay) {
    final int minute = normaliseMinute(minuteOfDay);
    for (final (int start, int end) in segments) {
      if (minute >= start && minute < end) {
        return true;
      }
    }
    return false;
  }

  /// Whether every minute of [other] is covered by this window.
  ///
  /// This is the containment check the ratchet relies on: an extended
  /// window must contain the window it replaces, including across the
  /// midnight boundary.
  bool containsWindow(BlockWindow other) {
    for (final (int otherStart, int otherEnd) in other.segments) {
      bool covered = false;
      for (final (int start, int end) in segments) {
        if (otherStart >= start && otherEnd <= end) {
          covered = true;
          break;
        }
      }
      if (!covered) {
        return false;
      }
    }
    return true;
  }

  /// Whether this window shares at least one minute with [other].
  bool overlaps(BlockWindow other) {
    for (final (int start, int end) in segments) {
      for (final (int otherStart, int otherEnd) in other.segments) {
        if (start < otherEnd && otherStart < end) {
          return true;
        }
      }
    }
    return false;
  }

  /// Encodes this window as JSON-compatible values.
  Map<String, Object?> toJson() {
    return <String, Object?>{
      'startMinute': startMinute,
      'endMinute': endMinute,
      'label': label,
    };
  }

  @override
  bool operator ==(Object other) {
    return other is BlockWindow &&
        other.startMinute == startMinute &&
        other.endMinute == endMinute &&
        other.label == label;
  }

  @override
  int get hashCode => Object.hash(startMinute, endMinute, label);

  @override
  String toString() {
    return 'BlockWindow(${formatMinute(startMinute)}-'
        '${formatMinute(endMinute)}'
        '${label.isEmpty ? '' : ' "$label"'})';
  }
}

/// A locked daily deep-work block.
///
/// Deep-work blocks are part of the signed contract and can never be moved,
/// shortened, or removed during the contract period; the ratchet rejects
/// any candidate contract whose deep-work list differs from the signed one.
class DeepWorkBlock {
  /// Creates a deep-work block starting at [startMinute] and lasting
  /// [durationMinutes] (1..720). The block may run past midnight.
  DeepWorkBlock({
    required this.startMinute,
    required this.durationMinutes,
    this.label = 'Deep work',
  }) {
    if (startMinute < 0 || startMinute >= minutesPerDay) {
      throw ArgumentError.value(
        startMinute,
        'startMinute',
        'must be in 0..1439',
      );
    }
    if (durationMinutes < 1 || durationMinutes > 720) {
      throw ArgumentError.value(
        durationMinutes,
        'durationMinutes',
        'must be in 1..720',
      );
    }
  }

  /// Decodes a block previously encoded with [toJson].
  factory DeepWorkBlock.fromJson(Map<String, Object?> json) {
    return DeepWorkBlock(
      startMinute: _requireInt(json, 'startMinute'),
      durationMinutes: _requireInt(json, 'durationMinutes'),
      label: _optionalString(json, 'label') ?? 'Deep work',
    );
  }

  /// Inclusive start, minutes after midnight, `0..1439`.
  final int startMinute;

  /// Length of the block in minutes, `1..720`.
  final int durationMinutes;

  /// Human-readable label, e.g. "Deep work — writing".
  final String label;

  /// Exclusive end as a minute of day (wraps past midnight).
  int get endMinute => normaliseMinute(startMinute + durationMinutes);

  /// This block expressed as a [BlockWindow] (possibly overnight).
  BlockWindow get asWindow {
    final int rawEnd = startMinute + durationMinutes;
    return BlockWindow(
      startMinute: startMinute,
      endMinute: rawEnd == minutesPerDay
          ? minutesPerDay
          : rawEnd % minutesPerDay,
      label: label,
    );
  }

  /// Whether [minuteOfDay] falls inside this block.
  bool containsMinute(int minuteOfDay) => asWindow.containsMinute(minuteOfDay);

  /// Encodes this block as JSON-compatible values.
  Map<String, Object?> toJson() {
    return <String, Object?>{
      'startMinute': startMinute,
      'durationMinutes': durationMinutes,
      'label': label,
    };
  }

  @override
  bool operator ==(Object other) {
    return other is DeepWorkBlock &&
        other.startMinute == startMinute &&
        other.durationMinutes == durationMinutes &&
        other.label == label;
  }

  @override
  int get hashCode => Object.hash(startMinute, durationMinutes, label);

  @override
  String toString() {
    return 'DeepWorkBlock(${formatMinute(startMinute)} +${durationMinutes}m '
        '"$label")';
  }
}

/// Single source of truth for strictness labels (1..5), rendered by
/// onboarding, the contract screen, and anywhere else strictness appears.
String strictnessLabel(int strictness) {
  switch (strictness) {
    case 1:
      return 'Light';
    case 2:
      return 'Steady';
    case 3:
      return 'Strict';
    case 4:
      return 'Hard';
    case 5:
      return 'Military';
    default:
      throw ArgumentError.value(strictness, 'strictness', 'must be in 1..5');
  }
}

/// Single source of truth for rendering a [BlockWindow] as text,
/// e.g. `Night: 10:00 PM – 6:00 AM (8h)`.
String blockWindowLabel(BlockWindow window) {
  final String duration = formatDurationMinutes(window.durationMinutes);
  final String range =
      '${formatMinute12(window.startMinute)} – '
      '${formatMinute12(window.endMinute)}';
  return window.label.isEmpty
      ? '$range ($duration)'
      : '${window.label}: $range ($duration)';
}

/// Formats a minute-of-day as `HH:MM` (24-hour).
String formatMinute(int minuteOfDay) {
  final int minute = normaliseMinute(minuteOfDay);
  final String hours = (minute ~/ 60).toString().padLeft(2, '0');
  final String minutes = (minute % 60).toString().padLeft(2, '0');
  return '$hours:$minutes';
}

/// Contract-local calendar date (UTC date-only value) containing the
/// UTC instant [utcInstant] under a fixed [timezoneOffsetMinutes].
///
/// This is the one conversion used at signing, restore, and day
/// rollover, so a backend `start_date_utc` (local midnight expressed
/// in UTC) maps back to the same local date it was derived from —
/// Dhaka +6: Dec 23 18:00Z is Dec 24 local, not Dec 23 (FA-01).
DateTime contractLocalDate(DateTime utcInstant, int timezoneOffsetMinutes) {
  final DateTime shifted = utcInstant.toUtc().add(
    Duration(minutes: timezoneOffsetMinutes),
  );
  return DateTime.utc(shifted.year, shifted.month, shifted.day);
}

/// Scroll plan (Nur, layout idea from reference screenshots):
/// how Reels/Shorts/feed scrolling is handled. Rank only rises
/// after signing (tighten-only): curious -> oneReel -> blockAll.
enum ScrollPlan {
  curious,
  oneReel,
  blockAll;

  String get label => switch (this) {
    ScrollPlan.curious => 'Curious',
    ScrollPlan.oneReel => 'One Reel',
    ScrollPlan.blockAll => 'Block All',
  };
  String get description => switch (this) {
    ScrollPlan.curious =>
      'Watch reels for 5 minutes, then blocked for 5 minutes.',
    ScrollPlan.oneReel => 'One reel, then scrolling is blocked.',
    ScrollPlan.blockAll =>
      'Kill the loop before it starts. Scrolling is blocked.',
  };
  int get rank => index;
  static ScrollPlan fromWireName(String? name) => ScrollPlan.values.firstWhere(
    (ScrollPlan p) => p.name == name,
    orElse: () => ScrollPlan.blockAll,
  );
}

/// Unlock task before an emergency key can be spent (idea adapted
/// from Curbox's unlock tasks; original implementation).
/// Rank only rises after signing: none -> math -> sentence.
enum UnlockTask {
  none,
  math,
  sentence;

  String get label => switch (this) {
    UnlockTask.none => 'Type KEY only',
    UnlockTask.math => 'Math problem',
    UnlockTask.sentence => 'Type a sentence',
  };
  String get description => switch (this) {
    UnlockTask.none => 'Type KEY, then press and hold.',
    UnlockTask.math => 'Solve a math problem, then press and hold.',
    UnlockTask.sentence => 'Type a long sentence exactly, then press and hold.',
  };
  int get rank => index;
  static UnlockTask fromWireName(String? name) => UnlockTask.values.firstWhere(
    (UnlockTask t) => t.name == name,
    orElse: () => UnlockTask.none,
  );
}

/// Delay-to-open plan (idea adapted from Nudge's delay-to-open;
/// original implementation): seconds of breathing/hold on the
/// shield before a blocked app may open for one short session.
///
/// `0` is the hard block every earlier contract signed: blocked
/// apps never open. A positive value is chosen only at signing;
/// after signing it may only rise (10 -> 30 -> 60). Turning a
/// hard block (0) into a delay, or lowering the delay, would
/// weaken the contract, so the ratchet rejects both.
const List<int> delaySecondOptions = <int>[0, 10, 30, 60];

/// Short session granted after the delay countdown completes.
/// The shield returns by itself when it ends (auto-kick).
const int delaySessionMinutes = 5;

/// Human label for a delay value, one source for every surface.
String delayLabel(int delaySeconds) {
  return delaySeconds == 0
      ? 'Off, hard block'
      : '$delaySeconds seconds, then $delaySessionMinutes min';
}

/// Normalises a blocked website entry to `domain` or
/// `domain/path` (no scheme, no www, lowercase). Returns null
/// when it is not a real domain. Examples: `youtube.com/shorts`
/// blocks only Shorts; `facebook.com` blocks the whole site.
String? normalizeBlockedWebsite(String raw) {
  String value = raw.trim().toLowerCase();
  value = value.replaceFirst(RegExp('^https?://'), '');
  value = value.replaceFirst(RegExp(r'^www\.'), '');
  value = value.split('?').first.split('#').first;
  while (value.endsWith('/')) {
    value = value.substring(0, value.length - 1);
  }
  if (value.isEmpty || value.contains(' ') || value.contains('@')) {
    return null;
  }
  final String domain = value.split('/').first;
  final bool domainOk = RegExp(
    r'^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$',
  ).hasMatch(domain);
  if (!domainOk || domain.split('.').last.length < 2) return null;
  final String path = value.length > domain.length
      ? value.substring(domain.length)
      : '';
  if (path.isNotEmpty && !RegExp(r'^/[a-z0-9/_\-.~%]*$').hasMatch(path)) {
    return null;
  }
  return '$domain$path';
}

/// The signed 90-day discipline contract.
///
/// All fields are final and all collections are unmodifiable copies.
/// [version] starts at 1 when the contract is signed and increases by
/// exactly one for every accepted tightening; the backend enforces the
/// same monotonic version so a stale client cannot replay an older,
/// weaker policy.
class DisciplineContract {
  /// Creates a contract, validating every field.
  ///
  /// [startDate] is normalised to a UTC date (time-of-day discarded);
  /// day boundaries for streaks are evaluated in the contract timezone,
  /// but the stored anchor date itself is timezone-independent.
  DisciplineContract({
    required this.id,
    required this.faithMode,
    required String goal,
    required DateTime startDate,
    required Set<String> blockedApps,
    required this.gamingLimitMinutes,
    Set<String> gamingApps = const <String>{},
    Set<String> whitelistApps = const <String>{},
    int? gamingWeeklyLimitMinutes,
    this.blockShortVideo = false,
    this.scrollPlan = ScrollPlan.blockAll,
    Set<String> blockedWebsites = const <String>{},
    this.unlockTask = UnlockTask.none,
    this.delaySeconds = 0,
    int reelsDailyLimit = 0,
    int socialDailyLimitMinutes = 0,
    required List<BlockWindow> notificationBlockWindows,
    required List<DeepWorkBlock> deepWorkBlocks,
    List<BlockWindow> customLockWindows = const <BlockWindow>[],
    required this.strictness,
    required List<String> emergencyContacts,
    required this.timezoneId,
    required this.timezoneOffsetMinutes,
    required this.latitude,
    required this.longitude,
    Map<String, int> anchorOffsetsMinutes = const <String, int>{},
    this.seasonalObservance = false,
    this.islamicMethod = IslamicCalculationMethod.mwl,
    this.asrShadowFactor = 1,
    this.version = 1,
  }) : goal = goal.trim(),
       startDate = DateTime.utc(startDate.year, startDate.month, startDate.day),
       blockedApps = Set<String>.unmodifiable(
         blockedApps
             .map((String app) => app.trim().toLowerCase())
             .where((String app) => app.isNotEmpty),
       ),
       gamingApps = Set<String>.unmodifiable(
         gamingApps
             .map((String app) => app.trim().toLowerCase())
             .where((String app) => app.isNotEmpty),
       ),
       reelsDailyLimit = reelsDailyLimit < 0 ? 0 : reelsDailyLimit,
       socialDailyLimitMinutes = socialDailyLimitMinutes < 0
           ? 0
           : socialDailyLimitMinutes,
       blockedWebsites = Set<String>.unmodifiable(
         blockedWebsites.map(normalizeBlockedWebsite).whereType<String>(),
       ),
       whitelistApps = Set<String>.unmodifiable(
         whitelistApps
             .map((String app) => app.trim().toLowerCase())
             .where((String app) => app.isNotEmpty),
       ),
       gamingWeeklyLimitMinutes =
           (gamingWeeklyLimitMinutes ?? gamingLimitMinutes * 7).clamp(
             0,
             gamingLimitMinutes * 7,
           ),
       notificationBlockWindows = List<BlockWindow>.unmodifiable(
         notificationBlockWindows,
       ),
       deepWorkBlocks = List<DeepWorkBlock>.unmodifiable(deepWorkBlocks),
       customLockWindows = List<BlockWindow>.unmodifiable(customLockWindows),
       emergencyContacts = List<String>.unmodifiable(
         emergencyContacts
             .map((String contact) => contact.trim())
             .where((String contact) => contact.isNotEmpty),
       ),
       anchorOffsetsMinutes = Map<String, int>.unmodifiable(
         anchorOffsetsMinutes,
       ) {
    if (id.trim().isEmpty) {
      throw ArgumentError.value(id, 'id', 'must not be empty');
    }
    if (this.goal.isEmpty) {
      throw ArgumentError.value(goal, 'goal', 'must not be empty');
    }
    if (gamingLimitMinutes < 0 || gamingLimitMinutes > minutesPerDay) {
      throw ArgumentError.value(
        gamingLimitMinutes,
        'gamingLimitMinutes',
        'must be in 0..1440',
      );
    }
    if (this.gamingWeeklyLimitMinutes < 0 ||
        this.gamingWeeklyLimitMinutes > gamingLimitMinutes * 7) {
      throw ArgumentError.value(
        gamingWeeklyLimitMinutes,
        'gamingWeeklyLimitMinutes',
        'must be in 0..10080',
      );
    }
    if (!delaySecondOptions.contains(delaySeconds)) {
      throw ArgumentError.value(
        delaySeconds,
        'delaySeconds',
        'must be one of $delaySecondOptions',
      );
    }
    if (strictness < 1 || strictness > 5) {
      throw ArgumentError.value(strictness, 'strictness', 'must be in 1..5');
    }
    if (this.emergencyContacts.length > 2) {
      throw ArgumentError.value(
        emergencyContacts,
        'emergencyContacts',
        'at most 2 emergency contacts may be whitelisted',
      );
    }
    if (timezoneId.trim().isEmpty) {
      throw ArgumentError.value(timezoneId, 'timezoneId', 'must not be empty');
    }
    if (timezoneOffsetMinutes < -720 || timezoneOffsetMinutes > 840) {
      throw ArgumentError.value(
        timezoneOffsetMinutes,
        'timezoneOffsetMinutes',
        'must be in -720..840',
      );
    }
    if (latitude < -90 || latitude > 90) {
      throw ArgumentError.value(latitude, 'latitude', 'must be in -90..90');
    }
    if (latitude == 0 && longitude == 0) {
      throw ArgumentError(
        'coordinates (0, 0) are not a real location; '
        'detect GPS or enter your city coordinates (FA-11)',
      );
    }
    if (this.whitelistApps.intersection(this.blockedApps).isNotEmpty ||
        this.whitelistApps.intersection(this.gamingApps).isNotEmpty) {
      throw ArgumentError(
        'whitelistApps cannot overlap blocked or gaming apps',
      );
    }
    if (longitude < -180 || longitude > 180) {
      throw ArgumentError.value(longitude, 'longitude', 'must be in -180..180');
    }
    if (asrShadowFactor != 1 && asrShadowFactor != 2) {
      throw ArgumentError.value(
        asrShadowFactor,
        'asrShadowFactor',
        'must be 1 (majority) or 2 (Hanafi)',
      );
    }
    if (version < 1) {
      throw ArgumentError.value(version, 'version', 'must be >= 1');
    }
    // My lock time (Nur): user's own daily lock, every day.
    // Each window 15m..12h, total union max 12h, never full day,
    // so it can never swallow the whole day by accident.
    int customUnion = 0;
    for (int minute = 0; minute < minutesPerDay; minute++) {
      if (this.customLockWindows.any(
        (BlockWindow w) => w.containsMinute(minute),
      )) {
        customUnion++;
      }
    }
    if (customUnion > 12 * 60) {
      throw ArgumentError.value(
        customLockWindows,
        'customLockWindows',
        'my lock time max 12 hours in one day',
      );
    }
    for (final BlockWindow window in this.customLockWindows) {
      if (window.isFullDay ||
          window.durationMinutes < 15 ||
          window.durationMinutes > 12 * 60) {
        throw ArgumentError.value(
          window,
          'customLockWindows',
          'each my lock time window must be 15m to 12h',
        );
      }
    }
    for (final MapEntry<String, int> entry
        in this.anchorOffsetsMinutes.entries) {
      if (entry.value < -180 || entry.value > 180) {
        throw ArgumentError.value(
          entry.value,
          'anchorOffsetsMinutes[${entry.key}]',
          'offsets must be in -180..180 minutes',
        );
      }
    }
  }

  /// Decodes a contract previously encoded with [toJson].
  factory DisciplineContract.fromJson(Map<String, Object?> json) {
    return DisciplineContract(
      id: _requireString(json, 'id'),
      faithMode: FaithMode.fromWireName(_requireString(json, 'faithMode')),
      goal: _requireString(json, 'goal'),
      startDate: DateTime.parse(_requireString(json, 'startDate')),
      blockedApps: _requireStringList(json, 'blockedApps').toSet(),
      gamingLimitMinutes: _requireInt(json, 'gamingLimitMinutes'),
      gamingApps: _optionalStringList(json, 'gamingApps').toSet(),
      whitelistApps: _optionalStringList(json, 'whitelistApps').toSet(),
      gamingWeeklyLimitMinutes: _optionalInt(json, 'gamingWeeklyLimitMinutes'),
      blockShortVideo: _optionalBool(json, 'blockShortVideo') ?? false,
      scrollPlan: ScrollPlan.fromWireName(_optionalString(json, 'scrollPlan')),
      blockedWebsites: _optionalStringList(json, 'blockedWebsites').toSet(),
      unlockTask: UnlockTask.fromWireName(_optionalString(json, 'unlockTask')),
      delaySeconds: _optionalInt(json, 'delaySeconds') ?? 0,
      reelsDailyLimit: _optionalInt(json, 'reelsDailyLimit') ?? 0,
      socialDailyLimitMinutes:
          _optionalInt(json, 'socialDailyLimitMinutes') ?? 0,
      notificationBlockWindows: _requireMapList(
        json,
        'notificationBlockWindows',
      ).map(BlockWindow.fromJson).toList(),
      deepWorkBlocks: _requireMapList(
        json,
        'deepWorkBlocks',
      ).map(DeepWorkBlock.fromJson).toList(),
      customLockWindows:
          (json['customLockWindows'] == null
                  ? const <Map<String, Object?>>[]
                  : _requireMapList(json, 'customLockWindows'))
              .map(BlockWindow.fromJson)
              .toList(),
      strictness: _requireInt(json, 'strictness'),
      emergencyContacts: _requireStringList(json, 'emergencyContacts'),
      timezoneId: _requireString(json, 'timezoneId'),
      timezoneOffsetMinutes: _requireInt(json, 'timezoneOffsetMinutes'),
      latitude: _requireDouble(json, 'latitude'),
      longitude: _requireDouble(json, 'longitude'),
      anchorOffsetsMinutes: _requireIntMap(json, 'anchorOffsetsMinutes'),
      seasonalObservance: _optionalBool(json, 'seasonalObservance') ?? false,
      islamicMethod: IslamicCalculationMethod.fromWireName(
        _optionalString(json, 'islamicMethod') ?? 'mwl',
      ),
      asrShadowFactor: _optionalInt(json, 'asrShadowFactor') ?? 1,
      version: _optionalInt(json, 'version') ?? 1,
    );
  }

  /// Stable contract identifier (UUID generated at signing).
  final String id;

  /// Locked faith / spiritual mode.
  final FaithMode faithMode;

  /// The user's stated 90-day goal, locked at signing.
  final String goal;

  /// First contract day: the contract-LOCAL calendar date, stored as
  /// a date-only value. Epoch boundaries derive via [startInstantUtc]
  /// / [endInstantUtc] using the locked timezone offset.
  final DateTime startDate;

  /// Package names / bundle identifiers of blocked apps (lowercase).
  ///
  /// The ratchet only ever allows this set to grow.
  final Set<String> blockedApps;

  /// Maximum gaming minutes allowed per day. May only decrease.
  final int gamingLimitMinutes;

  /// Package names categorised as gaming. The ratchet only allows this
  /// set to grow; the daily/weekly caps apply to their combined usage.
  final Set<String> gamingApps;

  /// User-selected always-allowed apps, chosen ONLY at signing and
  /// locked thereafter (adding later would be a weakening path).
  /// Safety whitelist (dialer/alarm/OTP) is separate and fixed native.
  final Set<String> whitelistApps;

  /// Maximum gaming minutes allowed per week. May only decrease.
  /// Defaults to seven times the daily cap for pre-Phase-2 contracts.
  final int gamingWeeklyLimitMinutes;

  /// Whether short-video surfaces (Reels/Shorts) inside hybrid apps are
  /// intercepted. May switch on, never off.
  final bool blockShortVideo;

  /// Scroll plan; rank may only rise after signing.
  final ScrollPlan scrollPlan;

  /// Blocked websites (`domain` or `domain/path`), enforced in
  /// browsers. The set may only grow after signing.
  final Set<String> blockedWebsites;

  /// Task required before an emergency key; rank may only rise.
  final UnlockTask unlockTask;

  /// Delay-to-open seconds for blocked apps: 0 (hard block, the
  /// pre-delay default) or 10/30/60. After signing it may only
  /// rise, and a hard block can never become a delay.
  final int delaySeconds;

  /// Max feed/reel scrolls per day across feed apps; 0 = no cap.
  /// May only decrease (setting a cap where none was is tightening).
  final int reelsDailyLimit;

  /// Shared daily minutes across blocked social apps (group
  /// limit); 0 = no cap. May only decrease.
  final int socialDailyLimitMinutes;

  /// Windows during which notifications are blocked.
  ///
  /// The union of these windows may only grow.
  final List<BlockWindow> notificationBlockWindows;

  /// Locked deep-work blocks. Immutable for the contract period.
  final List<DeepWorkBlock> deepWorkBlocks;

  /// My lock time (Nur): user's own daily lock windows, every
  /// day. Coverage may only grow after signing (add/extend).
  final List<BlockWindow> customLockWindows;

  /// Restriction strictness, 1 (light) to 5 (military). May only increase.
  final int strictness;

  /// Up to two whitelisted emergency contacts (phone numbers).
  ///
  /// Locked at signing so the whitelist cannot be widened into a loophole.
  final List<String> emergencyContacts;

  /// IANA timezone identifier locked at signing, e.g. `Asia/Dhaka`.
  final String timezoneId;

  /// UTC offset of [timezoneId] at signing, in minutes.
  ///
  /// Stored alongside the IANA id so anchor computation stays
  /// deterministic even if the device timezone changes; the backend
  /// re-derives DST transitions from the IANA id.
  final int timezoneOffsetMinutes;

  /// Latitude used by the solar anchor engine, locked at signing.
  final double latitude;

  /// Longitude used by the solar anchor engine, locked at signing.
  final double longitude;

  /// Per-anchor minute offsets chosen at onboarding, keyed by anchor id
  /// (e.g. `fajr: -10`). Locked at signing.
  final Map<String, int> anchorOffsetsMinutes;

  /// Seasonal observance: Ramadan / fasting / Lent / digital fast,
  /// depending on [faithMode]. May be switched on, never off.
  final bool seasonalObservance;

  /// Islamic calculation method (Karachi vs MWL), locked at signing.
  /// Only affects the Islam anchor set; stored for every contract so the
  /// one model/serialization stays uniform across faith modes.
  final IslamicCalculationMethod islamicMethod;

  /// Asr shadow factor: 1 (majority) or 2 (Hanafi). Locked at signing.
  final int asrShadowFactor;

  /// Monotonic policy version; +1 per accepted tightening.
  final int version;

  /// The day after the final contract day (exclusive end), as a
  /// contract-local calendar date stored date-only.
  DateTime get endDateExclusive {
    return startDate.add(const Duration(days: contractLengthDays));
  }

  /// UTC instant of contract-local midnight on day 1 (FA-01).
  ///
  /// [startDate] is the contract-LOCAL calendar date. The backend
  /// derives day 1 from local midnight in the locked timezone, so the
  /// epoch boundary is local midnight converted to UTC — never UTC
  /// midnight of the stored date (that shifted enforcement by the
  /// full timezone offset: early unlock west of UTC, late unlock east).
  DateTime get startInstantUtc {
    return startDate.subtract(Duration(minutes: timezoneOffsetMinutes));
  }

  /// UTC instant of contract-local midnight on day 91: enforcement
  /// stops exactly here, in every timezone (FA-01).
  DateTime get endInstantUtc {
    return endDateExclusive.subtract(Duration(minutes: timezoneOffsetMinutes));
  }

  /// Epoch milliseconds of [startInstantUtc] for the native layer.
  int get contractStartEpochMs => startInstantUtc.millisecondsSinceEpoch;

  /// Epoch milliseconds of [endInstantUtc] for the native layer.
  int get contractEndEpochMs => endInstantUtc.millisecondsSinceEpoch;

  /// Whether [utcInstant] is inside [day1 local midnight, day91 local
  /// midnight).
  bool isActiveAtUtc(DateTime utcInstant) {
    final DateTime utc = utcInstant.toUtc();
    return !utc.isBefore(startInstantUtc) && utc.isBefore(endInstantUtc);
  }

  /// Contract-local calendar date (date-only) containing [utcInstant]
  /// under this contract's locked offset.
  DateTime localDateOfUtc(DateTime utcInstant) {
    return contractLocalDate(utcInstant, timezoneOffsetMinutes);
  }

  /// The final (90th) contract day.
  DateTime get lastDay {
    return startDate.add(const Duration(days: contractLengthDays - 1));
  }

  /// 1-based contract day number for [date], or `null` outside the period.
  int? dayNumberOn(DateTime date) {
    final DateTime day = DateTime.utc(date.year, date.month, date.day);
    final int diff = day.difference(startDate).inDays;
    if (diff < 0 || diff >= contractLengthDays) {
      return null;
    }
    return diff + 1;
  }

  /// Whether [date] falls inside the 90-day contract period.
  bool isActiveOn(DateTime date) => dayNumberOn(date) != null;

  /// Total notification-blocked minutes per day (union of all windows).
  int get notificationBlockedMinutes {
    int total = 0;
    for (int minute = 0; minute < minutesPerDay; minute++) {
      if (isNotificationBlockedAt(minute)) {
        total++;
      }
    }
    return total;
  }

  /// Whether my lock time is active at [minuteOfDay].
  bool isCustomLockAt(int minuteOfDay) {
    for (final BlockWindow window in customLockWindows) {
      if (window.containsMinute(minuteOfDay)) {
        return true;
      }
    }
    return false;
  }

  /// Whether notifications are blocked at [minuteOfDay].
  bool isNotificationBlockedAt(int minuteOfDay) {
    for (final BlockWindow window in notificationBlockWindows) {
      if (window.containsMinute(minuteOfDay)) {
        return true;
      }
    }
    return false;
  }

  /// Whether [packageName] is on the blocked list.
  bool isAppBlocked(String packageName) {
    return blockedApps.contains(packageName.trim().toLowerCase());
  }

  /// Strictness behaviour (Wave 2): level 4+ locks the FULL backend
  /// anchor window; level 5 also silences notifications all day and
  /// forces short-video blocking. Below 4 the anchor lock is capped
  /// (see policy_adapter). Raising strictness therefore changes
  /// enforcement, not just a label.
  bool get fullAnchorLock => strictness >= 4;

  /// Whether strictness forces all-day notification silence.
  bool get allDayNotificationBlock => strictness >= 5;

  /// Effective short-video blocking incl. strictness 5 forcing.
  bool get effectiveBlockShortVideo => blockShortVideo || strictness >= 5;

  /// Whether [packageName] is categorised as gaming.
  bool isGamingApp(String packageName) {
    return gamingApps.contains(packageName.trim().toLowerCase());
  }

  /// Derives a candidate contract with tightened rules.
  ///
  /// Only fields the ratchet permits to change are exposed here; identity
  /// fields (faith, goal, dates, timezone, location, offsets, deep-work
  /// blocks) cannot be altered through this API at all. Emergency
  /// contacts are the one safety exception (owner decision): numbers
  /// may change after signing. The result must still pass
  /// `validateTightening` before use.
  DisciplineContract copyWith({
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
    int? version,
  }) {
    return DisciplineContract(
      id: id,
      faithMode: faithMode,
      goal: goal,
      startDate: startDate,
      blockedApps: blockedApps ?? this.blockedApps,
      gamingLimitMinutes: gamingLimitMinutes ?? this.gamingLimitMinutes,
      gamingApps: gamingApps ?? this.gamingApps,
      whitelistApps: whitelistApps,
      gamingWeeklyLimitMinutes:
          gamingWeeklyLimitMinutes ?? this.gamingWeeklyLimitMinutes,
      blockShortVideo: blockShortVideo ?? this.blockShortVideo,
      scrollPlan: scrollPlan ?? this.scrollPlan,
      blockedWebsites: blockedWebsites ?? this.blockedWebsites,
      unlockTask: unlockTask ?? this.unlockTask,
      delaySeconds: delaySeconds ?? this.delaySeconds,
      reelsDailyLimit: reelsDailyLimit ?? this.reelsDailyLimit,
      socialDailyLimitMinutes:
          socialDailyLimitMinutes ?? this.socialDailyLimitMinutes,
      notificationBlockWindows:
          notificationBlockWindows ?? this.notificationBlockWindows,
      deepWorkBlocks: deepWorkBlocks,
      customLockWindows: customLockWindows ?? this.customLockWindows,
      strictness: strictness ?? this.strictness,
      emergencyContacts: emergencyContacts ?? this.emergencyContacts,
      timezoneId: timezoneId,
      timezoneOffsetMinutes: timezoneOffsetMinutes,
      latitude: latitude,
      longitude: longitude,
      anchorOffsetsMinutes: anchorOffsetsMinutes,
      seasonalObservance: seasonalObservance ?? this.seasonalObservance,
      islamicMethod: islamicMethod,
      asrShadowFactor: asrShadowFactor,
      version: version ?? this.version,
    );
  }

  /// Encodes this contract as JSON-compatible values.
  Map<String, Object?> toJson() {
    final List<String> sortedApps = blockedApps.toList()..sort();
    final List<String> sortedGamingApps = gamingApps.toList()..sort();
    final List<String> sortedWhitelist = whitelistApps.toList()..sort();
    final List<String> sortedWebsites = blockedWebsites.toList()..sort();
    return <String, Object?>{
      'id': id,
      'faithMode': faithMode.name,
      'goal': goal,
      'startDate': startDate.toIso8601String(),
      'endDateExclusive': endDateExclusive.toIso8601String(),
      'blockedApps': sortedApps,
      'gamingLimitMinutes': gamingLimitMinutes,
      'gamingApps': sortedGamingApps,
      'whitelistApps': sortedWhitelist,
      'gamingWeeklyLimitMinutes': gamingWeeklyLimitMinutes,
      'blockShortVideo': blockShortVideo,
      'scrollPlan': scrollPlan.name,
      'blockedWebsites': sortedWebsites,
      'unlockTask': unlockTask.name,
      'delaySeconds': delaySeconds,
      'reelsDailyLimit': reelsDailyLimit,
      'socialDailyLimitMinutes': socialDailyLimitMinutes,
      'notificationBlockWindows': notificationBlockWindows
          .map((BlockWindow window) => window.toJson())
          .toList(),
      'deepWorkBlocks': deepWorkBlocks
          .map((DeepWorkBlock block) => block.toJson())
          .toList(),
      'customLockWindows': customLockWindows
          .map((BlockWindow window) => window.toJson())
          .toList(),
      'strictness': strictness,
      'emergencyContacts': emergencyContacts,
      'timezoneId': timezoneId,
      'timezoneOffsetMinutes': timezoneOffsetMinutes,
      'latitude': latitude,
      'longitude': longitude,
      'anchorOffsetsMinutes': anchorOffsetsMinutes,
      'seasonalObservance': seasonalObservance,
      'islamicMethod': islamicMethod.name,
      'asrShadowFactor': asrShadowFactor,
      'version': version,
    };
  }

  @override
  bool operator ==(Object other) {
    if (other is! DisciplineContract) {
      return false;
    }
    return other.id == id &&
        other.faithMode == faithMode &&
        other.goal == goal &&
        other.startDate == startDate &&
        _setEquals(other.blockedApps, blockedApps) &&
        other.gamingLimitMinutes == gamingLimitMinutes &&
        _setEquals(other.gamingApps, gamingApps) &&
        _setEquals(other.whitelistApps, whitelistApps) &&
        other.gamingWeeklyLimitMinutes == gamingWeeklyLimitMinutes &&
        other.blockShortVideo == blockShortVideo &&
        other.scrollPlan == scrollPlan &&
        _setEquals(other.blockedWebsites, blockedWebsites) &&
        other.unlockTask == unlockTask &&
        other.delaySeconds == delaySeconds &&
        other.reelsDailyLimit == reelsDailyLimit &&
        other.socialDailyLimitMinutes == socialDailyLimitMinutes &&
        _listEquals(other.notificationBlockWindows, notificationBlockWindows) &&
        _listEquals(other.deepWorkBlocks, deepWorkBlocks) &&
        _listEquals(other.customLockWindows, customLockWindows) &&
        other.strictness == strictness &&
        _listEquals(other.emergencyContacts, emergencyContacts) &&
        other.timezoneId == timezoneId &&
        other.timezoneOffsetMinutes == timezoneOffsetMinutes &&
        other.latitude == latitude &&
        other.longitude == longitude &&
        _mapEquals(other.anchorOffsetsMinutes, anchorOffsetsMinutes) &&
        other.seasonalObservance == seasonalObservance &&
        other.islamicMethod == islamicMethod &&
        other.asrShadowFactor == asrShadowFactor &&
        other.version == version;
  }

  @override
  int get hashCode {
    return Object.hashAll(<Object?>[
      id,
      faithMode,
      goal,
      startDate,
      Object.hashAllUnordered(blockedApps),
      gamingLimitMinutes,
      Object.hashAllUnordered(gamingApps),
      Object.hashAllUnordered(whitelistApps),
      gamingWeeklyLimitMinutes,
      blockShortVideo,
      scrollPlan,
      Object.hashAllUnordered(blockedWebsites),
      unlockTask,
      delaySeconds,
      reelsDailyLimit,
      socialDailyLimitMinutes,
      Object.hashAll(notificationBlockWindows),
      Object.hashAll(deepWorkBlocks),
      Object.hashAll(customLockWindows),
      strictness,
      Object.hashAll(emergencyContacts),
      timezoneId,
      timezoneOffsetMinutes,
      latitude,
      longitude,
      version,
    ]);
  }

  @override
  String toString() {
    return 'DisciplineContract($id, ${faithMode.name}, v$version, '
        'strictness $strictness, ${blockedApps.length} blocked apps)';
  }
}

bool _setEquals<T>(Set<T> a, Set<T> b) {
  return a.length == b.length && a.containsAll(b);
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (a.length != b.length) {
    return false;
  }
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) {
      return false;
    }
  }
  return true;
}

bool _mapEquals<K, V>(Map<K, V> a, Map<K, V> b) {
  if (a.length != b.length) {
    return false;
  }
  for (final MapEntry<K, V> entry in a.entries) {
    if (b[entry.key] != entry.value) {
      return false;
    }
  }
  return true;
}

String _requireString(Map<String, Object?> json, String key) {
  final Object? value = json[key];
  if (value is String) {
    return value;
  }
  throw FormatException('Expected string field "$key", got: $value');
}

String? _optionalString(Map<String, Object?> json, String key) {
  final Object? value = json[key];
  if (value == null) {
    return null;
  }
  if (value is String) {
    return value;
  }
  throw FormatException('Expected string field "$key", got: $value');
}

int _requireInt(Map<String, Object?> json, String key) {
  final Object? value = json[key];
  if (value is int) {
    return value;
  }
  if (value is double && value == value.truncateToDouble()) {
    return value.toInt();
  }
  throw FormatException('Expected integer field "$key", got: $value');
}

int? _optionalInt(Map<String, Object?> json, String key) {
  if (json[key] == null) {
    return null;
  }
  return _requireInt(json, key);
}

double _requireDouble(Map<String, Object?> json, String key) {
  final Object? value = json[key];
  if (value is num) {
    return value.toDouble();
  }
  throw FormatException('Expected numeric field "$key", got: $value');
}

bool? _optionalBool(Map<String, Object?> json, String key) {
  final Object? value = json[key];
  if (value == null) {
    return null;
  }
  if (value is bool) {
    return value;
  }
  throw FormatException('Expected boolean field "$key", got: $value');
}

List<String> _requireStringList(Map<String, Object?> json, String key) {
  final Object? value = json[key];
  if (value is List<Object?>) {
    return value.map((Object? item) {
      if (item is String) {
        return item;
      }
      throw FormatException('Expected string in "$key", got: $item');
    }).toList();
  }
  throw FormatException('Expected list field "$key", got: $value');
}

List<String> _optionalStringList(Map<String, Object?> json, String key) {
  if (json[key] == null) {
    return const <String>[];
  }
  return _requireStringList(json, key);
}

List<Map<String, Object?>> _requireMapList(
  Map<String, Object?> json,
  String key,
) {
  final Object? value = json[key];
  if (value is List<Object?>) {
    return value.map((Object? item) {
      if (item is Map<String, Object?>) {
        return item;
      }
      if (item is Map<Object?, Object?>) {
        return item.map(
          (Object? k, Object? v) => MapEntry<String, Object?>('$k', v),
        );
      }
      throw FormatException('Expected object in "$key", got: $item');
    }).toList();
  }
  throw FormatException('Expected list field "$key", got: $value');
}

Map<String, int> _requireIntMap(Map<String, Object?> json, String key) {
  final Object? value = json[key];
  if (value == null) {
    return const <String, int>{};
  }
  if (value is Map<Object?, Object?>) {
    final Map<String, int> result = <String, int>{};
    for (final MapEntry<Object?, Object?> entry in value.entries) {
      final Object? v = entry.value;
      if (v is int) {
        result['${entry.key}'] = v;
      } else if (v is double && v == v.truncateToDouble()) {
        result['${entry.key}'] = v.toInt();
      } else {
        throw FormatException('Expected integer value in "$key", got: $v');
      }
    }
    return result;
  }
  throw FormatException('Expected object field "$key", got: $value');
}

/// Formats a minute-of-day as 12-hour `9:05 PM` (user-facing).
String formatMinute12(int minuteOfDay) {
  final int minute = normaliseMinute(minuteOfDay);
  final int hour24 = minute ~/ 60;
  final int hour12 = hour24 % 12 == 0 ? 12 : hour24 % 12;
  final String mm = (minute % 60).toString().padLeft(2, '0');
  return '$hour12:$mm ${hour24 < 12 ? 'AM' : 'PM'}';
}

/// Human duration: `45m`, `2h`, `2h 30m`, `1 day 2h` (Nur:
/// weekly gaming 25h must read as days, not a bare hour count).
String formatDurationMinutes(int minutes) {
  if (minutes < 60) {
    return '${minutes}m';
  }
  final int days = minutes ~/ (60 * 24);
  final int hours = (minutes % (60 * 24)) ~/ 60;
  final int rest = minutes % 60;
  if (days > 0) {
    final String dayPart = days == 1 ? '1 day' : '$days days';
    if (hours == 0 && rest == 0) return dayPart;
    if (rest == 0) return '$dayPart ${hours}h';
    return '$dayPart ${hours}h ${rest}m';
  }
  return rest == 0 ? '${hours}h' : '${hours}h ${rest}m';
}

/// Overlap warnings for one my-lock-time [window] (Nur: own time
/// must not clash or merge-mess with main app times). Overlap is
/// allowed and handled cleanly — prayer wins, deep work and
/// night lock simply lock together — but the user is told.
/// [anchorWindows] is (name, window) for today's required anchors.
List<String> customLockOverlapWarnings(
  BlockWindow window, {
  List<DeepWorkBlock> deepWorkBlocks = const <DeepWorkBlock>[],
  List<(String, BlockWindow)> anchorWindows = const <(String, BlockWindow)>[],
}) {
  final List<String> warnings = <String>[];
  for (final (String name, BlockWindow anchor) in anchorWindows) {
    if (window.overlaps(anchor)) {
      warnings.add(
        'Overlaps $name time. Prayer lock wins there; '
        'my lock time continues after.',
      );
    }
  }
  for (final DeepWorkBlock block in deepWorkBlocks) {
    if (window.overlaps(block.asWindow)) {
      warnings.add(
        'Overlaps deep work '
        '${formatMinute12(block.startMinute)} – '
        '${formatMinute12(block.endMinute)}. '
        'Both lock together; nothing breaks.',
      );
    }
  }
  final BlockWindow night = BlockWindow(
    startMinute: 30,
    endMinute: 180,
    label: 'Night',
  );
  if (window.overlaps(night)) {
    warnings.add(
      'Overlaps night lock 12:30 AM – 3:00 AM. '
      'Both lock together; nothing breaks.',
    );
  }
  return warnings;
}
