import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:military_proton/domain/contract.dart';

import 'test_contract.dart';

void main() {
  group('BlockWindow', () {
    test('overnight window contains minutes on both sides of midnight', () {
      final BlockWindow night =
          BlockWindow(startMinute: 22 * 60, endMinute: 6 * 60);
      expect(night.isOvernight, isTrue);
      expect(night.durationMinutes, 8 * 60);
      expect(night.containsMinute(22 * 60), isTrue);
      expect(night.containsMinute(23 * 60 + 59), isTrue);
      expect(night.containsMinute(0), isTrue);
      expect(night.containsMinute(5 * 60 + 59), isTrue);
      expect(night.containsMinute(6 * 60), isFalse);
      expect(night.containsMinute(12 * 60), isFalse);
      expect(night.containsMinute(21 * 60 + 59), isFalse);
    });

    test('same-day window containment and duration', () {
      final BlockWindow window =
          BlockWindow(startMinute: 9 * 60, endMinute: 11 * 60);
      expect(window.isOvernight, isFalse);
      expect(window.durationMinutes, 120);
      expect(window.containsMinute(9 * 60), isTrue);
      expect(window.containsMinute(11 * 60), isFalse);
    });

    test('full-day window contains everything', () {
      final BlockWindow full = BlockWindow(startMinute: 0, endMinute: 0);
      expect(full.isFullDay, isTrue);
      expect(full.durationMinutes, minutesPerDay);
      for (int minute = 0; minute < minutesPerDay; minute += 37) {
        expect(full.containsMinute(minute), isTrue);
      }
    });

    test('containsWindow across midnight', () {
      final BlockWindow outer =
          BlockWindow(startMinute: 21 * 60, endMinute: 7 * 60);
      final BlockWindow inner =
          BlockWindow(startMinute: 22 * 60, endMinute: 6 * 60);
      final BlockWindow escaping =
          BlockWindow(startMinute: 22 * 60, endMinute: 8 * 60);
      expect(outer.containsWindow(inner), isTrue);
      expect(inner.containsWindow(outer), isFalse);
      expect(outer.containsWindow(escaping), isFalse);
      expect(inner.containsWindow(inner), isTrue);
    });

    test('invalid minutes are rejected', () {
      expect(
        () => BlockWindow(startMinute: -1, endMinute: 60),
        throwsArgumentError,
      );
      expect(
        () => BlockWindow(startMinute: 1440, endMinute: 60),
        throwsArgumentError,
      );
      expect(
        () => BlockWindow(startMinute: 0, endMinute: 1441),
        throwsArgumentError,
      );
    });
  });

  group('DisciplineContract', () {
    test('JSON round-trip preserves every field', () {
      final DisciplineContract contract = buildContract(
        blockedApps: const <String>{'com.example.game', 'com.example.social'},
        notificationBlockWindows: <BlockWindow>[
          BlockWindow(startMinute: 22 * 60, endMinute: 6 * 60, label: 'Night'),
          BlockWindow(startMinute: 13 * 60, endMinute: 15 * 60, label: 'Focus'),
        ],
        deepWorkBlocks: <DeepWorkBlock>[
          DeepWorkBlock(startMinute: 9 * 60, durationMinutes: 90),
          DeepWorkBlock(
            startMinute: 20 * 60,
            durationMinutes: 60,
            label: 'Deep work — reading',
          ),
        ],
        anchorOffsetsMinutes: const <String, int>{'fajr': -10},
        seasonalObservance: true,
        islamicMethod: IslamicCalculationMethod.karachi,
        asrShadowFactor: 2,
        version: 7,
      );
      final String encoded = jsonEncode(contract.toJson());
      final Object? decoded = jsonDecode(encoded);
      final DisciplineContract restored = DisciplineContract.fromJson(
        decoded! as Map<String, Object?>,
      );
      expect(restored, contract);
      expect(restored.hashCode, contract.hashCode);
      expect(jsonEncode(restored.toJson()), encoded);
    });

    test('90-day period boundaries', () {
      final DisciplineContract contract = buildContract();
      expect(contract.dayNumberOn(DateTime.utc(2026, 12, 24)), 1);
      expect(contract.dayNumberOn(DateTime.utc(2027, 3, 23)), 90);
      expect(contract.dayNumberOn(DateTime.utc(2027, 3, 24)), isNull);
      expect(contract.dayNumberOn(DateTime.utc(2026, 12, 23)), isNull);
      expect(contract.lastDay, DateTime.utc(2027, 3, 23));
      expect(contract.isActiveOn(DateTime.utc(2027, 1, 15)), isTrue);
    });

    test('collections are unmodifiable', () {
      final DisciplineContract contract = buildContract();
      expect(
        () => contract.blockedApps.add('com.example.new'),
        throwsUnsupportedError,
      );
      expect(
        () => contract.notificationBlockWindows.add(
          BlockWindow(startMinute: 0, endMinute: 60),
        ),
        throwsUnsupportedError,
      );
      expect(
        () => contract.emergencyContacts.add('+8801000000001'),
        throwsUnsupportedError,
      );
    });

    test('validation rejects out-of-range fields', () {
      expect(() => buildContract(strictness: 0), throwsArgumentError);
      expect(() => buildContract(strictness: 6), throwsArgumentError);
      expect(() => buildContract(gamingLimitMinutes: -1), throwsArgumentError);
      expect(
        () => buildContract(
          emergencyContacts: const <String>['1', '2', '3'],
        ),
        throwsArgumentError,
      );
      expect(() => buildContract(latitude: 91), throwsArgumentError);
      expect(() => buildContract(asrShadowFactor: 3), throwsArgumentError);
      expect(() => buildContract(goal: '   '), throwsArgumentError);
    });

    test('blocked app names are normalised', () {
      final DisciplineContract contract =
          buildContract(blockedApps: const <String>{' Com.Example.Game '});
      expect(contract.isAppBlocked('com.example.game'), isTrue);
      expect(contract.isAppBlocked('COM.EXAMPLE.GAME'), isTrue);
      expect(contract.isAppBlocked('com.example.other'), isFalse);
    });

    test('notification blocked minutes use union coverage', () {
      final DisciplineContract contract = buildContract(
        notificationBlockWindows: <BlockWindow>[
          BlockWindow(startMinute: 22 * 60, endMinute: 6 * 60),
          BlockWindow(startMinute: 23 * 60, endMinute: 23 * 60 + 30),
        ],
      );
      expect(contract.notificationBlockedMinutes, 8 * 60);
    });
  });
}
