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

    test('unlock is at most 30 minutes, never past lock end', () {
      const int now = 1000000;
      expect(
        emergencyKeyUnlockUntil(now, 0),
        now + 30 * Duration.millisecondsPerMinute,
      );
      expect(emergencyKeyUnlockUntil(now, now + 10 * 60000), now + 10 * 60000);
      expect(
        emergencyKeyUnlockUntil(now, now + 90 * 60000),
        now + 30 * Duration.millisecondsPerMinute,
      );
      // Past lock end reads as unknown: 30-minute cap applies.
      expect(
        emergencyKeyUnlockUntil(now, now - 1),
        now + 30 * Duration.millisecondsPerMinute,
      );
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
