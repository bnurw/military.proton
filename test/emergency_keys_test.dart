import 'package:flutter_test/flutter_test.dart';
import 'package:military_proton/domain/emergency_keys.dart';

void main() {
  group('emergency keys (3 for the 90 days, no refill)', () {
    test('empty state has 3 keys left', () {
      final EmergencyKeyState state = EmergencyKeyState.empty('c1');
      expect(state.keysUsed, 0);
      expect(state.keysLeft, 3);
      expect(state.unlockActiveAt(1000), isFalse);
    });

    test('keys left counts down and never below zero', () {
      const EmergencyKeyState one = EmergencyKeyState(
        contractId: 'c1',
        useEpochsMs: <int>[1000],
        keyUnlockUntilEpochMs: 2000,
      );
      expect(one.keysLeft, 2);
      expect(one.unlockActiveAt(1999), isTrue);
      expect(one.unlockActiveAt(2000), isFalse);
      const EmergencyKeyState all = EmergencyKeyState(
        contractId: 'c1',
        useEpochsMs: <int>[1, 2, 3],
        keyUnlockUntilEpochMs: 0,
      );
      expect(all.keysLeft, 0);
    });

    test('key cancels the whole session, no timer', () {
      const int now = 1000000;
      // Unlock runs until the lock would have ended, however
      // long that is: 10 minutes or 3 hours, same rule.
      expect(emergencyKeyUnlockUntil(now, now + 10 * 60000), now + 10 * 60000);
      expect(
        emergencyKeyUnlockUntil(now, now + 180 * 60000),
        now + 180 * 60000,
      );
      // Unknown session end reads as 0: native uses the end of
      // the contract day.
      expect(emergencyKeyUnlockUntil(now, 0), 0);
      expect(emergencyKeyUnlockUntil(now, now - 1), 0);
    });

    test('one key per week: 7 days between uses', () {
      const int day = Duration.millisecondsPerDay;
      const EmergencyKeyState fresh = EmergencyKeyState(
        contractId: 'c1',
        useEpochsMs: <int>[],
        keyUnlockUntilEpochMs: 0,
      );
      expect(fresh.nextKeyAvailableEpochMs, 0);
      expect(fresh.keyAvailableAt(1000), isTrue);
      const EmergencyKeyState used = EmergencyKeyState(
        contractId: 'c1',
        useEpochsMs: <int>[100 * day],
        keyUnlockUntilEpochMs: 0,
      );
      expect(used.nextKeyAvailableEpochMs, 107 * day);
      expect(used.keyAvailableAt(100 * day), isFalse);
      expect(used.keyAvailableAt(106 * day), isFalse);
      expect(used.keyAvailableAt(107 * day), isTrue);
      expect(formatKeyDate(0).endsWith('1970'), isTrue);
    });

    test('state JSON round-trips; malformed reads as null', () {
      const EmergencyKeyState state = EmergencyKeyState(
        contractId: 'c1',
        useEpochsMs: <int>[3000, 1000],
        keyUnlockUntilEpochMs: 4000,
      );
      final EmergencyKeyState? parsed = EmergencyKeyState.tryParse(
        state.toJson(),
      );
      expect(parsed, isNotNull);
      expect(parsed!.contractId, 'c1');
      expect(parsed.useEpochsMs, <int>[1000, 3000]);
      expect(parsed.keyUnlockUntilEpochMs, 4000);
      expect(EmergencyKeyState.tryParse(null), isNull);
      expect(EmergencyKeyState.tryParse('not json'), isNull);
      expect(EmergencyKeyState.tryParse('{"contractId":1}'), isNull);
    });
  });
}
