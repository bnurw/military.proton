import 'package:flutter_test/flutter_test.dart';
import 'package:military_proton/data/audit_log.dart';
import 'package:military_proton/domain/analytics.dart';
import 'package:military_proton/domain/contract.dart';
import 'package:military_proton/domain/progress.dart';
import 'package:military_proton/domain/streak.dart';
import 'package:military_proton/domain/time_guard.dart';
import 'package:military_proton/foundation/constants.dart';

import 'test_contract.dart';

void main() {
  group('contract gaming fields', () {
    test('new fields round-trip through JSON', () {
      final DisciplineContract contract = buildContract(
        gamingApps: const <String>{'com.example.racer', 'com.example.chess'},
        gamingWeeklyLimitMinutes: 150,
        blockShortVideo: true,
      );
      final DisciplineContract restored = DisciplineContract.fromJson(
        contract.toJson(),
      );
      expect(restored, contract);
      expect(restored.gamingApps, contract.gamingApps);
      expect(restored.gamingWeeklyLimitMinutes, 150);
      expect(restored.blockShortVideo, isTrue);
    });

    test('old JSON without new fields gets safe defaults', () {
      final Map<String, Object?> json = buildContract().toJson()
        ..remove('gamingApps')
        ..remove('gamingWeeklyLimitMinutes')
        ..remove('blockShortVideo');
      final DisciplineContract restored = DisciplineContract.fromJson(json);
      expect(restored.gamingApps, isEmpty);
      expect(restored.gamingWeeklyLimitMinutes, 210);
      expect(restored.blockShortVideo, isFalse);
    });
  });

  group('progress grid', () {
    test('completed, missed, today, locked future; phases', () {
      final DisciplineContract contract = buildContract();
      final DateTime today = contract.startDate.add(const Duration(days: 9));
      final List<DayRecord> records = <DayRecord>[
        for (int day = 1; day <= 8; day++)
          DayRecord(
            date: contract.startDate.add(Duration(days: day - 1)),
            completedAnchorIds: const <String>{'fajr'},
            outcome: DayOutcome.completed,
          ),
        // Day 9 unrecorded -> missed. Today pending.
      ];
      final List<ProgressCell> cells = buildProgressGrid(
        contract: contract,
        records: records,
        today: today,
      );
      expect(cells.length, 90);
      expect(cells[0].state, ProgressCellState.completed);
      expect(cells[8].state, ProgressCellState.missed);
      expect(cells[9].state, ProgressCellState.today);
      expect(cells[10].state, ProgressCellState.lockedFuture);
      expect(cells[89].state, ProgressCellState.lockedFuture);
      expect(cells[0].phase, 1);
      expect(cells[30].phase, 2);
      expect(cells[60].phase, 3);
      final List<PhaseProgress> phases = phaseProgress(cells);
      expect(phases[0].completedDays, 8);
      expect(phases[0].elapsedDays, 10); // day 10 is today
      expect(phases[1].completedDays, 0);
    });

    test('today completed shows completed, not today', () {
      final DisciplineContract contract = buildContract();
      final List<ProgressCell> cells = buildProgressGrid(
        contract: contract,
        records: <DayRecord>[
          DayRecord(
            date: contract.startDate,
            completedAnchorIds: const <String>{'fajr'},
            outcome: DayOutcome.completed,
          ),
        ],
        today: contract.startDate,
      );
      expect(cells[0].state, ProgressCellState.completed);
    });
  });

  group('weekly scorecard', () {
    test('consistency, bypass count, weakest window', () {
      final DisciplineContract contract = buildContract();
      final DateTime today = contract.startDate.add(const Duration(days: 7));
      final List<DayRecord> records = <DayRecord>[
        for (int day = 1; day <= 6; day++)
          DayRecord(
            date: contract.startDate.add(Duration(days: day - 1)),
            completedAnchorIds: const <String>{'fajr'},
            outcome: DayOutcome.completed,
          ),
        // Day 7 missed.
      ];
      final WeeklyScorecard card = deriveWeeklyScorecard(
        contract: contract,
        records: records,
        bypassAttempts: <BypassAttempt>[
          BypassAttempt.fromTamperEvent(
            contractId: contract.id,
            monotonicMillis: 0,
            event: TamperEvent(
              kind: BypassKind.permissionRevoked,
              detectedAtEpochMs: contract.startDate
                  .add(const Duration(days: 2))
                  .millisecondsSinceEpoch,
            ),
          ),
        ],
        missedAnchorMinutes: const <int>[5 * 60 + 10, 5 * 60 + 40],
        today: today,
      );
      expect(card.weekNumber, 2);
      expect(card.hasData, isTrue);
      // Week 2 elapsed: day 8 is today pending -> no elapsed days in
      // week 2 yet, so consistency is 0 (nothing to measure), while
      // the missed-anchor data still yields a weakest window.
      expect(card.consistencyPct, 0);
      expect(card.bypassAttempts, 0);
      expect(card.weakestWindowLabel, '4:00 AM–6:00 AM');
    });

    test('no data is honest, nothing invented', () {
      final DisciplineContract contract = buildContract();
      final WeeklyScorecard card = deriveWeeklyScorecard(
        contract: contract,
        records: const <DayRecord>[],
        bypassAttempts: const <BypassAttempt>[],
        missedAnchorMinutes: const <int>[],
        today: contract.startDate,
      );
      expect(card.hasData, isFalse);
      expect(card.weakestWindowLabel, isNull);
      expect(card.bypassAttempts, 0);
    });

    test('usage entries parse and sum gaming only', () {
      final List<UsageEntry> entries = <UsageEntry>[
        UsageEntry.fromMap(const <String, Object?>{
          'packageName': 'com.example.racer',
          'minutesToday': 20,
          'minutesWeek': 90,
          'isGaming': true,
        }),
        UsageEntry.fromMap(const <String, Object?>{
          'packageName': 'com.example.mail',
          'minutesToday': 5,
          'minutesWeek': 30,
          'isGaming': false,
        }),
      ];
      expect(gamingMinutesToday(entries), 20);
      expect(gamingMinutesWeek(entries), 90);
    });
  });

  group('tamper queue', () {
    test('native event kinds preserved verbatim', () {
      for (final String kind in BypassKind.all) {
        final TamperEvent event = TamperEvent.fromMap(<String, Object?>{
          'kind': kind,
          'detectedAtEpochMs': 1766000000000,
          'detail': 'detail',
        });
        final BypassAttempt attempt = BypassAttempt.fromTamperEvent(
          contractId: 'c1',
          event: event,
          monotonicMillis: 0,
        );
        expect(attempt.kind, kind);
        expect(attempt.detail, 'detail');
        expect(attempt.toJson()['kind'], kind);
      }
    });

    test('unknown kind is preserved, never dropped', () {
      final TamperEvent event = TamperEvent.fromMap(const <String, Object?>{
        'kind': 'future_kind',
        'detectedAtEpochMs': 1,
      });
      expect(event.kind, 'future_kind');
      expect(event.detail, '');
    });
  });

  group('audit log', () {
    test('bounded queue drops oldest; export is JSON', () {
      final AuditLog log = AuditLog(capacity: 3);
      for (int i = 0; i < 5; i++) {
        log.record(AuditCategory.lifecycle, 'event_$i');
      }
      expect(log.events.length, 3);
      expect(log.events.first.event, 'event_2');
      expect(log.exportJson(), contains('event_4'));
    });

    test('crash record carries no message/PII', () async {
      final AuditLog log = AuditLog();
      await log.reportCrash(StateError('user secret text'), StackTrace.current);
      expect(log.exportJson(), isNot(contains('user secret text')));
      expect(log.exportJson(), contains('StateError'));
    });
  });
}
