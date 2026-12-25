import 'package:flutter_test/flutter_test.dart';
import 'package:military_proton/domain/focus.dart';

void main() {
  test('xp level badges', () {
    final List<FocusSession> s = <FocusSession>[
      const FocusSession(
        subject: 'Math',
        minutes: 25,
        completed: true,
        endedEpochMs: 1,
      ),
      const FocusSession(
        subject: 'English',
        minutes: 50,
        completed: true,
        endedEpochMs: 2,
      ),
      const FocusSession(
        subject: 'Math',
        minutes: 10,
        completed: false,
        endedEpochMs: 3,
      ),
    ];
    expect(totalXp(s), 60 + 110 + 10);
    expect(levelForXp(0), 1);
    expect(levelForXp(100), 2);
    expect(focusBadges(s).first.earned, isTrue);
    expect(minutesBySubject(s)['Math'], 25);
  });
}
