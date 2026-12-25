import 'package:flutter_test/flutter_test.dart';
import 'package:military_proton/domain/focus.dart';
import 'package:military_proton/domain/weekly_xp.dart';

FocusSession _session(
  String subject,
  int minutes,
  bool completed,
  DateTime ended,
) => FocusSession(
  subject: subject,
  minutes: minutes,
  completed: completed,
  endedEpochMs: ended.millisecondsSinceEpoch,
);

void main() {
  // Friday 25 Dec 2026; its week runs Mon 21 - Sun 27 Dec.
  final DateTime today = DateTime(2026, 12, 25);

  test('week starts on Monday', () {
    expect(weeklyXpWeekStart(today), DateTime(2026, 12, 21));
    expect(weeklyXpWeekStart(DateTime(2026, 12, 21)), DateTime(2026, 12, 21));
    expect(weeklyXpWeekStart(DateTime(2026, 12, 27)), DateTime(2026, 12, 21));
  });

  test('board: by day, by subject, own past weeks ranked', () {
    final WeeklyXpBoard board = deriveWeeklyXpBoard(<FocusSession>[
      _session('Math', 25, true, DateTime(2026, 12, 21, 10)), // 60 XP
      _session('English', 50, true, DateTime(2026, 12, 23, 10)), // 110
      _session('Math', 10, false, DateTime(2026, 12, 25, 9)), // 10
      _session('Physics', 90, true, DateTime(2026, 12, 15, 10)), // 190
      _session('Math', 25, true, DateTime(2026, 12, 8, 10)), // 60
      // Future session is a clock artefact, never counted.
      _session('Math', 90, true, DateTime(2026, 12, 26, 10)),
    ], today);

    expect(board.weekStart, DateTime(2026, 12, 21));
    expect(board.totalXp, 180);
    expect(board.totalMinutes, 85);
    expect(board.sessionCount, 3);
    expect(board.days.length, 7);
    expect(board.days[0].xp, 60); // Monday
    expect(board.days[2].xp, 110); // Wednesday
    expect(board.days[4].xp, 10); // Friday, today
    expect(board.days[4].isToday, isTrue);
    expect(board.days[5].isFuture, isTrue); // Saturday
    expect(board.days[6].isFuture, isTrue); // Sunday

    expect(board.subjects.map((WeeklyXpSubject s) => s.subject), <String>[
      'English',
      'Math',
    ]);
    expect(board.subjects[1].xp, 70);
    expect(board.subjects[1].sessions, 2);

    // Own weeks only: last week 190, this week 180, then 60,
    // then two recorded-nothing weeks. No other people, ever.
    expect(board.weeks.map((WeeklyXpWeek w) => w.xp), <int>[
      190,
      180,
      60,
      0,
      0,
    ]);
    expect(board.currentWeekRank, 2);
    expect(board.previousWeekXp, 190);
    expect(board.deltaVsPreviousWeek, -10);
  });

  test('empty board is honest zeroes, current week still listed', () {
    final WeeklyXpBoard board = deriveWeeklyXpBoard(
      const <FocusSession>[],
      today,
    );
    expect(board.totalXp, 0);
    expect(board.hasSessionsThisWeek, isFalse);
    expect(board.subjects, isEmpty);
    expect(board.weeks.length, 5);
    expect(board.weeks.where((WeeklyXpWeek w) => w.isCurrent).length, 1);
    expect(board.deltaVsPreviousWeek, 0);
  });

  test('delta works even with no past weeks on the board', () {
    final WeeklyXpBoard board = deriveWeeklyXpBoard(
      <FocusSession>[
        _session('Math', 25, true, DateTime(2026, 12, 22, 10)),
        _session('Math', 25, true, DateTime(2026, 12, 15, 10)),
      ],
      today,
      pastWeeks: 0,
    );
    expect(board.weeks.length, 1);
    expect(board.previousWeekXp, 60);
    expect(board.deltaVsPreviousWeek, 0);
  });
}
