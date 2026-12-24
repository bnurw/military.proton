/// Wave 2 unit tests: FA-07/FA-11, whitelist lock, strictness effect.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:military_proton/data/policy_adapter.dart';
import 'package:military_proton/domain/anchors.dart';
import 'package:military_proton/domain/contract.dart';
import 'package:military_proton/domain/ratchet.dart';

import 'test_contract.dart';

void main() {
  group('FA-11 location guard', () {
    test('(0, 0) contract is rejected', () {
      expect(
        () => buildContract(latitude: 0, longitude: 0),
        throwsArgumentError,
      );
    });
  });

  group('whitelist locked at signing', () {
    test('projection carries whitelist; ratchet rejects changes', () {
      final DisciplineContract signed = buildContract(
        whitelistApps: const <String>{'com.example.bank'},
      );
      final Map<String, Object?> projection = nativePolicyProjection(
        signed,
        signed: true,
        nowUtc: DateTime.utc(2026, 12, 24, 12),
      );
      expect(projection['whitelistPackages'], <String>['com.example.bank']);
      final DisciplineContract widened = buildContract(
        whitelistApps: const <String>{
          'com.example.bank',
          'com.example.social',
        },
        version: 2,
      );
      final RatchetResult result = validateTightening(signed, widened);
      expect(result.isRejected, isTrue);
      expect(
        result.violations.map((RatchetViolation v) => v.code),
        contains(RatchetViolationCode.whitelistAppsChanged),
      );
    });

    test('whitelist cannot overlap blocked apps', () {
      expect(
        () => buildContract(
          whitelistApps: const <String>{'com.example.game'},
        ),
        throwsArgumentError,
      );
    });
  });

  group('FA-07 anchor lock = backend window', () {
    test('dhuhr locks 45 capped below strictness 4, 60 at 4+', () {
      final DateTime date = DateTime.utc(2026, 12, 24);
      for (final (int strictness, int expected) in <(int, int)>[
        (3, 45),
        (4, 60),
        (5, 60),
      ]) {
        final DisciplineContract contract =
            buildContract(strictness: strictness);
        final AnchorSchedule schedule = scheduleFor(contract, date);
        final Anchor dhuhr = schedule.byId('dhuhr')!;
        expect(
          anchorLockDuration(contract, schedule, dhuhr),
          expected,
          reason: 'strictness $strictness',
        );
      }
    });
  });

  group('strictness behavioural effect', () {
    test('level 5 forces all-day notifications + short-video', () {
      final DisciplineContract contract = buildContract(strictness: 5);
      final Map<String, Object?> projection = nativePolicyProjection(
        contract,
        signed: true,
        nowUtc: DateTime.utc(2026, 12, 24, 12),
      );
      expect(projection['blockShortVideo'], isTrue);
      final List<Object?> windows =
          projection['notificationBlockWindows']! as List<Object?>;
      expect(windows.length, 1);
      final Map<Object?, Object?> window =
          windows.single! as Map<Object?, Object?>;
      expect(window['startMinute'], 0);
      expect(window['endMinute'], 0);
    });
  });
}
