/// Offline weekly XP leaderboard: you against your own past weeks.
///
/// Pure derivation over the focus sessions already stored on this
/// phone. No server, no other people, no invented rows: every XP
/// number is the same XP the Focus page awards (completed minute
/// = 2 XP + 10 finish bonus, stopped-early minute = 1 XP), so the
/// board always agrees with the level total. Weeks run Monday to
/// Sunday in the phone's local calendar; a session belongs to the
/// local day it ended on.
library;

import 'focus.dart';

/// One day of the current week.
class WeeklyXpDay {
  const WeeklyXpDay({
    required this.date,
    required this.xp,
    required this.minutes,
    required this.sessions,
    required this.isToday,
    required this.isFuture,
  });

  /// Local calendar date (midnight fields).
  final DateTime date;
  final int xp;
  final int minutes;
  final int sessions;
  final bool isToday;

  /// Still to come this week: shown empty, never as a zero score.
  final bool isFuture;
}

/// One subject's XP this week, for the ranked subject list.
class WeeklyXpSubject {
  const WeeklyXpSubject({
    required this.subject,
    required this.xp,
    required this.minutes,
    required this.sessions,
  });

  final String subject;
  final int xp;
  final int minutes;
  final int sessions;
}

/// One of your own weeks on the leaderboard.
class WeeklyXpWeek {
  const WeeklyXpWeek({
    required this.weekStart,
    required this.xp,
    required this.minutes,
    required this.sessions,
    required this.isCurrent,
  });

  /// Monday of that week (local calendar date).
  final DateTime weekStart;
  final int xp;
  final int minutes;
  final int sessions;

  /// The running week: its total can still grow.
  final bool isCurrent;
}

/// The whole board for the week containing today.
class WeeklyXpBoard {
  const WeeklyXpBoard({
    required this.weekStart,
    required this.days,
    required this.subjects,
    required this.weeks,
    required this.totalXp,
    required this.totalMinutes,
    required this.sessionCount,
    required this.previousWeekXp,
  });

  /// Monday of the current week.
  final DateTime weekStart;

  /// Monday..Sunday of the current week, in order.
  final List<WeeklyXpDay> days;

  /// Subjects with XP this week, most XP first.
  final List<WeeklyXpSubject> subjects;

  /// Your own weeks ranked by XP: current week plus the previous
  /// [deriveWeeklyXpBoard] weeks, best first. Ties keep the more
  /// recent week first.
  final List<WeeklyXpWeek> weeks;

  final int totalXp;
  final int totalMinutes;
  final int sessionCount;

  /// XP in the calendar week right before this one.
  final int previousWeekXp;

  /// This week minus last week (negative = behind last week).
  int get deltaVsPreviousWeek => totalXp - previousWeekXp;

  /// Rank of the current week among [weeks], 1-based.
  int get currentWeekRank =>
      weeks.indexWhere((WeeklyXpWeek w) => w.isCurrent) + 1;

  bool get hasSessionsThisWeek => sessionCount > 0;
}

DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

/// Monday of the week containing [date].
DateTime weeklyXpWeekStart(DateTime date) {
  final DateTime day = _dateOnly(date);
  return day.subtract(Duration(days: day.weekday - DateTime.monday));
}

/// Derives the board from [sessions] as of [today].
///
/// [pastWeeks] previous calendar weeks join the leaderboard (they
/// are real weeks of yours even when nothing was recorded — the UI
/// says "no sessions recorded" for those, it never fills them).
/// Sessions ending after today are ignored: a future session is a
/// clock artefact, not earned XP yet.
WeeklyXpBoard deriveWeeklyXpBoard(
  List<FocusSession> sessions,
  DateTime today, {
  int pastWeeks = 4,
}) {
  final DateTime todayDate = _dateOnly(today);
  final DateTime weekStart = weeklyXpWeekStart(todayDate);
  final int span = pastWeeks < 0 ? 0 : pastWeeks;
  // Always load last week too: the delta needs it even when the
  // leaderboard itself shows no past weeks.
  final DateTime spanStart = weekStart.subtract(
    Duration(days: 7 * (span < 1 ? 1 : span)),
  );

  // Bucket every session in span by its local end date.
  final Map<DateTime, List<FocusSession>> byDay =
      <DateTime, List<FocusSession>>{};
  for (final FocusSession session in sessions) {
    if (session.endedEpochMs <= 0) continue;
    final DateTime ended = DateTime.fromMillisecondsSinceEpoch(
      session.endedEpochMs,
    );
    final DateTime day = _dateOnly(ended);
    if (day.isBefore(spanStart) || day.isAfter(todayDate)) continue;
    byDay.putIfAbsent(day, () => <FocusSession>[]).add(session);
  }

  int xpOf(List<FocusSession> list) =>
      list.fold(0, (int sum, FocusSession s) => sum + s.xp);
  int minutesOf(List<FocusSession> list) =>
      list.fold(0, (int sum, FocusSession s) => sum + s.minutes);

  List<FocusSession> sessionsOfWeek(DateTime start) => <FocusSession>[
    for (int i = 0; i < 7; i++)
      ...?byDay[start.add(Duration(days: i))],
  ];

  final List<WeeklyXpDay> days = <WeeklyXpDay>[
    for (int i = 0; i < 7; i++)
      () {
        final DateTime date = weekStart.add(Duration(days: i));
        final List<FocusSession> daySessions =
            byDay[date] ?? const <FocusSession>[];
        return WeeklyXpDay(
          date: date,
          xp: xpOf(daySessions),
          minutes: minutesOf(daySessions),
          sessions: daySessions.length,
          isToday: date == todayDate,
          isFuture: date.isAfter(todayDate),
        );
      }(),
  ];

  final List<FocusSession> thisWeek = sessionsOfWeek(weekStart);
  final Map<String, List<FocusSession>> bySubject =
      <String, List<FocusSession>>{};
  for (final FocusSession session in thisWeek) {
    final String subject = session.subject.trim().isEmpty
        ? 'Other'
        : session.subject.trim();
    bySubject.putIfAbsent(subject, () => <FocusSession>[]).add(session);
  }
  final List<WeeklyXpSubject> subjects = <WeeklyXpSubject>[
    for (final MapEntry<String, List<FocusSession>> entry
        in bySubject.entries)
      WeeklyXpSubject(
        subject: entry.key,
        xp: xpOf(entry.value),
        minutes: minutesOf(entry.value),
        sessions: entry.value.length,
      ),
  ]..sort((WeeklyXpSubject a, WeeklyXpSubject b) {
    final int byXp = b.xp.compareTo(a.xp);
    return byXp != 0 ? byXp : a.subject.compareTo(b.subject);
  });

  final List<WeeklyXpWeek> weeks = <WeeklyXpWeek>[
    for (int back = 0; back <= span; back++)
      () {
        final DateTime start = weekStart.subtract(Duration(days: 7 * back));
        final List<FocusSession> weekSessions = sessionsOfWeek(start);
        return WeeklyXpWeek(
          weekStart: start,
          xp: xpOf(weekSessions),
          minutes: minutesOf(weekSessions),
          sessions: weekSessions.length,
          isCurrent: back == 0,
        );
      }(),
  ]..sort((WeeklyXpWeek a, WeeklyXpWeek b) {
    final int byXp = b.xp.compareTo(a.xp);
    // Tie: the more recent week ranks first.
    return byXp != 0 ? byXp : b.weekStart.compareTo(a.weekStart);
  });

  final List<FocusSession> previousWeek = sessionsOfWeek(
    weekStart.subtract(const Duration(days: 7)),
  );

  return WeeklyXpBoard(
    weekStart: weekStart,
    days: days,
    subjects: subjects,
    weeks: weeks,
    totalXp: xpOf(thisWeek),
    totalMinutes: minutesOf(thisWeek),
    sessionCount: thisWeek.length,
    previousWeekXp: xpOf(previousWeek),
  );
}
