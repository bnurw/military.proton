/// Wave 2.1 regression tests: P0-1 wiring, UI-03 date payloads +
/// 401 queue handling, UI-04 fail-closed gate, FA-04 seasonal
/// round-trip for every faith, draft restore, iOS picker no-op.
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:military_proton/data/contract_store.dart';
import 'package:military_proton/data/policy_adapter.dart';
import 'package:military_proton/domain/auth_session.dart';
import 'package:military_proton/domain/contract.dart';
import 'package:military_proton/domain/sync_queue.dart';
import 'package:military_proton/foundation/constants.dart';
import 'package:military_proton/ui/onboarding_screen.dart';
import 'package:military_proton/ui/permission_setup.dart';

import 'test_contract.dart';

const MethodChannel _channel = MethodChannel(policyChannelName);

void _tallSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 3600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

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

  group('UI-03 payloads carry date_local + completion timestamp', () {
    test('anchor completion payload', () {
      final Map<String, Object?> body = completeAnchorRequestBody(
        contractId: 'c1',
        anchorName: 'fajr',
        dateLocal: DateTime.utc(2026, 12, 24),
        completedAtUtc: DateTime.utc(2026, 12, 23, 23, 5),
      );
      expect(body['date_local'], '2026-12-24');
      expect(body['completed_at_utc'], '2026-12-23T23:05:00.000Z');
    });

    test('daily metrics payload with real gaming minutes', () {
      final Map<String, Object?> body = dailyMetricsRequestBody(
        contractId: 'c1',
        deepWorkMinutes: 90,
        gamingMinutes: 25,
        dateLocal: DateTime.utc(2026, 12, 24),
        recordedAtUtc: DateTime.utc(2026, 12, 24, 12),
      );
      expect(body['date_local'], '2026-12-24');
      expect(body['recorded_at_utc'], '2026-12-24T12:00:00.000Z');
      expect(body['gaming_minutes'], 25);
    });
  });

  group('UI-03 queue flush 401 handling', () {
    test('401 refreshes once, then keeps queue (never drops)', () {
      expect(
        syncFlushDecisionFor(401, alreadyRefreshed: false),
        SyncFlushDecision.refreshAndRetry,
      );
      expect(
        syncFlushDecisionFor(401, alreadyRefreshed: true),
        SyncFlushDecision.keepAndStop,
      );
    });

    test('final 4xx drops, 5xx/network keeps', () {
      expect(
        syncFlushDecisionFor(403, alreadyRefreshed: false),
        SyncFlushDecision.dropFinal,
      );
      expect(
        syncFlushDecisionFor(500, alreadyRefreshed: false),
        SyncFlushDecision.keepAndStop,
      );
      expect(
        syncFlushDecisionFor(null, alreadyRefreshed: false),
        SyncFlushDecision.keepAndStop,
      );
    });
  });

  group('FA-04 seasonal sent + restored for every faith', () {
    for (final FaithMode faith in FaithMode.values) {
      test('$faith seasonal round-trips through locked_config', () {
        final DisciplineContract contract = buildContract(
          faithMode: faith,
          seasonalObservance: true,
        );
        final Map<String, Object?> config = backendLockedConfig(contract);
        // Backend canonical form: fasting (Islam/Hindu/Christian) or
        // digital_fast (Buddhist) must carry the choice.
        if (faith == FaithMode.buddhistUniversal) {
          expect(config['digital_fast'], isTrue);
          expect(config['fasting'], isFalse);
        } else {
          expect(config['fasting'], isTrue, reason: '$faith fasting');
          expect(config['digital_fast'], isFalse);
        }
        expect(config['seasonal_observance'], isTrue);

        final Map<String, Object?> signBody = signContractRequestBody(contract);
        final DisciplineContract restored = contractFromBackendPayload(
          <String, Object?>{
            'contract': <String, Object?>{
              'id': 'backend-uuid',
              'start_date_utc': '2026-12-24T00:00:00.000Z',
              'faith_mode': signBody['faith_mode'],
              'goal': signBody['goal'],
              'timezone': signBody['timezone'],
              'lat': signBody['lat'],
              'lng': signBody['lng'],
              'policy': signBody['policy'],
              // Simulate backend canonicalisation: only fasting /
              // digital_fast survive.
              'locked_config': <String, Object?>{
                'fasting': config['fasting'],
                'digital_fast': config['digital_fast'],
                'emergency_contacts': config['emergency_contacts'],
              },
            },
            'locked_rules': <Object?>[],
          },
        );
        expect(restored.seasonalObservance, isTrue, reason: '$faith');
        expect(restored.faithMode, faith);
      });
    }
  });

  group('UI-04 policyState exception fails closed to restore gate', () {
    test('channel error => restoreRequired, never onboarding', () async {
      _mockChannel((MethodCall call) async {
        throw PlatformException(code: 'boom', message: 'native dead');
      });
      final ContractStore store = ContractStore(channel: _channel);
      final ({bool signedPolicyPresent, bool restoreRequired}) state =
          await store.policyState();
      expect(state.restoreRequired, isTrue);
      expect(
        startupGateFor(
          contractLoaded: false,
          signedPolicyPresent: state.signedPolicyPresent,
          restoreRequired: state.restoreRequired,
          loadFailed: false,
        ),
        StartupGate.restoreRequired,
      );
    });
  });

  testWidgets('P0-1 draft persistence: saved draft prefills onboarding', (
    WidgetTester tester,
  ) async {
    _tallSurface(tester);
    final DisciplineContract draft = buildContract(
      goal: 'Draft goal survives restart',
    );
    _mockChannel((MethodCall call) async {
      return switch (call.method) {
        PolicyMethod.getPolicyState => <String, Object?>{
          'signedPolicyPresent': false,
          'restoreRequired': false,
        },
        PolicyMethod.loadPolicy => jsonEncode(draft.toJson()),
        _ => null,
      };
    });
    await tester.pumpWidget(
      MaterialApp(
        home: OnboardingScreen(
          onSign: (DisciplineContract contract) async => null,
          platform: BlockerPlatform(channel: _channel),
          backend: SupabaseRpcClient(baseUrl: '', anonKey: ''),
          onRestore: (DisciplineContract contract, String session) async =>
              null,
          onFinished: () {},
          showIntro: false,
          store: ContractStore(channel: _channel),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    await tester.tap(find.textContaining('Location'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Draft restored'), findsOneWidget);
    expect(find.text('23.8103'), findsOneWidget);
    expect(find.text('Asia/Dhaka'), findsOneWidget);
  });

  testWidgets('iOS picker button is a graceful no-op on Android', (
    WidgetTester tester,
  ) async {
    _tallSurface(tester);
    _mockChannel((MethodCall call) async {
      return switch (call.method) {
        PolicyMethod.getStatus => <String, Object?>{},
        PolicyMethod.presentFamilyActivityPicker => false,
        _ => null,
      };
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: <Widget>[
              PermissionSetup(platform: BlockerPlatform(channel: _channel)),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    // iOS Screen Time controls never show on Android (owner rule).
    expect(find.text('Choose blocked apps (iOS Screen Time)'), findsNothing);
    expect(find.text('Choose gaming apps (iOS Screen Time)'), findsNothing);
  });

  testWidgets('restricted-settings gate locks permissions until confirmed', (
    WidgetTester tester,
  ) async {
    _tallSurface(tester);
    _mockChannel((MethodCall call) async {
      return switch (call.method) {
        PolicyMethod.getStatus => <String, Object?>{},
        PolicyMethod.loadRestrictedSettingsConfirmed => null,
        _ => null,
      };
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: <Widget>[
              PermissionSetup(platform: BlockerPlatform(channel: _channel)),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('First: allow restricted settings'), findsOneWidget);
    expect(find.text('Locked'), findsWidgets);
    // Tapping a locked permission does nothing.
    await tester.tap(find.text('Accessibility blocker'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('How to turn it on'), findsNothing);
    await tester.tap(find.text('I allowed it'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Restricted settings allowed'), findsOneWidget);
    expect(find.text('Locked'), findsNothing);
  });
}
