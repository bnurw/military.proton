import 'package:flutter_test/flutter_test.dart';
import 'package:military_proton/domain/contract.dart';
import 'package:military_proton/domain/streak.dart';
import 'package:military_proton/domain/time_guard.dart';

DayRecord record(int day, DayOutcome outcome) {
  return DayRecord(date: DateTime.utc(2026, 12, day), outcome: outcome);
}

void main() {
  group('evaluateStreak', () {
    test('consecutive completed days build the streak', () {
      final StreakState state = evaluateStreak(
        <DayRecord>[
          record(20, DayOutcome.completed),
          record(21, DayOutcome.completed),
          record(22, DayOutcome.completed),
        ],
        DateTime.utc(2026, 12, 23),
      );
      expect(state.currentStreak, 3);
      expect(state.longestStreak, 3);
      expect(state.hasBroken, isFalse);
      expect(state.todayOutcome, DayOutcome.pending);
    });

    test('pending today neither extends nor breaks', () {
      final StreakState state = evaluateStreak(
        <DayRecord>[
          record(22, DayOutcome.completed),
          record(23, DayOutcome.pending),
        ],
        DateTime.utc(2026, 12, 23),
      );
      expect(state.currentStreak, 1);
      expect(state.hasBroken, isFalse);
    });

    test('completed today extends the streak', () {
      final StreakState state = evaluateStreak(
        <DayRecord>[
          record(22, DayOutcome.completed),
          record(23, DayOutcome.completed),
        ],
        DateTime.utc(2026, 12, 23),
      );
      expect(state.currentStreak, 2);
    });

    test('a missed day breaks the streak permanently', () {
      final StreakState state = evaluateStreak(
        <DayRecord>[
          record(20, DayOutcome.completed),
          record(21, DayOutcome.completed),
          record(22, DayOutcome.missed),
          record(23, DayOutcome.completed),
          record(24, DayOutcome.completed),
        ],
        DateTime.utc(2026, 12, 24),
      );
      expect(state.currentStreak, 2);
      expect(state.longestStreak, 2);
      expect(state.hasBroken, isTrue);
      expect(state.brokenStreaks.length, 1);
      expect(state.brokenStreaks.first.brokenOn, DateTime.utc(2026, 12, 22));
      expect(state.brokenStreaks.first.lengthDays, 2);
      expect(state.totalMissedDays, 1);
      expect(state.totalCompletedDays, 4);
    });

    test('later completions never erase a break', () {
      final List<DayRecord> records = <DayRecord>[
        record(20, DayOutcome.missed),
        for (int day = 21; day <= 24; day++)
          record(day, DayOutcome.completed),
      ];
      final StreakState state =
          evaluateStreak(records, DateTime.utc(2026, 12, 24));
      expect(state.currentStreak, 4);
      expect(state.hasBroken, isTrue);
    });

    test('gap days with no record count as missed', () {
      final StreakState state = evaluateStreak(
        <DayRecord>[
          record(20, DayOutcome.completed),
          record(23, DayOutcome.completed),
        ],
        DateTime.utc(2026, 12, 23),
      );
      // 21st and 22nd have no record: two misses, streak restarted.
      expect(state.totalMissedDays, 2);
      expect(state.currentStreak, 1);
      expect(state.hasBroken, isTrue);
    });

    test('future-dated records are rejected (clock manipulation)', () {
      expect(
        () => evaluateStreak(
          <DayRecord>[record(25, DayOutcome.completed)],
          DateTime.utc(2026, 12, 24),
        ),
        throwsArgumentError,
      );
    });

    test('duplicate dates are rejected', () {
      expect(
        () => evaluateStreak(
          <DayRecord>[
            record(24, DayOutcome.completed),
            record(24, DayOutcome.missed),
          ],
          DateTime.utc(2026, 12, 24),
        ),
        throwsArgumentError,
      );
    });

    test('empty history is a clean zero state', () {
      final StreakState state =
          evaluateStreak(const <DayRecord>[], DateTime.utc(2026, 12, 24));
      expect(state.currentStreak, 0);
      expect(state.hasBroken, isFalse);
    });
  });

  group('TimeGuard', () {
    ServerTimeAttestation attestation() {
      return ServerTimeAttestation(
        serverUtc: DateTime.utc(2026, 12, 24, 12),
        monotonicMillisAtReceipt: 100000,
        timezoneOffsetMinutes: 360,
      );
    }

    test('authoritative time advances with monotonic elapsed only', () {
      final TimeGuard guard = TimeGuard(attestation());
      expect(
        guard.authoritativeUtc(100000),
        DateTime.utc(2026, 12, 24, 12),
      );
      expect(
        guard.authoritativeUtc(100000 + 3600000),
        DateTime.utc(2026, 12, 24, 13),
      );
    });

    test('honest clock within tolerance is trusted', () {
      final TimeGuard guard = TimeGuard(attestation());
      final TimeEvaluation evaluation = guard.evaluate(
        deviceNow: DateTime.utc(2026, 12, 24, 12, 2),
        monotonicMillis: 100000,
      );
      expect(evaluation.isTrusted, isTrue);
      expect(evaluation.failClosed, isFalse);
    });

    test('clock set ahead to escape a block fails closed', () {
      final TimeGuard guard = TimeGuard(attestation());
      final TimeEvaluation evaluation = guard.evaluate(
        deviceNow: DateTime.utc(2026, 12, 24, 18),
        monotonicMillis: 100000,
      );
      expect(evaluation.isTrusted, isFalse);
      expect(evaluation.failClosed, isTrue);
      expect(evaluation.drift, const Duration(hours: 6));
      // Authoritative time is unmoved by the manipulated wall clock.
      expect(evaluation.authoritativeUtc, DateTime.utc(2026, 12, 24, 12));
    });

    test('clock set backwards also fails closed', () {
      final TimeGuard guard = TimeGuard(attestation());
      final TimeEvaluation evaluation = guard.evaluate(
        deviceNow: DateTime.utc(2026, 12, 24, 6),
        monotonicMillis: 100000,
      );
      expect(evaluation.failClosed, isTrue);
    });

    test('monotonic clock going backwards demands fresh attestation', () {
      final TimeGuard guard = TimeGuard(attestation());
      expect(() => guard.authoritativeUtc(99999), throwsStateError);
    });

    test('minute of day uses contract offset, not device timezone', () {
      final TimeGuard guard = TimeGuard(attestation());
      // 12:00 UTC + 6h = 18:00 contract time.
      expect(guard.authoritativeMinuteOfDay(100000), 18 * 60);
      expect(
        guard.authoritativeDate(100000),
        DateTime.utc(2026, 12, 24),
      );
    });

    test('bypass attempt records the tamper for the server', () {
      final TimeGuard guard = TimeGuard(attestation());
      final TimeEvaluation evaluation = guard.evaluate(
        deviceNow: DateTime.utc(2026, 12, 24, 18),
        monotonicMillis: 100000,
      );
      final BypassAttempt attempt = BypassAttempt.fromEvaluation(
        contractId: 'contract-1',
        evaluation: evaluation,
        monotonicMillis: 100000,
      );
      final Map<String, Object?> json = attempt.toJson();
      expect(json['kind'], 'clock_tamper');
      expect(json['driftSeconds'], 6 * 3600);
      expect(json['contractId'], 'contract-1');
    });

    test('notification block state follows authoritative time', () {
      final TimeGuard guard = TimeGuard(attestation());
      final DisciplineContract contract = DisciplineContract(
        id: 'c1',
        faithMode: FaithMode.islam,
        goal: 'goal',
        startDate: DateTime.utc(2026, 12, 24),
        blockedApps: const <String>{},
        gamingLimitMinutes: 0,
        notificationBlockWindows: <BlockWindow>[
          BlockWindow(startMinute: 17 * 60, endMinute: 19 * 60),
        ],
        deepWorkBlocks: const <DeepWorkBlock>[],
        strictness: 3,
        emergencyContacts: const <String>[],
        timezoneId: 'Asia/Dhaka',
        timezoneOffsetMinutes: 360,
        latitude: 23.8103,
        longitude: 90.4125,
      );
      // Authoritative contract time is 18:00: inside the window, even
      // if the device clock claims something else.
      expect(guard.areNotificationsBlocked(contract, 100000), isTrue);
    });
  });
}
