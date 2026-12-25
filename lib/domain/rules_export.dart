/// Export / import of contract RULES as a small JSON text
/// (idea adapted from Nudge-style settings transfer; original
/// implementation).
///
/// Export carries rules only — never the goal, emergency
/// contacts, location, contract id or dates — so the text can be
/// shared or saved as a file without sharing anything personal.
///
/// Import is validated field by field. On onboarding it prefills
/// the draft (nothing is signed yet, so the user reviews every
/// value before signing). Against a signed contract it can only
/// tighten: [mergeImportedRules] unions sets, takes the stricter
/// cap/plan, and the result must still pass `validateTightening`.
/// Identity rules (faith, deep work, whitelist, calculation
/// method) are never taken from an import over a signed contract.
library;

import 'dart:convert';

import 'contract.dart';

/// Envelope marker so a random JSON paste is rejected plainly.
const String rulesExportKind = 'military-proton-rules';

/// Current export format version.
const int rulesExportFormatVersion = 1;

/// The rules subset of [contract] as a pretty JSON text the user
/// can copy, share, or save as a `.json` file.
String exportRulesJson(DisciplineContract contract) {
  final Map<String, Object?> rules = <String, Object?>{
    'faithMode': contract.faithMode.name,
    'blockedApps': contract.blockedApps.toList()..sort(),
    'gamingApps': contract.gamingApps.toList()..sort(),
    'whitelistApps': contract.whitelistApps.toList()..sort(),
    'gamingLimitMinutes': contract.gamingLimitMinutes,
    'gamingWeeklyLimitMinutes': contract.gamingWeeklyLimitMinutes,
    'blockShortVideo': contract.blockShortVideo,
    'scrollPlan': contract.scrollPlan.name,
    'blockedWebsites': contract.blockedWebsites.toList()..sort(),
    'unlockTask': contract.unlockTask.name,
    'delaySeconds': contract.delaySeconds,
    'reelsDailyLimit': contract.reelsDailyLimit,
    'socialDailyLimitMinutes': contract.socialDailyLimitMinutes,
    'notificationBlockWindows': contract.notificationBlockWindows
        .map((BlockWindow w) => w.toJson())
        .toList(),
    'deepWorkBlocks': contract.deepWorkBlocks
        .map((DeepWorkBlock b) => b.toJson())
        .toList(),
    'customLockWindows': contract.customLockWindows
        .map((BlockWindow w) => w.toJson())
        .toList(),
    'strictness': contract.strictness,
    'seasonalObservance': contract.seasonalObservance,
    'islamicMethod': contract.islamicMethod.name,
    'asrShadowFactor': contract.asrShadowFactor,
  };
  return const JsonEncoder.withIndent('  ').convert(<String, Object?>{
    'kind': rulesExportKind,
    'formatVersion': rulesExportFormatVersion,
    'rules': rules,
  });
}

/// Validated rules from an export text. Every field is optional
/// in the file; missing fields stay null so an import never
/// invents a value the file did not carry.
class ImportedRules {
  /// Creates validated imported rules.
  const ImportedRules({
    this.faithMode,
    this.blockedApps,
    this.gamingApps,
    this.whitelistApps,
    this.gamingLimitMinutes,
    this.gamingWeeklyLimitMinutes,
    this.blockShortVideo,
    this.scrollPlan,
    this.blockedWebsites,
    this.unlockTask,
    this.delaySeconds,
    this.reelsDailyLimit,
    this.socialDailyLimitMinutes,
    this.notificationBlockWindows,
    this.deepWorkBlocks,
    this.customLockWindows,
    this.strictness,
    this.seasonalObservance,
    this.islamicMethod,
    this.asrShadowFactor,
  });

  final FaithMode? faithMode;
  final Set<String>? blockedApps;
  final Set<String>? gamingApps;
  final Set<String>? whitelistApps;
  final int? gamingLimitMinutes;
  final int? gamingWeeklyLimitMinutes;
  final bool? blockShortVideo;
  final ScrollPlan? scrollPlan;
  final Set<String>? blockedWebsites;
  final UnlockTask? unlockTask;
  final int? delaySeconds;
  final int? reelsDailyLimit;
  final int? socialDailyLimitMinutes;
  final List<BlockWindow>? notificationBlockWindows;
  final List<DeepWorkBlock>? deepWorkBlocks;
  final List<BlockWindow>? customLockWindows;
  final int? strictness;
  final bool? seasonalObservance;
  final IslamicCalculationMethod? islamicMethod;
  final int? asrShadowFactor;
}

/// Parses and validates an export text. Throws [FormatException]
/// with a plain, user-readable message on anything invalid —
/// wrong kind, newer format, bad types, out-of-range values, or
/// a whitelist that overlaps blocked/gaming apps.
ImportedRules parseImportedRules(String text) {
  final Object? decoded;
  try {
    decoded = jsonDecode(text.trim());
  } on FormatException {
    throw const FormatException(
      'That is not a Military Proton rules file. Paste the whole '
      'exported text, starting with { and ending with }.',
    );
  }
  if (decoded is! Map<String, Object?>) {
    throw const FormatException('That rules file is not readable.');
  }
  if (decoded['kind'] != rulesExportKind) {
    throw const FormatException(
      'That is not a Military Proton rules file.',
    );
  }
  final Object? version = decoded['formatVersion'];
  if (version is! int || version < 1 || version > rulesExportFormatVersion) {
    throw const FormatException(
      'That rules file is from a newer version. Update the app first.',
    );
  }
  final Object? rawRules = decoded['rules'];
  if (rawRules is! Map<String, Object?>) {
    throw const FormatException('That rules file has no rules inside.');
  }
  final Map<String, Object?> rules = rawRules;

  int? intField(String key, int min, int max) {
    final Object? value = rules[key];
    if (value == null) return null;
    if (value is! int || value < min || value > max) {
      throw FormatException('Rules file: "$key" must be $min to $max.');
    }
    return value;
  }

  bool? boolField(String key) {
    final Object? value = rules[key];
    if (value == null) return null;
    if (value is! bool) {
      throw FormatException('Rules file: "$key" must be true or false.');
    }
    return value;
  }

  Set<String>? stringSetField(String key) {
    final Object? value = rules[key];
    if (value == null) return null;
    if (value is! List<Object?> ||
        value.any((Object? item) => item is! String)) {
      throw FormatException('Rules file: "$key" must be a list of names.');
    }
    return value
        .cast<String>()
        .map((String item) => item.trim().toLowerCase())
        .where((String item) => item.isNotEmpty)
        .toSet();
  }

  List<BlockWindow>? windowField(String key) {
    final Object? value = rules[key];
    if (value == null) return null;
    if (value is! List<Object?>) {
      throw FormatException('Rules file: "$key" must be a list of times.');
    }
    try {
      return value.map((Object? item) {
        if (item is! Map<String, Object?>) {
          throw const FormatException('bad window');
        }
        return BlockWindow.fromJson(item);
      }).toList();
    } on Object {
      throw FormatException('Rules file: "$key" has a bad time window.');
    }
  }

  List<DeepWorkBlock>? deepWorkField() {
    final Object? value = rules['deepWorkBlocks'];
    if (value == null) return null;
    if (value is! List<Object?>) {
      throw const FormatException(
        'Rules file: "deepWorkBlocks" must be a list of times.',
      );
    }
    try {
      return value.map((Object? item) {
        if (item is! Map<String, Object?>) {
          throw const FormatException('bad block');
        }
        return DeepWorkBlock.fromJson(item);
      }).toList();
    } on Object {
      throw const FormatException(
        'Rules file: "deepWorkBlocks" has a bad time block.',
      );
    }
  }

  FaithMode? faithMode;
  final Object? rawFaith = rules['faithMode'];
  if (rawFaith != null) {
    if (rawFaith is! String) {
      throw const FormatException('Rules file: "faithMode" is not readable.');
    }
    try {
      faithMode = FaithMode.fromWireName(rawFaith);
    } on FormatException {
      throw const FormatException('Rules file: unknown faith mode.');
    }
  }
  IslamicCalculationMethod? islamicMethod;
  final Object? rawMethod = rules['islamicMethod'];
  if (rawMethod != null) {
    if (rawMethod is! String) {
      throw const FormatException(
        'Rules file: "islamicMethod" is not readable.',
      );
    }
    try {
      islamicMethod = IslamicCalculationMethod.fromWireName(rawMethod);
    } on FormatException {
      throw const FormatException('Rules file: unknown calculation method.');
    }
  }
  final int? delaySeconds = intField('delaySeconds', 0, 60);
  if (delaySeconds != null && !delaySecondOptions.contains(delaySeconds)) {
    throw const FormatException(
      'Rules file: delay must be 0, 10, 30 or 60 seconds.',
    );
  }
  final Set<String>? blocked = stringSetField('blockedApps');
  final Set<String>? gaming = stringSetField('gamingApps');
  final Set<String>? whitelist = stringSetField('whitelistApps');
  if (whitelist != null &&
      ((blocked != null && whitelist.intersection(blocked).isNotEmpty) ||
          (gaming != null && whitelist.intersection(gaming).isNotEmpty))) {
    throw const FormatException(
      'Rules file: an always-allowed app is also blocked. Fix the '
      'file, then import again.',
    );
  }
  final Set<String>? websites = stringSetField('blockedWebsites');
  if (rules['scrollPlan'] != null && rules['scrollPlan'] is! String) {
    throw const FormatException('Rules file: "scrollPlan" is not readable.');
  }
  if (rules['unlockTask'] != null && rules['unlockTask'] is! String) {
    throw const FormatException('Rules file: "unlockTask" is not readable.');
  }
  return ImportedRules(
    faithMode: faithMode,
    blockedApps: blocked,
    gamingApps: gaming,
    whitelistApps: whitelist,
    gamingLimitMinutes: intField('gamingLimitMinutes', 0, minutesPerDay),
    gamingWeeklyLimitMinutes: intField(
      'gamingWeeklyLimitMinutes',
      0,
      minutesPerDay * 7,
    ),
    blockShortVideo: boolField('blockShortVideo'),
    scrollPlan: rules['scrollPlan'] == null
        ? null
        : ScrollPlan.fromWireName(rules['scrollPlan'] as String?),
    blockedWebsites: websites
        ?.map(normalizeBlockedWebsite)
        .whereType<String>()
        .toSet(),
    unlockTask: rules['unlockTask'] == null
        ? null
        : UnlockTask.fromWireName(rules['unlockTask'] as String?),
    delaySeconds: delaySeconds,
    reelsDailyLimit: intField('reelsDailyLimit', 0, 100000),
    socialDailyLimitMinutes: intField(
      'socialDailyLimitMinutes',
      0,
      minutesPerDay,
    ),
    notificationBlockWindows: windowField('notificationBlockWindows'),
    deepWorkBlocks: deepWorkField(),
    customLockWindows: windowField('customLockWindows'),
    strictness: intField('strictness', 1, 5),
    seasonalObservance: boolField('seasonalObservance'),
    islamicMethod: islamicMethod,
    asrShadowFactor: intField('asrShadowFactor', 1, 2),
  );
}

/// The stricter of two caps where 0 means "no cap" (infinity).
int _stricterCap(int signed, int? imported) {
  if (imported == null) return signed;
  if (signed == 0) return imported;
  if (imported == 0) return signed;
  return imported < signed ? imported : signed;
}

/// Merges [imported] into the SIGNED contract, tightening only.
///
/// Sets union, caps take the stricter value, plans take the
/// stricter rank, windows union by concatenation (coverage can
/// only grow), strictness takes the higher level. Delay follows
/// its own rule: a hard block (0) stays a hard block, a signed
/// delay only rises. Faith, deep work, whitelist and calculation
/// method are identity — never imported over a signed contract.
/// The result carries `signed.version + 1` and must still pass
/// `validateTightening` before it may replace the signed rules.
DisciplineContract mergeImportedRules(
  DisciplineContract signed,
  ImportedRules imported,
) {
  final int delay = signed.delaySeconds == 0
      ? 0
      : (imported.delaySeconds != null &&
                imported.delaySeconds! > signed.delaySeconds
            ? imported.delaySeconds!
            : signed.delaySeconds);
  List<BlockWindow> unionWindows(
    List<BlockWindow> current,
    List<BlockWindow>? extra,
  ) {
    if (extra == null) return current;
    return <BlockWindow>[
      ...current,
      for (final BlockWindow window in extra)
        if (!current.contains(window)) window,
    ];
  }

  return signed.copyWith(
    blockedApps: <String>{...signed.blockedApps, ...?imported.blockedApps}
      ..removeAll(signed.whitelistApps),
    gamingLimitMinutes: imported.gamingLimitMinutes == null
        ? signed.gamingLimitMinutes
        : (imported.gamingLimitMinutes! < signed.gamingLimitMinutes
              ? imported.gamingLimitMinutes!
              : signed.gamingLimitMinutes),
    gamingApps: <String>{...signed.gamingApps, ...?imported.gamingApps}
      ..removeAll(signed.whitelistApps),
    gamingWeeklyLimitMinutes: imported.gamingWeeklyLimitMinutes == null
        ? signed.gamingWeeklyLimitMinutes
        : (imported.gamingWeeklyLimitMinutes! <
                  signed.gamingWeeklyLimitMinutes
              ? imported.gamingWeeklyLimitMinutes!
              : signed.gamingWeeklyLimitMinutes),
    blockShortVideo: signed.blockShortVideo || (imported.blockShortVideo ?? false),
    scrollPlan:
        imported.scrollPlan != null &&
            imported.scrollPlan!.rank > signed.scrollPlan.rank
        ? imported.scrollPlan
        : signed.scrollPlan,
    blockedWebsites: <String>{
      ...signed.blockedWebsites,
      ...?imported.blockedWebsites,
    },
    unlockTask:
        imported.unlockTask != null &&
            imported.unlockTask!.rank > signed.unlockTask.rank
        ? imported.unlockTask
        : signed.unlockTask,
    delaySeconds: delay,
    reelsDailyLimit: _stricterCap(
      signed.reelsDailyLimit,
      imported.reelsDailyLimit,
    ),
    socialDailyLimitMinutes: _stricterCap(
      signed.socialDailyLimitMinutes,
      imported.socialDailyLimitMinutes,
    ),
    notificationBlockWindows: unionWindows(
      signed.notificationBlockWindows,
      imported.notificationBlockWindows,
    ),
    customLockWindows: unionWindows(
      signed.customLockWindows,
      imported.customLockWindows,
    ),
    strictness:
        imported.strictness != null && imported.strictness! > signed.strictness
        ? imported.strictness
        : signed.strictness,
    seasonalObservance:
        signed.seasonalObservance || (imported.seasonalObservance ?? false),
    version: signed.version + 1,
  );
}
