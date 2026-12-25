/// Intro pages: dot-art morph pages, hold button, keys list.
/// Reduced motion makes the hold a tap so the flow is testable.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:military_proton/ui/intro_pages.dart';

void main() {
  testWidgets('intro pages advance to setup, reduced motion', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    bool done = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: OnboardingIntro(onDone: () => done = true),
          ),
        ),
      ),
    );
    expect(find.text('Stop the scroll.'), findsOneWidget);
    expect(find.byType(DotMorphArt), findsOneWidget);
    await tester.tap(find.text('Hold to continue'));
    await tester.pump();
    expect(find.textContaining('Military Proton does'), findsOneWidget);
    await tester.tap(find.text('Continue'));
    await tester.pump();
    expect(find.text('Give us the keys.'), findsOneWidget);
    expect(find.text('Display over other apps'), findsOneWidget);
    expect(find.text('App blocker (Accessibility)'), findsOneWidget);
    await tester.tap(find.text('Start setup'));
    await tester.pump();
    expect(done, isTrue);
  });
}
