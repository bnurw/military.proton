/// Pomodoro focus sessions, XP and badges (original, FocusForge
/// ideas only). Pure logic, unit-testable.
library;

const List<String> focusSubjects = <String>[
  'Bangla',
  'English',
  'Math',
  'Physics',
  'Chemistry',
  'Biology',
  'ICT',
  'Religion',
  'Other',
];

class FocusSession {
  const FocusSession({
    required this.subject,
    required this.minutes,
    required this.completed,
    required this.endedEpochMs,
  });
  final String subject;
  final int minutes;
  final bool completed;
  final int endedEpochMs;
  int get xp => completed ? minutes * 2 + 10 : minutes;
  Map<String, Object?> toJson() => <String, Object?>{
    'subject': subject,
    'minutes': minutes,
    'completed': completed,
    'endedEpochMs': endedEpochMs,
  };
  static FocusSession? tryParse(Object? v) {
    if (v is! Map) return null;
    final Object? s = v['subject'],
        m = v['minutes'],
        c = v['completed'],
        e = v['endedEpochMs'];
    if (s is! String || m is! num || c is! bool || e is! num) return null;
    return FocusSession(
      subject: s,
      minutes: m.toInt().clamp(0, 600),
      completed: c,
      endedEpochMs: e.toInt(),
    );
  }
}

int totalXp(List<FocusSession> s) => s.fold(0, (a, b) => a + b.xp);

/// Level n needs 100*(n-1)^2 XP.
int levelForXp(int xp) {
  int l = 1;
  while (100 * l * l <= xp) {
    l++;
  }
  return l;
}

int xpForNextLevel(int xp) {
  final int l = levelForXp(xp);
  return 100 * l * l - xp;
}

class FocusBadge {
  const FocusBadge(this.name, this.why, this.earned);
  final String name;
  final String why;
  final bool earned;
}

List<FocusBadge> focusBadges(List<FocusSession> s) {
  final int done = s.where((e) => e.completed).length;
  final int mins = s.where((e) => e.completed).fold(0, (a, b) => a + b.minutes);
  final int subjects = s
      .where((e) => e.completed)
      .map((e) => e.subject)
      .toSet()
      .length;
  final int xp = totalXp(s);
  return <FocusBadge>[
    FocusBadge('First session', 'Complete one focus session', done >= 1),
    FocusBadge('Ten sessions', 'Complete 10 focus sessions', done >= 10),
    FocusBadge('Five hours', '5 hours of completed focus', mins >= 300),
    FocusBadge('All rounder', '3 different subjects', subjects >= 3),
    FocusBadge('Level 5', 'Reach level 5', levelForXp(xp) >= 5),
    FocusBadge(
      'Marathon',
      'One completed 90 minute session',
      s.any((e) => e.completed && e.minutes >= 90),
    ),
  ];
}

Map<String, int> minutesBySubject(List<FocusSession> s) {
  final Map<String, int> out = <String, int>{};
  for (final FocusSession e in s) {
    if (e.completed) out[e.subject] = (out[e.subject] ?? 0) + e.minutes;
  }
  return out;
}
