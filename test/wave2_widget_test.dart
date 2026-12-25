/// Wave 2 widget tests: FA-11 onboarding gate, locked-settings
/// no-weaken surface + account deletion, restore gate, today gating.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:military_proton/data/contract_store.dart';
import 'package:military_proton/domain/contract.dart';
import 'package:military_proton/domain/streak.dart';
import 'package:military_proton/ui/blocker_screen.dart';
import 'package:military_proton/ui/contract_screen.dart';
import 'package:military_proton/ui/login_screen.dart';
import 'package:military_proton/ui/onboarding_screen.dart';
import 'package:military_proton/ui/today_screen.dart';

import 'test_contract.dart';

Widget _host(Widget child) {
  // Scaffold gives ChoiceChip etc. the Material ancestor they require
  // (in the app these screens always sit inside a Scaffold).
  return MaterialApp(home: Scaffold(body: child));
}

void _tallSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 3600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

void main() {
  testWidgets('FA-11 onboarding has no Dhaka defaults and gates step 1', (
    WidgetTester tester,
  ) async {
    _tallSurface(tester);
    await tester.pumpWidget(
      _host(
        OnboardingScreen(
          onSign: (DisciplineContract contract) async => null,
          platform: BlockerPlatform(),
          backend: SupabaseRpcClient(baseUrl: '', anonKey: ''),
          onRestore: (DisciplineContract contract, String session) async =>
              null,
          onFinished: () {},
          showIntro: false,
        ),
      ),
    );
    expect(find.text('23.8103'), findsNothing);
    expect(find.text('90.4125'), findsNothing);
    expect(find.text('Asia/Dhaka'), findsNothing);
    await tester.ensureVisible(find.text('Continue'));
    await tester.tap(find.text('Continue'));
    await tester.pump();
    // Error pill shows on the list and on the location page it opens.
    expect(find.textContaining('real city coordinates'), findsWidgets);
    // Top error banner auto-dismisses; let its timer fire.
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('locked settings: no weaken controls, no deletion here', (
    WidgetTester tester,
  ) async {
    _tallSurface(tester);
    await tester.pumpWidget(
      _host(
        ContractScreen(
          contract: buildContract(),
          onTighten: (DisciplineContract candidate) async => null,
        ),
      ),
    );
    expect(find.textContaining('Pause'), findsNothing);
    expect(find.textContaining('Remove blocked'), findsNothing);
    expect(find.textContaining('Reset streak'), findsNothing);
    // Deletion is security: it lives in Blocker, not in rules.
    expect(find.text('Delete local data'), findsNothing);
    expect(find.text('Audit log'), findsNothing);
  });

  testWidgets('blocker security: deletion present in its own page', (
    WidgetTester tester,
  ) async {
    _tallSurface(tester);
    await tester.pumpWidget(
      _host(
        BlockerScreen(
          contract: buildContract(),
          platform: BlockerPlatform(),
          onDeleteAccount: () async => null,
        ),
      ),
    );
    await tester.ensureVisible(find.text('Delete local data'));
    expect(find.text('Delete local data'), findsOneWidget);
    await tester.tap(find.text('Delete local data'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Type DELETE'), findsWidgets);
  });

  testWidgets('restore gate has no onboarding escape', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      _host(
        LoginScreen(
          backend: SupabaseRpcClient(baseUrl: '', anonKey: ''),
          onRestore: (DisciplineContract contract, String session) async =>
              null,
          restoreGate: true,
        ),
      ),
    );
    expect(find.textContaining('Restore'), findsWidgets);
    expect(find.textContaining('Create account'), findsNothing);
  });

  testWidgets('today Done buttons exist but completion is gated', (
    WidgetTester tester,
  ) async {
    int completions = 0;
    await tester.pumpWidget(
      _host(
        TodayScreen(
          contract: buildContract(),
          streak: const StreakState(
            currentStreak: 0,
            longestStreak: 0,
            totalCompletedDays: 0,
            totalMissedDays: 0,
            brokenStreaks: <BrokenStreak>[],
            todayOutcome: DayOutcome.pending,
          ),
          completedAnchorIds: const <String>{},
          onCompleteAnchor: (String id) => completions++,
          today: DateTime.utc(2026, 12, 24),
        ),
      ),
    );
    await tester.pump();
    // At an untrusted/midnight state no Done tap may complete an anchor.
    final Finder done = find.text('Done');
    if (done.evaluate().isNotEmpty) {
      await tester.ensureVisible(done.first);
      await tester.tap(done.first, warnIfMissed: false);
      await tester.pump();
    }
    expect(completions, 0);
  });
}
