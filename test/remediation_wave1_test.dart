/// Remediation Wave 1 regression tests: every fixed P0/P1 ID proves
/// the old exploit now fails. Pure logic; CI runs these.
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:military_proton/data/policy_adapter.dart';
import 'package:military_proton/domain/auth_session.dart';
import 'package:military_proton/domain/completion.dart';
import 'package:military_proton/domain/contract.dart';
import 'package:military_proton/domain/hmac_sha256.dart';
import 'package:military_proton/domain/sync_queue.dart';
import 'package:military_proton/domain/time_guard.dart';

import 'test_contract.dart';

void main() {
  group('FA-01 day 90/91 boundary is timezone-consistent', () {
    test('Dhaka +6: ends local midnight day 91, not 6h late', () {
      final DisciplineContract contract = buildContract(
        startDate: DateTime.utc(2026, 12, 24),
      );
      // Local midnight Dec 24 +6 = Dec 23 18:00Z.
      expect(contract.startInstantUtc, DateTime.utc(2026, 12, 23, 18));
      // Day 91 local = 2027-03-24; end = Mar 23 18:00Z.
      expect(contract.endInstantUtc, DateTime.utc(2027, 3, 23, 18));
      expect(
        contract.isActiveAtUtc(DateTime.utc(2027, 3, 23, 17, 59)),
        isTrue,
      );
      expect(
        contract.isActiveAtUtc(DateTime.utc(2027, 3, 23, 18)),
        isFalse,
      );
    });

    test('New York -5: no 5h early unlock on day 90', () {
      final DisciplineContract contract = buildContract(
        startDate: DateTime.utc(2026, 12, 24),
        timezoneId: 'America/New_York',
        timezoneOffsetMinutes: -300,
      );
      expect(contract.startInstantUtc, DateTime.utc(2026, 12, 24, 5));
      expect(contract.endInstantUtc, DateTime.utc(2027, 3, 24, 5));
      // UTC midnight day 91 (old behaviour) is still locked.
      expect(contract.isActiveAtUtc(DateTime.utc(2027, 3, 24)), isTrue);
    });

    test('restore parses start_date_utc into contract-local date', () {
      final DisciplineContract restored = contractFromBackendPayload(
        <String, Object?>{
          'id': 'c1',
          'faith_mode': 'islam',
          'goal': 'g',
          'timezone': 'Asia/Dhaka',
          'timezone_offset_minutes': 360,
          'lat': 23.8,
          'lng': 90.4,
          'start_date_utc': '2026-12-23T18:00:00.000Z',
          'policy': <String, Object?>{},
          'locked_config': <String, Object?>{},
        },
      );
      expect(restored.startDate, DateTime.utc(2026, 12, 24));
      expect(restored.contractEndEpochMs,
          DateTime.utc(2027, 3, 23, 18).millisecondsSinceEpoch);
    });

    test('projection carries local-midnight epoch + time anchor', () {
      final Map<String, Object?> projection = nativePolicyProjection(
        buildContract(),
        signed: true,
        nowUtc: DateTime.utc(2026, 12, 24, 12),
        serverTimeAnchor: <String, Object?>{
          'serverEpochMs': 123,
          'monotonicMs': 456,
        },
      );
      expect(
        projection['contractEndEpochMs'],
        DateTime.utc(2027, 3, 23, 18).millisecondsSinceEpoch,
      );
      expect(projection['serverTimeAnchor'], isNotNull);
    });
  });

  group('FA-02/OS-01 authoritative time', () {
    test('advances by monotonic elapsed, ignores wall clock', () {
      final AuthoritativeTime time = AuthoritativeTime.fromAttestation(
        ServerTimeAttestation(
          serverUtc: DateTime.utc(2026, 12, 24, 12),
          monotonicMillisAtReceipt: 100000,
          timezoneOffsetMinutes: 360,
        ),
        deviceNow: DateTime.utc(2026, 12, 24, 12),
        monotonicMillis: 100000,
      );
      expect(time.isTrusted, isTrue);
      expect(
        time.authoritativeUtc(100000 + 3600000),
        DateTime.utc(2026, 12, 24, 13),
      );
    });

    test('drift beyond tolerance fails closed', () {
      final AuthoritativeTime time = AuthoritativeTime.fromAttestation(
        ServerTimeAttestation(
          serverUtc: DateTime.utc(2026, 12, 24, 12),
          monotonicMillisAtReceipt: 0,
          timezoneOffsetMinutes: 360,
        ),
        // Device clock set 6 hours ahead to escape a lock.
        deviceNow: DateTime.utc(2026, 12, 24, 18),
        monotonicMillis: 0,
      );
      expect(time.isTrusted, isFalse);
      expect(time.authoritativeUtc(60000), isNull);
    });

    test('untrusted and monotonic reset (reboot) fail closed', () {
      expect(AuthoritativeTime.untrusted().isTrusted, isFalse);
      expect(AuthoritativeTime.untrusted().authoritativeUtc(0), isNull);
      final AuthoritativeTime time = AuthoritativeTime.fromAttestation(
        ServerTimeAttestation(
          serverUtc: DateTime.utc(2026, 12, 24, 12),
          monotonicMillisAtReceipt: 500000,
          timezoneOffsetMinutes: 0,
        ),
        deviceNow: DateTime.utc(2026, 12, 24, 12),
        monotonicMillis: 500000,
      );
      // After reboot monotonic restarts near zero.
      expect(time.authoritativeUtc(1000), isNull);
    });

    test('HMAC-SHA256 matches published vectors', () {
      expect(
        hexEncode(sha256Bytes(utf8.encode('abc'))),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
      expect(
        hmacSha256Hex(
          'key',
          'The quick brown fox jumps over the lazy dog',
        ),
        'f7bc83f430538424b13298e6aa6fb143ef4d59a14946175997479dbc2d1a3cd8',
      );
      final String canonical = attestationCanonicalPayload(
        serverTimeUtc: '2026-12-24T12:00:00.000Z',
        epochMs: 1798113600000,
        timezoneId: 'Asia/Dhaka',
        localTime: '2026-12-24T18:00:00',
        utcOffsetSeconds: 21600,
        nonce: 'abc123',
      );
      expect(
        canonical,
        'ratchet90-time-v1|2026-12-24T12:00:00.000Z|1798113600000|'
        'Asia/Dhaka|2026-12-24T18:00:00|21600|abc123',
      );
      expect(signaturesMatch('abcd', 'abcd'), isTrue);
      expect(signaturesMatch('abcd', 'abce'), isFalse);
    });
  });

  group('Offline-first signing is local, no backend gate', () {
    const AuthSession verified = AuthSession(
      accessToken: 'token',
      refreshToken: 'refresh',
      expiresAtUtc: null,
      emailConfirmed: true,
      userId: 'u1',
    );

    test('missing backend still ready to sign locally', () {
      expect(
        signingReadinessFor(backendConfigured: false, session: null),
        SigningReadiness.ready,
      );
      expect(
        signingReadinessFor(backendConfigured: false, session: verified),
        SigningReadiness.ready,
      );
      expect(signingBlockedMessage(SigningReadiness.ready), '');
    });

    test('no login or verification gate', () {
      expect(
        signingReadinessFor(backendConfigured: true, session: null),
        SigningReadiness.ready,
      );
      expect(
        signingReadinessFor(
          backendConfigured: true,
          session: const AuthSession(
            accessToken: 'token',
            refreshToken: '',
            expiresAtUtc: null,
            emailConfirmed: false,
            userId: 'u1',
          ),
        ),
        SigningReadiness.ready,
      );
    });

    test('local time anchor advances by monotonic, ignores wall jump', () {
      final AuthoritativeTime local = AuthoritativeTime.localAnchor(
        wallUtc: DateTime.utc(2026, 12, 24, 12),
        monotonicMillis: 100000,
      );
      expect(local.isTrusted, isTrue);
      expect(local.isLocalAnchor, isTrue);
      expect(
        local.authoritativeUtc(100000 + 3600000),
        DateTime.utc(2026, 12, 24, 13),
      );
      expect(local.serverTimeAnchor, isNotNull);
      // Monotonic reset (reboot) requires re-anchor.
      expect(local.authoritativeUtc(50000), isNull);
    });
  });

  group('UI-02 completion gating', () {
    test('cannot complete Fajr at 00:01', () {
      final CompletionGate gate = anchorCompletionGate(
        anchorMinute: 5 * 60,
        nowMinute: 1,
        timeTrusted: true,
      );
      expect(gate.allowed, isFalse);
    });

    test('inside window allowed, after window closed', () {
      expect(
        anchorCompletionGate(
          anchorMinute: 5 * 60,
          nowMinute: 5 * 60 + 30,
          timeTrusted: true,
        ).allowed,
        isTrue,
      );
      expect(
        anchorCompletionGate(
          anchorMinute: 5 * 60,
          nowMinute: 8 * 60,
          timeTrusted: true,
        ).allowed,
        isFalse,
      );
    });

    test('untrusted time locks completion', () {
      expect(
        anchorCompletionGate(
          anchorMinute: 300,
          nowMinute: 310,
          timeTrusted: false,
        ).allowed,
        isFalse,
      );
    });

    test('deep work only after the block runs', () {
      expect(
        deepWorkCompletionGate(
          startMinute: 540,
          endMinute: 630,
          nowMinute: 541,
          timeTrusted: true,
        ).allowed,
        isFalse,
      );
      expect(
        deepWorkCompletionGate(
          startMinute: 540,
          endMinute: 630,
          nowMinute: 635,
          timeTrusted: true,
        ).allowed,
        isTrue,
      );
    });
  });

  group('UI-03 persistent sync queue', () {
    SyncOperation completion() {
      return SyncOperation(
        kind: SyncOpKind.completeAnchor,
        dedupeKey: 'complete_anchor:c1:2026-12-24:fajr',
        payload: completeAnchorRequestBody(
          contractId: 'c1',
          anchorName: 'fajr',
          dateLocal: DateTime.utc(2026, 12, 24),
          completedAtUtc: DateTime.utc(2026, 12, 24, 5),
        ),
        queuedAtUtc: DateTime.utc(2026, 12, 24, 5),
      );
    }

    test('survives serialise/restore (restart) with dedupe', () {
      final SyncQueue queue = SyncQueue()
        ..enqueue(completion())
        ..enqueue(completion());
      expect(queue.length, 1);
      final SyncQueue restored =
          SyncQueue.fromJsonString(queue.toJsonString());
      expect(restored.length, 1);
      expect(restored.operations.first.kind, SyncOpKind.completeAnchor);
      // Re-queueing after restart still dedupes.
      expect(restored.enqueue(completion()), isFalse);
      restored.remove(completion().dedupeKey);
      expect(restored.isEmpty, isTrue);
    });

    test('corrupt blob degrades to empty, corrupt entry dropped', () {
      expect(SyncQueue.fromJsonString('not json').isEmpty, isTrue);
      expect(SyncQueue.fromJsonString(null).isEmpty, isTrue);
      final SyncQueue mixed = SyncQueue.fromJsonString(
        jsonEncode(<Object?>[
          <String, Object?>{'kind': 42},
          completion().toJson(),
        ]),
      );
      expect(mixed.length, 1);
    });
  });

  group('UI-04 restore gate decision', () {
    test('corrupt/cleared signed policy never reaches onboarding', () {
      expect(
        startupGateFor(
          contractLoaded: false,
          signedPolicyPresent: false,
          restoreRequired: false,
          loadFailed: true,
        ),
        StartupGate.restoreRequired,
      );
      expect(
        startupGateFor(
          contractLoaded: false,
          signedPolicyPresent: true,
          restoreRequired: false,
          loadFailed: false,
        ),
        StartupGate.restoreRequired,
      );
      expect(
        startupGateFor(
          contractLoaded: false,
          signedPolicyPresent: false,
          restoreRequired: true,
          loadFailed: false,
        ),
        StartupGate.restoreRequired,
      );
    });

    test('genuinely new install onboards; loaded contract runs', () {
      expect(
        startupGateFor(
          contractLoaded: false,
          signedPolicyPresent: false,
          restoreRequired: false,
          loadFailed: false,
        ),
        StartupGate.onboarding,
      );
      expect(
        startupGateFor(
          contractLoaded: true,
          signedPolicyPresent: true,
          restoreRequired: true,
          loadFailed: false,
        ),
        StartupGate.contractActive,
      );
    });
  });

  group('UI-06 token refresh decisions', () {
    AuthSession sessionExpiring(DateTime expiry, {String refresh = 'r'}) {
      return AuthSession(
        accessToken: 'token',
        refreshToken: refresh,
        expiresAtUtc: expiry,
        emailConfirmed: true,
        userId: 'u1',
      );
    }

    test('fresh token used, expiring refreshed, dead reauthenticates', () {
      final DateTime now = DateTime.utc(2026, 12, 24, 12);
      expect(
        sessionActionFor(
          sessionExpiring(now.add(const Duration(hours: 1))),
          now,
        ),
        SessionAction.useToken,
      );
      expect(
        sessionActionFor(
          sessionExpiring(now.subtract(const Duration(minutes: 1))),
          now,
        ),
        SessionAction.refresh,
      );
      expect(
        sessionActionFor(
          sessionExpiring(
            now.subtract(const Duration(minutes: 1)),
            refresh: '',
          ),
          now,
        ),
        SessionAction.reauthenticate,
      );
      expect(sessionActionFor(null, now), SessionAction.reauthenticate);
    });

    test('session JSON parses expiry, refresh token, confirmation', () {
      final AuthSession? session = AuthSession.tryParse(
        jsonEncode(<String, Object?>{
          'access_token': 'abc',
          'refresh_token': 'def',
          'expires_at': 1798106400,
          'user': <String, Object?>{
            'id': 'u1',
            'email_confirmed_at': '2026-12-24T00:00:00Z',
          },
        }),
      );
      expect(session?.accessToken, 'abc');
      expect(session?.refreshToken, 'def');
      expect(session?.emailConfirmed, isTrue);
      expect(AuthSession.tryParse('{}'), isNull);
      expect(AuthSession.tryParse('junk'), isNull);
    });
  });

  group('UI-07 sign-up + device identity', () {
    test('validation rejects bad email and short password', () {
      expect(validateSignUpInput('nope', 'longenough'), isNotEmpty);
      expect(validateSignUpInput('a@b.co', 'short'), isNotEmpty);
      expect(validateSignUpInput('a@b.co', 'longenough'), isEmpty);
    });

    test('confirmation-pending vs session-issued classification', () {
      expect(
        signUpOutcomeFor(
          jsonEncode(<String, Object?>{
            'user': <String, Object?>{'id': 'u1'},
          }),
        ),
        SignUpOutcome.confirmationPending,
      );
      expect(
        signUpOutcomeFor(
          jsonEncode(<String, Object?>{'access_token': 'abc'}),
        ),
        SignUpOutcome.sessionIssued,
      );
    });

    test('device id format and sign body binding', () {
      final String deviceId = formatDeviceId(
        List<int>.generate(16, (int i) => i * 7 % 256),
      );
      expect(isValidDeviceId(deviceId), isTrue);
      expect(isValidDeviceId('mp-xyz'), isFalse);
      final Map<String, Object?> body = signContractRequestBody(
        buildContract(),
        deviceId: deviceId,
      );
      expect(body['device_id'], deviceId);
    });
  });
}
