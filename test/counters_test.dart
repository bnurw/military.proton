/// Counter regression tests: gaming totals scoped to the contract
/// gaming apps (matching native cap enforcement), day-record load
/// surviving malformed/duplicate entries, save result surfaced,
/// and the blocked-notification count bridge.
library;

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:military_proton/data/contract_store.dart';
import 'package:military_proton/domain/analytics.dart';
import 'package:military_proton/domain/streak.dart';
import 'package:military_proton/foundation/constants.dart';

const MethodChannel _channel = MethodChannel(policyChannelName);

void _mockChannel(Future<Object?> Function(MethodCall call) handler) {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_channel, handler);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  group('gaming minutes counter', () {
    const List<UsageEntry> entries = <UsageEntry>[
      UsageEntry(
        packageName: 'com.example.racer',
        minutesToday: 20,
        minutesWeek: 90,
        isGaming: true,
      ),
      // Game-category app the user never put under the cap: the
      // native flag says gaming, the contract does not.
      UsageEntry(
        packageName: 'com.example.puzzle',
        minutesToday: 45,
        minutesWeek: 200,
        isGaming: true,
      ),
      UsageEntry(
        packageName: 'com.example.mail',
        minutesToday: 5,
        minutesWeek: 30,
        isGaming: false,
      ),
    ];

    test('unscoped total uses the native gaming flag', () {
      expect(gamingMinutesToday(entries), 65);
      expect(gamingMinutesWeek(entries), 290);
    });

    test('contract-scoped total matches native cap enforcement', () {
      const Set<String> gamingApps = <String>{'com.example.racer'};
      expect(gamingMinutesToday(entries, packages: gamingApps), 20);
      expect(gamingMinutesWeek(entries, packages: gamingApps), 90);
    });

    test('empty contract gaming set counts zero, never category apps', () {
      expect(gamingMinutesToday(entries, packages: const <String>{}), 0);
    });
  });

  group('day records persistence', () {
    test('malformed entry skipped, duplicate dates merged', () async {
      final String stored = jsonEncode(<Object?>[
        <String, Object?>{
          'date': '2026-12-20T00:00:00.000Z',
          'outcome': 'pending',
          'completedAnchorIds': <String>['fajr'],
        },
        <String, Object?>{'date': 'not-a-date', 'outcome': 'completed'},
        <String, Object?>{
          'date': '2026-12-20T00:00:00.000Z',
          'outcome': 'completed',
          'completedAnchorIds': <String>['isha'],
        },
        <String, Object?>{
          'date': '2026-12-21T00:00:00.000Z',
          'outcome': 'missed',
          'completedAnchorIds': <String>[],
        },
      ]);
      _mockChannel((MethodCall call) async {
        expect(call.method, PolicyMethod.loadDayRecords);
        return stored;
      });
      final List<DayRecord> records = await ContractStore().loadDayRecords();
      expect(records.length, 2);
      expect(records.first.outcome, DayOutcome.completed);
      expect(
        records.first.completedAnchorIds,
        containsAll(<String>['fajr', 'isha']),
      );
      expect(records.last.outcome, DayOutcome.missed);
      // Merged history must evaluate without the duplicate crash.
      final StreakState streak = evaluateStreak(
        records,
        DateTime.utc(2026, 12, 21),
      );
      expect(streak.totalCompletedDays, 1);
      expect(streak.totalMissedDays, 1);
    });

    test('native write refusal is reported, not hidden', () async {
      _mockChannel((MethodCall call) async {
        expect(call.method, PolicyMethod.saveDayRecords);
        return false;
      });
      final bool persisted = await ContractStore().saveDayRecords(
        const <DayRecord>[],
      );
      expect(persisted, isFalse);
    });

    test('native write success is reported', () async {
      _mockChannel((MethodCall call) async => true);
      final bool persisted = await ContractStore().saveDayRecords(
        const <DayRecord>[],
      );
      expect(persisted, isTrue);
    });
  });

  group('blocked notifications today bridge', () {
    test('returns the native count', () async {
      _mockChannel((MethodCall call) async {
        expect(call.method, PolicyMethod.getBlockedNotificationCountToday);
        return 17;
      });
      expect(await BlockerPlatform().getBlockedNotificationsToday(), 17);
    });

    test('missing native method reads unknown, never zero', () async {
      _mockChannel((MethodCall call) async {
        throw MissingPluginException();
      });
      expect(await BlockerPlatform().getBlockedNotificationsToday(), isNull);
    });
  });

  group('smart groups', () {
    UsageHistoryDay day(String date, Map<String, int> m) =>
        UsageHistoryDay(date: date, minutesByPackage: m);
    test('under 3 recorded days is not ready', () {
      final SmartGroups r = smartGroups(<UsageHistoryDay>[
        day('2026-12-23', <String, int>{'a': 90}),
        day('2026-12-24', <String, int>{'a': 90}),
      ]);
      expect(r.ready, isFalse);
      expect(r.daysRecorded, 2);
    });
    test('groups by average daily use', () {
      final SmartGroups r = smartGroups(<UsageHistoryDay>[
        for (int i = 1; i <= 3; i++)
          day('2026-12-2$i', <String, int>{'heavy': 90, 'mid': 30, 'lite': 5}),
      ]);
      expect(r.ready, isTrue);
      expect(r.groups.map((SmartGroup g) => g.title), <String>[
        'Heavy',
        'Regular',
        'Light',
      ]);
      expect(r.groups.first.apps.single.avgMinutes, 90);
    });
  });
}
