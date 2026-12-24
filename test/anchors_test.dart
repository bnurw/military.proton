import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:military_proton/domain/anchors.dart';
import 'package:military_proton/domain/contract.dart';
import 'package:military_proton/domain/deep_work.dart';

import 'test_contract.dart';

void main() {
  // Dhaka, Bangladesh: 23.8103 N, 90.4125 E, UTC+6 (no DST).
  group('solar core sanity (Dhaka)', () {
    test('winter sunrise/sunset/noon in expected ranges', () {
      final SolarTimes solar = solarTimes(
        date: DateTime.utc(2026, 12, 24),
        latitude: 23.8103,
        longitude: 90.4125,
        timezoneOffsetMinutes: 360,
      );
      // Real Dhaka 24 Dec: sunrise ~06:38, sunset ~17:18, noon ~11:58.
      expect(solar.sunriseMinute, inInclusiveRange(385, 410));
      expect(solar.sunsetMinute, inInclusiveRange(1025, 1050));
      expect(solar.solarNoonMinute, inInclusiveRange(705, 730));
      expect(solar.usedPolarFallback, isFalse);
    });

    test('summer day is longer than winter day', () {
      final SolarTimes summer = solarTimes(
        date: DateTime.utc(2026, 6, 21),
        latitude: 23.8103,
        longitude: 90.4125,
        timezoneOffsetMinutes: 360,
      );
      final SolarTimes winter = solarTimes(
        date: DateTime.utc(2026, 12, 24),
        latitude: 23.8103,
        longitude: 90.4125,
        timezoneOffsetMinutes: 360,
      );
      expect(
        summer.sunsetMinute - summer.sunriseMinute,
        greaterThan(winter.sunsetMinute - winter.sunriseMinute),
      );
      // Real Dhaka 21 Jun: sunrise ~05:12, sunset ~18:48.
      expect(summer.sunriseMinute, inInclusiveRange(300, 325));
      expect(summer.sunsetMinute, inInclusiveRange(1115, 1140));
    });

    test('polar day falls back deterministically', () {
      final SolarTimes solar = solarTimes(
        date: DateTime.utc(2026, 6, 21),
        latitude: 80,
        longitude: 0,
        timezoneOffsetMinutes: 0,
      );
      expect(solar.usedPolarFallback, isTrue);
      expect(solar.sunriseMinute, 360);
      expect(solar.sunsetMinute, 1080);
    });
  });

  group('Islamic anchors', () {
    test('five prayers in chronological order with sane times', () {
      final AnchorSchedule schedule =
          scheduleFor(buildContract(), DateTime.utc(2026, 12, 24));
      final Anchor fajr = schedule.byId('fajr')!;
      final Anchor dhuhr = schedule.byId('dhuhr')!;
      final Anchor asr = schedule.byId('asr')!;
      final Anchor maghrib = schedule.byId('maghrib')!;
      final Anchor isha = schedule.byId('isha')!;
      // Dhaka 24 Dec approximations: Fajr ~05:17, Dhuhr ~11:58,
      // Asr ~14:58, Maghrib ~17:18, Isha ~18:34 (MWL).
      expect(fajr.minuteOfDay, inInclusiveRange(300, 335));
      expect(dhuhr.minuteOfDay, inInclusiveRange(705, 730));
      expect(asr.minuteOfDay, inInclusiveRange(880, 915));
      expect(maghrib.minuteOfDay, inInclusiveRange(1025, 1050));
      expect(isha.minuteOfDay, inInclusiveRange(1095, 1130));
      expect(fajr.minuteOfDay, lessThan(schedule.sunriseMinute));
      expect(maghrib.minuteOfDay, schedule.sunsetMinute);
      expect(
        <int>[
          fajr.minuteOfDay,
          dhuhr.minuteOfDay,
          asr.minuteOfDay,
          maghrib.minuteOfDay,
          isha.minuteOfDay,
        ],
        orderedEquals(
          <int>[
            fajr.minuteOfDay,
            dhuhr.minuteOfDay,
            asr.minuteOfDay,
            maghrib.minuteOfDay,
            isha.minuteOfDay,
          ]..sort(),
        ),
      );
    });

    test('Karachi Isha is later than MWL Isha; Fajr identical', () {
      final DateTime date = DateTime.utc(2026, 12, 24);
      final AnchorSchedule mwl = scheduleFor(buildContract(), date);
      final AnchorSchedule karachi = scheduleFor(
        buildContract(islamicMethod: IslamicCalculationMethod.karachi),
        date,
      );
      expect(
        karachi.byId('isha')!.minuteOfDay,
        greaterThan(mwl.byId('isha')!.minuteOfDay),
      );
      expect(karachi.byId('fajr')!.minuteOfDay, mwl.byId('fajr')!.minuteOfDay);
    });

    test('Hanafi Asr is later than majority Asr', () {
      final DateTime date = DateTime.utc(2026, 12, 24);
      final AnchorSchedule majority = scheduleFor(buildContract(), date);
      final AnchorSchedule hanafi =
          scheduleFor(buildContract(asrShadowFactor: 2), date);
      expect(
        hanafi.byId('asr')!.minuteOfDay,
        greaterThan(majority.byId('asr')!.minuteOfDay),
      );
    });

    test("Friday has Jumu'ah instead of Dhuhr", () {
      // 2026-12-25 is a Friday.
      final AnchorSchedule schedule =
          scheduleFor(buildContract(), DateTime.utc(2026, 12, 25));
      expect(schedule.byId('jumuah'), isNotNull);
      expect(schedule.byId('dhuhr'), isNull);
      expect(schedule.flags, contains('jumuah'));
    });

    test('Ramadan mode adds Suhoor before Fajr and Iftar at Maghrib', () {
      final AnchorSchedule schedule = scheduleFor(
        buildContract(seasonalObservance: true),
        // FA-04: Ramadan is calendar-derived (Hijri month 9), not
        // flag-created year-round.
        DateTime.utc(2026, 2, 20),
      );
      expect(schedule.flags, contains('ramadan'));
      expect(
        schedule.byId('suhoor')!.minuteOfDay,
        schedule.byId('fajr')!.minuteOfDay - 60,
      );
      expect(
        schedule.byId('iftar')!.minuteOfDay,
        schedule.byId('maghrib')!.minuteOfDay,
      );
    });

    test('locked per-anchor offsets shift only that anchor', () {
      final DateTime date = DateTime.utc(2026, 12, 24);
      final AnchorSchedule base = scheduleFor(buildContract(), date);
      final AnchorSchedule shifted = scheduleFor(
        buildContract(
          anchorOffsetsMinutes: const <String, int>{'fajr': -10},
        ),
        date,
      );
      expect(
        shifted.byId('fajr')!.minuteOfDay,
        base.byId('fajr')!.minuteOfDay - 10,
      );
      expect(
        shifted.byId('isha')!.minuteOfDay,
        base.byId('isha')!.minuteOfDay,
      );
    });
  });

  group('other faith modes', () {
    test('Hindu: Brahma Muhurta is 96 minutes before sunrise', () {
      final AnchorSchedule schedule = scheduleFor(
        buildContract(faithMode: FaithMode.hindu, seasonalObservance: true),
        DateTime.utc(2026, 12, 24),
      );
      expect(
        schedule.byId('brahma_muhurta')!.minuteOfDay,
        schedule.sunriseMinute - 96,
      );
      expect(
        schedule.byId('morning_aarti')!.minuteOfDay,
        schedule.sunriseMinute,
      );
      expect(
        schedule.byId('evening_aarti')!.minuteOfDay,
        schedule.sunsetMinute - 15,
      );
      expect(schedule.flags, contains('fasting'));
    });

    test('Christian: Sunday Sabbath and Lent flags', () {
      // 2026-03-01 is a Sunday inside Lent (Easter 2026-04-05).
      final AnchorSchedule schedule = scheduleFor(
        buildContract(
          faithMode: FaithMode.christian,
          seasonalObservance: true,
        ),
        DateTime.utc(2026, 3),
      );
      // Dawn/dusk prayer is clock-locked 06:00 / 18:00 (backend rule).
      expect(schedule.byId('morning_prayer')!.minuteOfDay, 6 * 60);
      expect(schedule.byId('evening_prayer')!.minuteOfDay, 18 * 60);
      expect(schedule.byId('sabbath'), isNotNull);
      expect(schedule.flags, containsAll(<String>['sabbath', 'lent']));
      final AnchorSchedule weekday = scheduleFor(
        buildContract(faithMode: FaithMode.christian),
        DateTime.utc(2026, 12, 24),
      );
      expect(weekday.byId('sabbath'), isNull);
    });

    test('Buddhist/Universal: sunrise/sunset meditation + digital fast', () {
      final AnchorSchedule schedule = scheduleFor(
        buildContract(
          faithMode: FaithMode.buddhistUniversal,
          seasonalObservance: true,
        ),
        DateTime.utc(2026, 12, 24),
      );
      expect(
        schedule.byId('sunrise_meditation')!.minuteOfDay,
        schedule.sunriseMinute,
      );
      expect(
        schedule.byId('sunset_meditation')!.minuteOfDay,
        schedule.sunsetMinute - 30,
      );
      expect(schedule.byId('digital_fast'), isNotNull);
      expect(schedule.flags, contains('digital_fast'));
    });

    test('schedule is deterministic for same contract and date', () {
      final DisciplineContract contract = buildContract();
      final AnchorSchedule a =
          scheduleFor(contract, DateTime.utc(2026, 12, 24));
      final AnchorSchedule b =
          scheduleFor(contract, DateTime.utc(2026, 12, 24));
      expect(a.anchors, b.anchors);
    });
  });

  group('anchored deep work', () {
    test('placement is deterministic and inside a spiritual window', () {
      final DisciplineContract contract = buildContract();
      final DateTime date = DateTime.utc(2026, 12, 24);
      final List<PlacedDeepWork> placed =
          generateAnchoredDeepWork(contract, date);
      final List<PlacedDeepWork> again =
          generateAnchoredDeepWork(contract, date);
      expect(placed.length, 1);
      expect(placed.first.startMinute, again.first.startMinute);
      expect(placed.first.durationMinutes, 90);
      expect(placed.first.truncated, isFalse);
      // The block must not overlap any anchor minute.
      final AnchorSchedule schedule = scheduleFor(contract, date);
      final Set<int> anchorMinutes = schedule.anchors
          .map((Anchor anchor) => anchor.minuteOfDay)
          .toSet();
      for (int i = 0; i < placed.first.durationMinutes; i++) {
        expect(
          anchorMinutes.contains(
            normaliseMinute(placed.first.startMinute + i),
          ),
          isFalse,
        );
      }
    });

    test('oversized block truncates deterministically to largest window', () {
      final DisciplineContract contract = buildContract(
        deepWorkBlocks: <DeepWorkBlock>[
          DeepWorkBlock(startMinute: 9 * 60, durationMinutes: 720),
        ],
      );
      final List<PlacedDeepWork> placed =
          generateAnchoredDeepWork(contract, DateTime.utc(2026, 12, 24));
      expect(placed.first.truncated, isTrue);
      expect(placed.first.durationMinutes, lessThan(720));
    });
  });

  group('shared golden fixtures (spec/anchor-fixtures.json)', () {
    // Single fixture source shared with the backend anchor engine
    // (supabase/functions/_shared/anchors.ts). Schema:
    // {"tolerance_minutes": 6, "cases": [{"id": .., "city": ..,
    //   "input": {"faithMode": "islam"|"hinduism"|"christianity"|
    //     "buddhism"|"universal", "dateLocal": "2026-12-24",
    //     "timezone": "Asia/Dhaka", "timezoneOffsetMinutes": 360,
    //     "lat": .., "lng": ..,
    //     "config": {"islamMethod": "karachi", "asrFactor": 2,
    //                "fasting": true, "digitalFast": true}},
    //   "expected": [{"anchor_name": "fajr", "start_local": "05:17",
    //                 "is_required": true, ...}]}],
    //  "deep_work_cases": [...]}
    // deep_work_cases are backend-placement fixtures (anchor-ref rules);
    // the Dart placement algorithm is covered by its own group above.
    test('client matches backend fixtures', () {
      final File file = File('spec/anchor-fixtures.json');
      expect(
        file.existsSync(),
        isTrue,
        reason: 'spec/anchor-fixtures.json must exist in the repo',
      );
      final Map<String, Object?> root =
          jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
      final int tolerance = (root['tolerance_minutes']! as num).toInt();
      final List<Object?> cases = root['cases']! as List<Object?>;
      expect(cases, isNotEmpty, reason: 'fixture file has no cases');

      FaithMode faithModeOf(String wire) {
        switch (wire) {
          case 'islam':
            return FaithMode.islam;
          case 'hinduism':
            return FaithMode.hindu;
          case 'christianity':
            return FaithMode.christian;
          case 'buddhism':
          case 'universal':
            return FaithMode.buddhistUniversal;
          default:
            throw StateError('Unknown fixture faithMode: $wire');
        }
      }

      int parseLocal(String hhmm) {
        final List<String> parts = hhmm.split(':');
        return int.parse(parts[0]) * 60 + int.parse(parts[1]);
      }

      for (final Object? rawCase in cases) {
        final Map<String, Object?> fixture =
            rawCase! as Map<String, Object?>;
        final Map<String, Object?> input =
            fixture['input']! as Map<String, Object?>;
        final Map<String, Object?> config =
            (input['config'] as Map<String, Object?>?) ??
                const <String, Object?>{};
        final DisciplineContract contract = buildContract(
          faithMode: faithModeOf(input['faithMode']! as String),
          latitude: (input['lat']! as num).toDouble(),
          longitude: (input['lng']! as num).toDouble(),
          timezoneId: input['timezone']! as String,
          timezoneOffsetMinutes:
              (input['timezoneOffsetMinutes']! as num).toInt(),
          islamicMethod: IslamicCalculationMethod.fromWireName(
            (config['islamMethod'] as String?) ?? 'mwl',
          ),
          asrShadowFactor: ((config['asrFactor'] as num?) ?? 1).toInt(),
          seasonalObservance: config['fasting'] == true ||
              config['digitalFast'] == true,
        );
        final DateTime date = DateTime.parse(input['dateLocal']! as String);
        final AnchorSchedule schedule = scheduleFor(contract, date);
        final List<Object?> expected = fixture['expected']! as List<Object?>;
        expect(expected, isNotEmpty, reason: '${fixture['id']} is empty');
        for (final Object? rawExpected in expected) {
          final Map<String, Object?> entry =
              rawExpected! as Map<String, Object?>;
          final String anchorName = entry['anchor_name']! as String;
          if (anchorName.startsWith('deep_work')) {
            // Backend anchor-ref placement fixture; Dart placement is
            // covered by deep-work tests (spec/deep-work.md).
            continue;
          }
          final Anchor? anchor = schedule.byId(anchorName);
          expect(
            anchor,
            isNotNull,
            reason: 'fixture ${fixture['id']} missing anchor $anchorName',
          );
          expect(
            anchor!.isRequired,
            entry['is_required'],
            reason:
                '${fixture['id']} $anchorName isRequired drifted from '
                'the backend registry',
          );
          final int expectedMinute =
              parseLocal(entry['start_local']! as String);
          int diff = (anchor.minuteOfDay - expectedMinute).abs();
          if (diff > minutesPerDay ~/ 2) {
            diff = minutesPerDay - diff;
          }
          expect(
            diff,
            lessThanOrEqualTo(tolerance),
            reason:
                '${fixture['id']} $anchorName: got ${anchor.timeLabel}, '
                'expected ${entry['start_local']} (±$tolerance)',
          );
        }
      }
    });
  });
}
