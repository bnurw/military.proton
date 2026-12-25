import 'package:flutter_test/flutter_test.dart';
import 'package:military_proton/domain/contract.dart';
import 'package:military_proton/domain/ratchet.dart';

import 'test_contract.dart';

void main() {
  group('validateTightening accepts legal tightenings', () {
    final DisciplineContract signed = buildContract();

    test('adding a blocked app', () {
      final DisciplineContract candidate = signed.copyWith(
        blockedApps: <String>{...signed.blockedApps, 'com.example.social'},
        version: 2,
      );
      expect(validateTightening(signed, candidate).isAllowed, isTrue);
    });

    test('lowering the gaming limit to zero', () {
      final DisciplineContract candidate = signed.copyWith(
        gamingLimitMinutes: 0,
        version: 2,
      );
      expect(validateTightening(signed, candidate).isAllowed, isTrue);
    });

    test('extending an overnight notification window on both ends', () {
      final DisciplineContract candidate = signed.copyWith(
        notificationBlockWindows: <BlockWindow>[
          BlockWindow(startMinute: 21 * 60, endMinute: 7 * 60, label: 'Night'),
        ],
        version: 2,
      );
      expect(validateTightening(signed, candidate).isAllowed, isTrue);
    });

    test('merging windows into one larger union', () {
      final DisciplineContract twoWindows = buildContract(
        notificationBlockWindows: <BlockWindow>[
          BlockWindow(startMinute: 13 * 60, endMinute: 14 * 60),
          BlockWindow(startMinute: 15 * 60, endMinute: 16 * 60),
        ],
      );
      final DisciplineContract merged = twoWindows.copyWith(
        notificationBlockWindows: <BlockWindow>[
          BlockWindow(startMinute: 13 * 60, endMinute: 16 * 60),
        ],
        version: 2,
      );
      expect(validateTightening(twoWindows, merged).isAllowed, isTrue);
    });

    test('adding and extending my lock time', () {
      final DisciplineContract candidate = signed.copyWith(
        customLockWindows: <BlockWindow>[
          BlockWindow(
            startMinute: 19 * 60,
            endMinute: 20 * 60,
            label: 'My lock time',
          ),
        ],
        version: 2,
      );
      expect(validateTightening(signed, candidate).isAllowed, isTrue);
      final DisciplineContract extended = candidate.copyWith(
        customLockWindows: <BlockWindow>[
          BlockWindow(
            startMinute: 18 * 60 + 30,
            endMinute: 20 * 60 + 30,
            label: 'My lock time',
          ),
        ],
        version: 3,
      );
      expect(validateTightening(candidate, extended).isAllowed, isTrue);
    });

    test('raising strictness and enabling seasonal observance', () {
      final DisciplineContract candidate = signed.copyWith(
        strictness: 5,
        seasonalObservance: true,
        version: 2,
      );
      expect(validateTightening(signed, candidate).isAllowed, isTrue);
    });

    test('combined tightening', () {
      final DisciplineContract candidate = signed.copyWith(
        blockedApps: <String>{...signed.blockedApps, 'com.example.video'},
        gamingLimitMinutes: 10,
        strictness: 4,
        version: 2,
      );
      expect(isLegalTightening(signed, candidate), isTrue);
    });
  });

  group('validateTightening rejects every weakening', () {
    final DisciplineContract signed = buildContract();

    void expectRejected(
      DisciplineContract candidate,
      RatchetViolationCode code,
    ) {
      final RatchetResult result = validateTightening(signed, candidate);
      expect(result.isRejected, isTrue, reason: '$result');
      expect(
        result.violations.map((RatchetViolation v) => v.code),
        contains(code),
      );
    }

    test('removing a blocked app', () {
      expectRejected(
        signed.copyWith(blockedApps: const <String>{}, version: 2),
        RatchetViolationCode.blockedAppRemoved,
      );
    });

    test('swapping a blocked app for a different one', () {
      expectRejected(
        signed.copyWith(
          blockedApps: const <String>{'com.example.other'},
          version: 2,
        ),
        RatchetViolationCode.blockedAppRemoved,
      );
    });

    test('raising the gaming limit by one minute', () {
      expectRejected(
        signed.copyWith(gamingLimitMinutes: 31, version: 2),
        RatchetViolationCode.gamingLimitIncreased,
      );
    });

    test('shrinking notification coverage by one minute (overnight)', () {
      expectRejected(
        signed.copyWith(
          notificationBlockWindows: <BlockWindow>[
            BlockWindow(startMinute: 22 * 60, endMinute: 5 * 60 + 59),
          ],
          version: 2,
        ),
        RatchetViolationCode.notificationCoverageReduced,
      );
    });

    test('dropping the notification window entirely', () {
      expectRejected(
        signed.copyWith(
          notificationBlockWindows: const <BlockWindow>[],
          version: 2,
        ),
        RatchetViolationCode.notificationCoverageReduced,
      );
    });

    test('lowering strictness', () {
      expectRejected(
        signed.copyWith(strictness: 2, version: 2),
        RatchetViolationCode.strictnessReduced,
      );
    });

    test('disabling seasonal observance', () {
      final DisciplineContract ramadan = buildContract(
        seasonalObservance: true,
      );
      final RatchetResult result = validateTightening(
        ramadan,
        ramadan.copyWith(seasonalObservance: false, version: 2),
      );
      expect(result.isRejected, isTrue);
      expect(
        result.violations.map((RatchetViolation v) => v.code),
        contains(RatchetViolationCode.seasonalObservanceDisabled),
      );
    });

    test('changing faith mode', () {
      expectRejected(
        buildContract(faithMode: FaithMode.hindu, version: 2),
        RatchetViolationCode.faithModeChanged,
      );
    });

    test('editing the goal', () {
      expectRejected(
        buildContract(goal: 'An easier goal', version: 2),
        RatchetViolationCode.goalChanged,
      );
    });

    test('moving the start date', () {
      expectRejected(
        buildContract(startDate: DateTime.utc(2026, 12, 25), version: 2),
        RatchetViolationCode.startDateChanged,
      );
    });

    test('changing timezone or offset', () {
      expectRejected(
        buildContract(timezoneId: 'Asia/Kolkata', version: 2),
        RatchetViolationCode.timezoneChanged,
      );
      expectRejected(
        buildContract(timezoneOffsetMinutes: 330, version: 2),
        RatchetViolationCode.timezoneOffsetChanged,
      );
    });

    test('changing location to shift anchors', () {
      expectRejected(
        buildContract(latitude: 24.0, version: 2),
        RatchetViolationCode.locationChanged,
      );
    });

    test('changing anchor offsets', () {
      expectRejected(
        buildContract(
          anchorOffsetsMinutes: const <String, int>{'fajr': 30},
          version: 2,
        ),
        RatchetViolationCode.anchorOffsetsChanged,
      );
    });

    test('moving a deep-work block', () {
      expectRejected(
        buildContract(
          deepWorkBlocks: <DeepWorkBlock>[
            DeepWorkBlock(startMinute: 10 * 60, durationMinutes: 90),
          ],
          version: 2,
        ),
        RatchetViolationCode.deepWorkBlocksChanged,
      );
    });

    test('changing emergency contacts is allowed (safety)', () {
      final DisciplineContract candidate = signed.copyWith(
        emergencyContacts: const <String>['+8801999999999'],
        version: 2,
      );
      expect(validateTightening(signed, candidate).isAllowed, isTrue);
    });

    test('duplicate or invalid emergency contacts rejected', () {
      expectRejected(
        buildContract(
          emergencyContacts: const <String>['+8801999999999', '+8801999999999'],
          version: 2,
        ),
        RatchetViolationCode.emergencyContactsChanged,
      );
      expectRejected(
        buildContract(
          emergencyContacts: const <String>['not-a-number'],
          version: 2,
        ),
        RatchetViolationCode.emergencyContactsChanged,
      );
    });

    test('changing calculation method or Asr factor', () {
      expectRejected(
        buildContract(
          islamicMethod: IslamicCalculationMethod.karachi,
          version: 2,
        ),
        RatchetViolationCode.calculationMethodChanged,
      );
      expectRejected(
        buildContract(asrShadowFactor: 2, version: 2),
        RatchetViolationCode.calculationMethodChanged,
      );
    });

    test('different contract id', () {
      expectRejected(
        buildContract(id: 'contract-2', version: 2),
        RatchetViolationCode.contractIdChanged,
      );
    });

    test('version replay and version skip', () {
      expectRejected(
        signed.copyWith(strictness: 4, version: 1),
        RatchetViolationCode.versionNotMonotonic,
      );
      expectRejected(
        signed.copyWith(strictness: 4, version: 3),
        RatchetViolationCode.versionNotMonotonic,
      );
    });

    test('all violations are reported together', () {
      final DisciplineContract candidate = buildContract(
        goal: 'Easier',
        gamingLimitMinutes: 120,
        strictness: 1,
        blockedApps: const <String>{},
        version: 2,
      );
      final RatchetResult result = validateTightening(signed, candidate);
      expect(result.violations.length, greaterThanOrEqualTo(4));
    });

    test('gaming apps: add allowed, remove/swap rejected', () {
      expect(
        isLegalTightening(
          signed,
          signed.copyWith(
            gamingApps: <String>{...signed.gamingApps, 'com.example.chess'},
            version: 2,
          ),
        ),
        isTrue,
      );
      expectRejected(
        signed.copyWith(gamingApps: const <String>{}, version: 2),
        RatchetViolationCode.gamingAppRemoved,
      );
      expectRejected(
        signed.copyWith(
          gamingApps: const <String>{'com.example.other'},
          version: 2,
        ),
        RatchetViolationCode.gamingAppRemoved,
      );
    });

    test('weekly gaming cap: lower allowed, raise rejected', () {
      // Base weekly cap below the daily * 7 ceiling (30 * 7 = 210), so a
      // raise is a real candidate value, not clamped back to the ceiling.
      final DisciplineContract base = buildContract(
        gamingWeeklyLimitMinutes: 180,
      );
      expect(
        isLegalTightening(
          base,
          base.copyWith(gamingWeeklyLimitMinutes: 150, version: 2),
        ),
        isTrue,
      );
      final RatchetResult raised = validateTightening(
        base,
        base.copyWith(gamingWeeklyLimitMinutes: 181, version: 2),
      );
      expect(raised.isRejected, isTrue, reason: '$raised');
      expect(
        raised.violations.map((RatchetViolation v) => v.code),
        contains(RatchetViolationCode.gamingWeeklyLimitIncreased),
      );
      // At the ceiling, asking for more clamps to daily * 7: no weakening
      // is ever constructed.
      expect(signed.gamingWeeklyLimitMinutes, 210);
      expect(
        signed
            .copyWith(gamingWeeklyLimitMinutes: 211, version: 2)
            .gamingWeeklyLimitMinutes,
        210,
      );
    });

    test('short-video block: on allowed, off rejected', () {
      expect(
        isLegalTightening(
          signed,
          signed.copyWith(blockShortVideo: true, version: 2),
        ),
        isTrue,
      );
      final DisciplineContract on = buildContract(
        blockShortVideo: true,
        version: 2,
      );
      final RatchetResult result = validateTightening(
        on,
        on.copyWith(blockShortVideo: false, version: 3),
      );
      expect(result.isRejected, isTrue);
      expect(
        result.violations.map((RatchetViolation v) => v.code),
        contains(RatchetViolationCode.shortVideoBlockDisabled),
      );
    });
    test('scroll plan: stricter allowed, weaker rejected', () {
      final DisciplineContract curious = signed.copyWith(
        blockShortVideo: true,
        scrollPlan: ScrollPlan.curious,
        version: 2,
      );
      expect(
        isLegalTightening(
          curious,
          curious.copyWith(scrollPlan: ScrollPlan.blockAll, version: 3),
        ),
        isTrue,
      );
      final RatchetResult result = validateTightening(
        curious.copyWith(scrollPlan: ScrollPlan.oneReel, version: 3),
        curious.copyWith(version: 4),
      );
      expect(result.isRejected, isTrue);
      expect(
        result.violations.map((RatchetViolation v) => v.code),
        contains(RatchetViolationCode.scrollPlanWeakened),
      );
    });
    test('blocked websites: add allowed, remove rejected', () {
      expect(
        normalizeBlockedWebsite('https://www.YouTube.com/shorts/'),
        'youtube.com/shorts',
      );
      expect(normalizeBlockedWebsite('not a site'), isNull);
      final DisciplineContract withSite = signed.copyWith(
        blockedWebsites: <String>{'youtube.com/shorts'},
        version: 2,
      );
      expect(isLegalTightening(signed, withSite), isTrue);
      final RatchetResult result = validateTightening(
        withSite,
        withSite.copyWith(blockedWebsites: <String>{}, version: 3),
      );
      expect(
        result.violations.map((RatchetViolation v) => v.code),
        contains(RatchetViolationCode.blockedWebsiteRemoved),
      );
    });
    test('daily reels + social limits: lower allowed, raise rejected', () {
      final DisciplineContract capped = signed.copyWith(
        reelsDailyLimit: 20,
        socialDailyLimitMinutes: 60,
        version: 2,
      );
      expect(isLegalTightening(signed, capped), isTrue);
      expect(
        isLegalTightening(
          capped,
          capped.copyWith(reelsDailyLimit: 10, version: 3),
        ),
        isTrue,
      );
      final RatchetResult raised = validateTightening(
        capped,
        capped.copyWith(reelsDailyLimit: 50, version: 3),
      );
      expect(
        raised.violations.map((RatchetViolation v) => v.code),
        contains(RatchetViolationCode.reelsDailyLimitIncreased),
      );
      final RatchetResult removed = validateTightening(
        capped,
        capped.copyWith(socialDailyLimitMinutes: 0, version: 3),
      );
      expect(
        removed.violations.map((RatchetViolation v) => v.code),
        contains(RatchetViolationCode.socialDailyLimitIncreased),
      );
    });
    test('unlock task: harder allowed, weaker rejected', () {
      final DisciplineContract math = signed.copyWith(
        unlockTask: UnlockTask.math,
        version: 2,
      );
      expect(isLegalTightening(signed, math), isTrue);
      final RatchetResult result = validateTightening(
        math,
        math.copyWith(unlockTask: UnlockTask.none, version: 3),
      );
      expect(
        result.violations.map((RatchetViolation v) => v.code),
        contains(RatchetViolationCode.unlockTaskWeakened),
      );
    });
  });

  group('my lock time overlap warnings', () {
    test('prayer, deep work and night overlaps warn cleanly', () {
      final List<String> warnings = customLockOverlapWarnings(
        BlockWindow(startMinute: 0, endMinute: 60, label: 'My lock time'),
        deepWorkBlocks: <DeepWorkBlock>[
          DeepWorkBlock(startMinute: 30, durationMinutes: 60),
        ],
        anchorWindows: <(String, BlockWindow)>[
          ('Fajr', BlockWindow(startMinute: 45, endMinute: 90, label: 'Fajr')),
        ],
      );
      expect(warnings.length, 3);
      expect(warnings.first, contains('Prayer lock wins'));
    });

    test('shrinking my lock time is rejected', () {
      final DisciplineContract signed = buildContract(
        customLockWindows: <BlockWindow>[
          BlockWindow(startMinute: 19 * 60, endMinute: 20 * 60),
        ],
      );
      final DisciplineContract candidate = signed.copyWith(
        customLockWindows: const <BlockWindow>[],
        version: 2,
      );
      final RatchetResult result = validateTightening(signed, candidate);
      expect(result.isRejected, isTrue);
      expect(
        result.violations.map((RatchetViolation v) => v.code),
        contains(RatchetViolationCode.customLockCoverageReduced),
      );
    });
  });
}
