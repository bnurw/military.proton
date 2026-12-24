/// Wave-2 faith-engine tests: FA-03 (IANA DST), FA-04 (seasonal
/// calendar semantics), FA-05 (single deep-work algorithm),
/// FA-06 (polar/midnight guards), FA-07 (anchor window ends).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:military_proton/domain/anchors.dart';
import 'package:military_proton/domain/contract.dart';
import 'package:military_proton/domain/deep_work.dart';
import 'package:military_proton/domain/timezone.dart';

import 'test_contract.dart';

void main() {
  group('FA-03 IANA timezone engine', () {
    test('known zones are recognised, unknown zones are not', () {
      for (final String zone in <String>[
        'America/New_York',
        'America/Chicago',
        'America/Denver',
        'America/Los_Angeles',
        'America/Toronto',
        'Europe/London',
        'Europe/Berlin',
        'Europe/Paris',
        'Australia/Sydney',
        'Pacific/Auckland',
        'Asia/Dhaka',
        'Asia/Karachi',
        'Asia/Kolkata',
        'Asia/Dubai',
        'Asia/Singapore',
        'UTC',
      ]) {
        expect(isKnownZone(zone), isTrue, reason: zone);
      }
      expect(isKnownZone('Europe/Oslo'), isFalse);
      expect(isKnownZone('Mars/Olympus'), isFalse);
    });

    test('New York DST transition days 2026', () {
      // Spring forward: 2026-03-08 02:00 EST = 07:00 UTC.
      expect(
        offsetMinutesFor('America/New_York', DateTime.utc(2026, 3, 8, 6, 59)),
        -300,
      );
      expect(
        offsetMinutesFor('America/New_York', DateTime.utc(2026, 3, 8, 7)),
        -240,
      );
      // Fall back: 2026-11-01 02:00 EDT = 06:00 UTC.
      expect(
        offsetMinutesFor('America/New_York', DateTime.utc(2026, 11, 1, 5, 59)),
        -240,
      );
      expect(
        offsetMinutesFor('America/New_York', DateTime.utc(2026, 11, 1, 6)),
        -300,
      );
      // Whole local transition days resolve to the new offset.
      expect(
        offsetMinutesForLocalDate(
          'America/New_York',
          DateTime.utc(2026, 3, 8),
        ),
        -240,
      );
      expect(
        offsetMinutesForLocalDate(
          'America/New_York',
          DateTime.utc(2026, 11, 1),
        ),
        -300,
      );
    });

    test('other North American zones follow the same rule', () {
      final DateTime summer = DateTime.utc(2026, 7, 1, 12);
      final DateTime winter = DateTime.utc(2026, 1, 15, 12);
      expect(offsetMinutesFor('America/Toronto', summer), -240);
      expect(offsetMinutesFor('America/Chicago', summer), -300);
      expect(offsetMinutesFor('America/Chicago', winter), -360);
      expect(offsetMinutesFor('America/Denver', summer), -360);
      expect(offsetMinutesFor('America/Denver', winter), -420);
      expect(offsetMinutesFor('America/Los_Angeles', summer), -420);
      expect(offsetMinutesFor('America/Los_Angeles', winter), -480);
    });

    test('London and Berlin DST transition days 2026', () {
      // EU rule: last Sunday of March / October, 01:00 UTC.
      expect(
        offsetMinutesFor('Europe/London', DateTime.utc(2026, 3, 29, 0, 59)),
        0,
      );
      expect(
        offsetMinutesFor('Europe/London', DateTime.utc(2026, 3, 29, 1)),
        60,
      );
      expect(
        offsetMinutesFor('Europe/London', DateTime.utc(2026, 10, 25, 0, 59)),
        60,
      );
      expect(
        offsetMinutesFor('Europe/London', DateTime.utc(2026, 10, 25, 1)),
        0,
      );
      expect(
        offsetMinutesFor('Europe/Berlin', DateTime.utc(2026, 3, 29, 1)),
        120,
      );
      expect(
        offsetMinutesFor('Europe/Paris', DateTime.utc(2026, 12, 24, 12)),
        60,
      );
    });

    test('Sydney and Auckland southern-hemisphere DST', () {
      // Sydney DST ends 2026-04-05 03:00 AEDT = 2026-04-04 16:00 UTC,
      // starts 2026-10-04 02:00 AEST = 2026-10-03 16:00 UTC.
      expect(
        offsetMinutesFor('Australia/Sydney', DateTime.utc(2026, 4, 4, 15, 59)),
        660,
      );
      expect(
        offsetMinutesFor('Australia/Sydney', DateTime.utc(2026, 4, 4, 16)),
        600,
      );
      expect(
        offsetMinutesFor('Australia/Sydney', DateTime.utc(2026, 10, 3, 16)),
        660,
      );
      // Auckland DST starts 2026-09-27 02:00 NZST = 2026-09-26
      // 14:00 UTC, ends 2026-04-05 03:00 NZDT = 2026-04-04 14:00 UTC.
      expect(
        offsetMinutesFor('Pacific/Auckland', DateTime.utc(2026, 9, 26, 14)),
        780,
      );
      expect(
        offsetMinutesFor('Pacific/Auckland', DateTime.utc(2026, 4, 4, 14)),
        720,
      );
      expect(
        offsetMinutesFor('Pacific/Auckland', DateTime.utc(2026, 1, 15, 12)),
        780,
      );
    });

    test('Dhaka and other fixed zones never move', () {
      for (final DateTime instant in <DateTime>[
        DateTime.utc(2026, 1, 15, 12),
        DateTime.utc(2026, 3, 29, 12),
        DateTime.utc(2026, 7, 1, 12),
        DateTime.utc(2026, 12, 24, 12),
      ]) {
        expect(offsetMinutesFor('Asia/Dhaka', instant), 360);
        expect(offsetMinutesFor('Asia/Karachi', instant), 300);
        expect(offsetMinutesFor('Asia/Kolkata', instant), 330);
        expect(offsetMinutesFor('Asia/Dubai', instant), 240);
        expect(offsetMinutesFor('Asia/Singapore', instant), 480);
        expect(offsetMinutesFor('UTC', instant), 0);
      }
    });

    test('unknown zone uses the fixed fallback offset', () {
      expect(
        offsetMinutesFor(
          'Europe/Oslo',
          DateTime.utc(2026, 6, 21, 12),
          fallbackOffsetMinutes: 120,
        ),
        120,
      );
    });

    test('schedule uses the offset in force, not the signing offset', () {
      // Signed in winter (offset -300 locked); a July schedule must
      // still use EDT, so Dhuhr lands near 13:00 local, not 12:00.
      final DisciplineContract contract = buildContract(
        timezoneId: 'America/New_York',
        timezoneOffsetMinutes: -300,
        latitude: 40.7128,
        longitude: -74.006,
      );
      final AnchorSchedule summer =
          scheduleFor(contract, DateTime.utc(2026, 7, 1));
      expect(
        summer.byId('dhuhr')!.minuteOfDay,
        inInclusiveRange(12 * 60 + 45, 13 * 60 + 15),
      );
    });
  });

  group('FA-04 seasonal calendar semantics', () {
    test('seasonal flag never creates Suhoor/Iftar outside Ramadan', () {
      // 2026-12-24 is not Ramadan.
      final AnchorSchedule schedule = scheduleFor(
        buildContract(seasonalObservance: true),
        DateTime.utc(2026, 12, 24),
      );
      expect(schedule.byId('suhoor'), isNull);
      expect(schedule.byId('iftar'), isNull);
      expect(schedule.flags, isNot(contains('ramadan')));
    });

    test('Ramadan anchors exist in Hijri month 9 without the flag', () {
      // 2026-02-20 is in Ramadan (golden fixture) and a Friday.
      final AnchorSchedule schedule = scheduleFor(
        buildContract(seasonalObservance: false),
        DateTime.utc(2026, 2, 20),
      );
      expect(schedule.byId('suhoor'), isNotNull);
      expect(schedule.byId('iftar'), isNotNull);
      expect(schedule.flags, contains('ramadan'));
      expect(
        schedule.byId('suhoor')!.absoluteEndMinute,
        schedule.byId('fajr')!.absoluteStartMinute,
      );
    });

    test('Lent fast only inside computus Lent, flag enables it', () {
      final DisciplineContract christian = buildContract(
        faithMode: FaithMode.christian,
        seasonalObservance: true,
      );
      // 2026-03-02 is inside Lent (Easter 2026-04-05).
      final AnchorSchedule lent =
          scheduleFor(christian, DateTime.utc(2026, 3, 2));
      expect(lent.byId('lent_fast'), isNotNull);
      expect(lent.flags, contains('lent'));
      // Outside Lent the flag alone creates nothing.
      final AnchorSchedule december =
          scheduleFor(christian, DateTime.utc(2026, 12, 24));
      expect(december.byId('lent_fast'), isNull);
      expect(december.flags, isNot(contains('lent')));
      // Flag off inside Lent: calendar flag remains, anchor absent.
      final AnchorSchedule noFlag = scheduleFor(
        buildContract(faithMode: FaithMode.christian),
        DateTime.utc(2026, 3, 2),
      );
      expect(noFlag.byId('lent_fast'), isNull);
      expect(noFlag.flags, contains('lent'));
    });
  });

  group('FA-05 single deep-work algorithm', () {
    test('clock block placed at its locked start', () {
      final List<PlacedDeepWork> placed = generateAnchoredDeepWork(
        buildContract(),
        DateTime.utc(2026, 12, 24),
      );
      expect(placed, hasLength(1));
      expect(placed.single.startMinute, 9 * 60);
      expect(placed.single.durationMinutes, 90);
      expect(placed.single.truncated, isFalse);
    });

    test('anchor-ref placement matches the TS rule', () {
      final AnchorSchedule schedule =
          scheduleFor(buildContract(), DateTime.utc(2026, 12, 24));
      final List<PlacedDeepWork> placed = generateDeepWorkBlocks(
        schedule,
        const <DeepWorkRule>[
          DeepWorkRule(
            label: 'Morning deep work',
            windowStartAnchor: 'fajr+90',
            windowEndAnchor: 'dhuhr-30',
            dailyLimitMinutes: 120,
          ),
          DeepWorkRule(
            label: 'Clock block',
            windowStartAnchor: 'clock:09:00',
            windowEndAnchor: 'clock:10:30',
          ),
        ],
      );
      expect(placed, hasLength(2));
      expect(
        placed.first.absoluteStartMinute,
        schedule.byId('fajr')!.absoluteStartMinute + 90,
      );
      expect(placed.first.durationMinutes, 120);
      expect(placed.last.startMinute, 9 * 60);
      expect(placed.last.durationMinutes, 90);
    });

    test('overlapping blocks never overlap', () {
      final DisciplineContract contract = buildContract(
        deepWorkBlocks: <DeepWorkBlock>[
          DeepWorkBlock(startMinute: 9 * 60, durationMinutes: 60),
          DeepWorkBlock(startMinute: 9 * 60, durationMinutes: 60),
        ],
      );
      final List<PlacedDeepWork> placed =
          generateAnchoredDeepWork(contract, DateTime.utc(2026, 12, 24));
      expect(placed, hasLength(2));
      expect(placed.first.startMinute, 9 * 60);
      expect(
        placed.last.absoluteStartMinute,
        greaterThanOrEqualTo(placed.first.absoluteEndMinute),
      );
      expect(placed.last.startMinute, 10 * 60);
    });

    test('anchor collision truncates at the next anchor window', () {
      final AnchorSchedule schedule =
          scheduleFor(buildContract(), DateTime.utc(2026, 12, 24));
      final List<PlacedDeepWork> placed = generateDeepWorkBlocks(
        schedule,
        const <DeepWorkRule>[
          DeepWorkRule(
            label: 'Collision',
            windowStartAnchor: 'minute:600',
            windowEndAnchor: 'minute:1439',
          ),
        ],
      );
      expect(placed.single.startMinute, 600);
      expect(
        placed.single.absoluteEndMinute,
        schedule.byId('dhuhr')!.absoluteStartMinute,
      );
      expect(placed.single.truncated, isTrue);
    });

    test('start inside an anchor window shifts to its end', () {
      final AnchorSchedule schedule =
          scheduleFor(buildContract(), DateTime.utc(2026, 12, 24));
      final Anchor fajr = schedule.byId('fajr')!;
      final List<PlacedDeepWork> placed = generateDeepWorkBlocks(
        schedule,
        <DeepWorkRule>[
          DeepWorkRule(
            label: 'Early',
            windowStartAnchor: 'minute:${fajr.minuteOfDay + 10}',
            windowEndAnchor: 'minute:${fajr.minuteOfDay + 70}',
          ),
        ],
      );
      expect(placed.single.absoluteStartMinute, fajr.absoluteEndMinute);
      expect(placed.single.durationMinutes, 60);
    });

    test('Sabbath: no deep work on Christian Sunday', () {
      final DisciplineContract christian =
          buildContract(faithMode: FaithMode.christian);
      // 2026-12-27 is a Sunday; 2026-12-28 is a Monday.
      expect(
        generateAnchoredDeepWork(christian, DateTime.utc(2026, 12, 27)),
        isEmpty,
      );
      expect(
        generateAnchoredDeepWork(christian, DateTime.utc(2026, 12, 28)),
        hasLength(1),
      );
    });
  });

  group('FA-06 polar and midnight guards', () {
    DisciplineContract tromso(int offset) {
      return buildContract(
        timezoneId: 'Europe/Oslo',
        timezoneOffsetMinutes: offset,
        latitude: 69.6492,
        longitude: 18.9553,
        islamicMethod: IslamicCalculationMethod.karachi,
        asrShadowFactor: 2,
      );
    }

    for (final (DateTime polarDate, int polarOffset) in <(DateTime, int)>[
      (DateTime.utc(2026, 6, 21), 120),
      (DateTime.utc(2026, 12, 21), 60),
    ]) {
      test('Tromso polar fallback $polarDate', () {
        final AnchorSchedule schedule =
            scheduleFor(tromso(polarOffset), polarDate);
        expect(schedule.flags, contains('polar_fallback'));
        expect(schedule.sunriseMinute, 360);
        expect(schedule.sunsetMinute, 1080);
        expect(schedule.solarNoonMinute, 720);
        expect(schedule.byId('fajr')!.minuteOfDay, 144);
        expect(schedule.byId('isha')!.minuteOfDay, 21 * 60 + 36);
        for (final Anchor anchor in schedule.anchors) {
          expect(
            anchor.absoluteEndMinute,
            greaterThan(anchor.absoluteStartMinute),
            reason: anchor.id,
          );
        }
        final List<int> starts = schedule.anchors
            .map((Anchor anchor) => anchor.absoluteStartMinute)
            .toList();
        expect(starts, orderedEquals(List<int>.of(starts)..sort()));
      });
    }

    test('Isha window crossing midnight keeps ordering and end', () {
      // London summer: Isha late evening, window ends past midnight.
      final DisciplineContract contract = buildContract(
        timezoneId: 'Europe/London',
        timezoneOffsetMinutes: 0,
        latitude: 51.5074,
        longitude: -0.1278,
      );
      final AnchorSchedule schedule =
          scheduleFor(contract, DateTime.utc(2026, 6, 21));
      final Anchor isha = schedule.byId('isha')!;
      final Anchor maghrib = schedule.byId('maghrib')!;
      expect(
        isha.absoluteStartMinute,
        greaterThan(maghrib.absoluteStartMinute),
      );
      expect(isha.absoluteEndMinute, greaterThan(isha.absoluteStartMinute));
      expect(schedule.anchors.last.id, 'isha');
      for (final Anchor anchor in schedule.anchors) {
        expect(
          anchor.absoluteEndMinute,
          greaterThan(anchor.absoluteStartMinute),
          reason: anchor.id,
        );
      }
    });

    test('no end before start across latitudes and seasons', () {
      for (final double latitude in <double>[-70, -45, 0, 45, 65, 80]) {
        for (final DateTime date in <DateTime>[
          DateTime.utc(2026, 1, 15),
          DateTime.utc(2026, 4, 15),
          DateTime.utc(2026, 6, 21),
          DateTime.utc(2026, 12, 21),
        ]) {
          final AnchorSchedule schedule = scheduleFor(
            buildContract(latitude: latitude, longitude: 0),
            date,
          );
          for (final Anchor anchor in schedule.anchors) {
            expect(
              anchor.absoluteEndMinute,
              greaterThan(anchor.absoluteStartMinute),
              reason: '${anchor.id} lat=$latitude date=$date',
            );
          }
          expect(
            schedule.sunsetDayOffset * minutesPerDay + schedule.sunsetMinute,
            greaterThan(
              schedule.sunriseDayOffset * minutesPerDay +
                  schedule.sunriseMinute,
            ),
            reason: 'sunset after sunrise lat=$latitude date=$date',
          );
        }
      }
    });
  });

  group('FA-07 anchor window ends', () {
    test('windows match the backend registry durations', () {
      final AnchorSchedule schedule =
          scheduleFor(buildContract(), DateTime.utc(2026, 12, 24));
      final Anchor fajr = schedule.byId('fajr')!;
      expect(fajr.windowEndMinute, schedule.sunriseMinute);
      expect(schedule.byId('dhuhr')!.windowDurationMinutes, 60);
      expect(schedule.byId('maghrib')!.windowDurationMinutes, 45);
      expect(schedule.byId('isha')!.windowDurationMinutes, 60);
      final Anchor asr = schedule.byId('asr')!;
      expect(asr.windowEndMinute, schedule.sunsetMinute);
      // Required anchors expose start..end for adapter lock windows.
      expect(schedule.requiredAnchors, isNotEmpty);
      for (final Anchor anchor in schedule.requiredAnchors) {
        expect(anchor.isRequired, isTrue);
        expect(anchor.windowDurationMinutes, greaterThan(0));
      }
    });

    test("Jumu'ah window is 90 minutes", () {
      final AnchorSchedule friday =
          scheduleFor(buildContract(), DateTime.utc(2026, 12, 25));
      expect(friday.byId('jumuah')!.windowDurationMinutes, 90);
    });
  });
}
