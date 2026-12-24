import 'package:flutter_test/flutter_test.dart';
import 'package:military_proton/data/policy_adapter.dart';
import 'package:military_proton/domain/contract.dart';
import 'package:military_proton/domain/time_guard.dart';

import 'test_contract.dart';

void main() {
  group('backend adapter (policy_adapter.dart)', () {
    test('faith mode names map to the backend enum', () {
      expect(backendFaithMode(FaithMode.islam), 'islam');
      expect(backendFaithMode(FaithMode.hindu), 'hinduism');
      expect(backendFaithMode(FaithMode.christian), 'christianity');
      expect(backendFaithMode(FaithMode.buddhistUniversal), 'buddhism');
    });

    test('sign body matches the contracts API shape', () {
      final DisciplineContract contract = buildContract(
        islamicMethod: IslamicCalculationMethod.karachi,
        asrShadowFactor: 2,
      );
      final Map<String, Object?> body = signContractRequestBody(contract);
      expect(body['faith_mode'], 'islam');
      expect(body['timezone'], 'Asia/Dhaka');
      expect(body['lat'], contract.latitude);
      expect(body['lng'], contract.longitude);

      final Map<String, Object?> policy =
          body['policy']! as Map<String, Object?>;
      expect(policy['blocked_apps'], <String>['com.example.game']);
      expect(policy['gaming_apps'], <String>['com.example.racer']);
      expect(policy['gaming_limit_minutes'], 30);
      expect(policy['gaming_weekly_limit_minutes'], 210);
      expect(policy['block_short_video'], isFalse);
      expect(policy['strictness'], 3);
      final List<Object?> windows =
          policy['notification_windows']! as List<Object?>;
      expect(windows.single, <String, Object?>{
        'target': 'notifications:all',
        'start_minute': 22 * 60,
        'end_minute': 6 * 60,
      });
      final List<Object?> deepWork =
          policy['deep_work_blocks']! as List<Object?>;
      expect(deepWork.single, <String, Object?>{
        'label': 'Deep work',
        'start_minute': 9 * 60,
        'end_minute': 10 * 60 + 30,
        'daily_limit_minutes': 90,
      });

      final Map<String, Object?> locked =
          body['locked_config']! as Map<String, Object?>;
      expect(locked['islam_method'], 'karachi');
      expect(locked['asr_factor'], 2);
      expect(locked['emergency_contacts'], <Map<String, Object?>>[
        <String, Object?>{
          'name': 'Emergency contact 1',
          'phone': '+8801000000000',
        },
      ]);
      final Map<String, Object?> whitelist =
          locked['whitelist']! as Map<String, Object?>;
      expect(whitelist.values, everyElement(isTrue));
    });

    test('full-day notification window splits for the backend', () {
      final DisciplineContract contract = buildContract(
        notificationBlockWindows: <BlockWindow>[
          BlockWindow(startMinute: 0, endMinute: 0, label: 'All day'),
        ],
      );
      final Map<String, Object?> policy = backendPolicy(contract);
      final List<Object?> windows =
          policy['notification_windows']! as List<Object?>;
      expect(windows, hasLength(2));
      for (final Object? raw in windows) {
        final Map<String, Object?> window = raw! as Map<String, Object?>;
        expect(window['start_minute'], isNot(window['end_minute']));
        expect(window['start_minute']! as int, inInclusiveRange(0, 1439));
        expect(window['end_minute']! as int, inInclusiveRange(0, 1439));
      }
    });

    test('tighten body carries backend id and expected version', () {
      final DisciplineContract signed = buildContract(id: 'backend-uuid');
      final DisciplineContract candidate =
          signed.copyWith(strictness: 4, version: 2);
      final Map<String, Object?> body =
          tightenContractRequestBody(signed, candidate);
      expect(body['contract_id'], 'backend-uuid');
      expect(body['expected_version'], 1);
      final Map<String, Object?> policy =
          body['policy']! as Map<String, Object?>;
      expect(policy['strictness'], 4);
    });

    test('bypass body matches the API shape', () {
      final BypassAttempt attempt = BypassAttempt(
        contractId: 'backend-uuid',
        deviceUtc: DateTime.utc(2026, 12, 24, 12),
        authoritativeUtc: DateTime.utc(2026, 12, 24, 11),
        drift: const Duration(hours: 1),
        detectedAtMonotonicMillis: 42,
      );
      expect(bypassAttemptRequestBody(attempt), <String, Object?>{
        'contract_id': 'backend-uuid',
        'reason': 'clock_drift',
        'kind': 'clock_tamper',
        'detail': '',
        'client_drift_seconds': 3600,
        'detected_at_utc': '2026-12-24T12:00:00.000Z',
      });
    });

    test('contractWithBackendId swaps only the id', () {
      final DisciplineContract local = buildContract();
      final DisciplineContract adopted =
          contractWithBackendId(local, 'backend-uuid');
      expect(adopted.id, 'backend-uuid');
      expect(adopted.goal, local.goal);
      expect(adopted.blockedApps, local.blockedApps);
      expect(adopted.version, local.version);
    });
  });

  group('native projection', () {
    test('blocked apps are all-day; shield fields are present', () {
      final DisciplineContract contract = buildContract();
      final Map<String, Object?> projection = nativePolicyProjection(
        contract,
        signed: true,
        // 2026-12-24 04:00 UTC = 10:00 in Asia/Dhaka, day 1.
        nowUtc: DateTime.utc(2026, 12, 24, 4),
      );
      expect(projection['signed'], isTrue);
      expect(projection['version'], contract.version);
      expect(projection['contractId'], contract.id);
      expect(projection['contractDay'], 1);
      expect(projection['anchorName'], isNotEmpty);
      expect(projection['blockedPackages'], <String>['com.example.game']);
      expect(projection['gamingDailyLimitMinutes'], 30);
      expect(projection['projectionVersion'], 2);
      expect(projection['timezoneId'], 'Asia/Dhaka');
      expect(projection['gamingPackages'], <String>['com.example.racer']);
      expect(projection['gamingWeeklyLimitMinutes'], 210);
      expect(projection['blockShortVideo'], isFalse);
      expect(projection['whitelistPackages'], isEmpty);
      expect(projection['emergencyContacts'], <Map<String, Object?>>[
        <String, Object?>{
          'name': 'Emergency contact 1',
          'phone': '+8801000000000',
        },
      ]);
      final List<Object?> lockedWindows =
          projection['lockedWindows']! as List<Object?>;
      expect(lockedWindows, isNotEmpty);
      final Set<String> kinds = <String>{
        for (final Object? raw in lockedWindows)
          (raw! as Map<String, Object?>)['kind']! as String,
      };
      expect(kinds, containsAll(<String>['anchor', 'deep_work']));
      for (final Object? raw in lockedWindows) {
        final Map<String, Object?> window = raw! as Map<String, Object?>;
        expect(window['startMinute'], isA<int>());
        expect(window['endMinute'], isA<int>());
        expect(window['label'], isNotEmpty);
      }
      expect(
        projection['contractEndEpochMs'],
        contract.contractEndEpochMs, // FA-01 local-midnight boundary
      );
      final List<Object?> blockWindows =
          projection['blockWindows']! as List<Object?>;
      expect(blockWindows.single, <String, Object?>{
        'startMinute': 0,
        'endMinute': 0,
        'label': 'All day',
      });
      final List<Object?> notificationWindows =
          projection['notificationBlockWindows']! as List<Object?>;
      expect(notificationWindows.single, <String, Object?>{
        'startMinute': 22 * 60,
        'endMinute': 6 * 60,
        'label': 'Night',
      });
    });

    test('no blocked apps means no block windows', () {
      final Map<String, Object?> projection = nativePolicyProjection(
        buildContract(blockedApps: const <String>{}),
        signed: false,
        nowUtc: DateTime.utc(2026, 12, 24, 4),
      );
      expect(projection['signed'], isFalse);
      expect(projection['blockWindows'], isEmpty);
    });
  });

  group('restore mapping', () {
    test('backend payload round-trips into a contract', () {
      final DisciplineContract original = buildContract(
        blockShortVideo: true,
        gamingWeeklyLimitMinutes: 150,
      );
      final Map<String, Object?> signBody =
          signContractRequestBody(original);
      final Map<String, Object?> payload = <String, Object?>{
        'contract': <String, Object?>{
          'id': 'backend-uuid',
          'start_date_utc': '2026-12-24T00:00:00.000Z',
          'status': 'ACTIVE',
          'faith_mode': signBody['faith_mode'],
          'goal': signBody['goal'],
          'timezone': signBody['timezone'],
          'lat': signBody['lat'],
          'lng': signBody['lng'],
          'policy': signBody['policy'],
          'locked_config': signBody['locked_config'],
        },
        'locked_rules': <Object?>[
          <String, Object?>{
            'rule_type': 'APP_BLOCK',
            'target_identifier': 'com.example.extra',
          },
          <String, Object?>{
            'rule_type': 'GAMING_CAP',
            'target_identifier': 'com.example.racer',
            'daily_limit_minutes': 30,
          },
        ],
      };
      final DisciplineContract restored =
          contractFromBackendPayload(payload);
      expect(restored.id, 'backend-uuid');
      expect(restored.goal, original.goal);
      expect(restored.faithMode, original.faithMode);
      expect(
        restored.blockedApps,
        containsAll(<String>['com.example.game', 'com.example.extra']),
      );
      expect(restored.gamingApps, original.gamingApps);
      expect(restored.gamingLimitMinutes, 30);
      expect(restored.gamingWeeklyLimitMinutes, 150);
      expect(restored.blockShortVideo, isTrue);
      expect(restored.strictness, original.strictness);
      expect(restored.timezoneId, 'Asia/Dhaka');
      expect(restored.emergencyContacts, original.emergencyContacts);
      expect(restored.deepWorkBlocks.length, 1);
      expect(restored.notificationBlockWindows.length, 1);
    });

    test('payload without a start date is rejected', () {
      expect(
        () => contractFromBackendPayload(<String, Object?>{
          'contract': <String, Object?>{'id': 'x'},
        }),
        throwsFormatException,
      );
    });
  });
}
