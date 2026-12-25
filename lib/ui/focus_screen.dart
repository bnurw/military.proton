/// Pomodoro focus sessions by subject, with XP (original design).
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../data/contract_store.dart';
import '../domain/focus.dart';
import '../foundation/custom_icons.dart';
import '../foundation/tokens.dart';
import '../foundation/widgets.dart';

class FocusScreen extends StatefulWidget {
  const FocusScreen({required this.store, super.key});
  final ContractStore store;
  @override
  State<FocusScreen> createState() => _FocusScreenState();
}

class _FocusScreenState extends State<FocusScreen> {
  String _subject = 'Math';
  int _minutes = 25;
  int _left = 0;
  Timer? _timer;
  List<FocusSession> _sessions = <FocusSession>[];

  @override
  void initState() {
    super.initState();
    widget.store.loadFocusSessions().then((List<FocusSession> v) {
      if (mounted) setState(() => _sessions = v);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _start() {
    setState(() => _left = _minutes * 60);
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => _left--);
      if (_left <= 0) _finish(true);
    });
  }

  Future<void> _finish(bool completed) async {
    _timer?.cancel();
    final int done = completed
        ? _minutes
        : (_minutes - (_left / 60).ceil()).clamp(0, _minutes);
    _sessions = <FocusSession>[
      ..._sessions,
      FocusSession(
        subject: _subject,
        minutes: done,
        completed: completed,
        endedEpochMs: DateTime.now().millisecondsSinceEpoch,
      ),
    ];
    await widget.store.saveFocusSessions(_sessions);
    if (mounted) setState(() => _left = 0);
  }

  @override
  Widget build(BuildContext context) {
    final int xp = totalXp(_sessions);
    final bool running = _left > 0;
    return DetailPage(
      icon: CustomIconName.timer,
      title: 'Focus session',
      subtitle: 'One subject, one timer. Finish to earn XP.',
      children: <Widget>[
        Text(
          'Level ${levelForXp(xp)} · $xp XP · '
          '${xpForNextLevel(xp)} XP to next level',
          style: AppType.bodySecondary,
        ),
        const SizedBox(height: AppSpacing.lg),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            for (final String s in focusSubjects)
              ChoiceChip(
                label: Text(s),
                selected: _subject == s,
                onSelected: running
                    ? null
                    : (_) => setState(() => _subject = s),
              ),
          ],
        ),
        const SizedBox(height: AppSpacing.lg),
        Wrap(
          spacing: 8,
          children: <Widget>[
            for (final int m in <int>[15, 25, 50, 90])
              ChoiceChip(
                label: Text('$m min'),
                selected: _minutes == m,
                onSelected: running
                    ? null
                    : (_) => setState(() => _minutes = m),
              ),
          ],
        ),
        const SizedBox(height: AppSpacing.xl),
        if (running) ...<Widget>[
          Text(
            '${(_left ~/ 60).toString().padLeft(2, '0')}:'
            '${(_left % 60).toString().padLeft(2, '0')}',
            style: const TextStyle(fontSize: 56, fontWeight: FontWeight.w800),
          ),
          Text(
            '$_subject · phone down, one thing only.',
            style: AppType.bodySecondary,
          ),
          const SizedBox(height: AppSpacing.lg),
          SecondaryButton(label: 'Stop early', onPressed: () => _finish(false)),
        ] else
          PrimaryButton(
            label: 'Start $_minutes min $_subject',
            onPressed: _start,
          ),
      ],
    );
  }
}

/// XP, level, badges and per-subject minutes for Analytics.
class FocusBadgesPage extends StatelessWidget {
  const FocusBadgesPage({required this.store, super.key});
  final ContractStore store;
  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<FocusSession>>(
      future: store.loadFocusSessions(),
      builder: (BuildContext c, AsyncSnapshot<List<FocusSession>> snap) {
        final List<FocusSession> s = snap.data ?? <FocusSession>[];
        final int xp = totalXp(s);
        final Map<String, int> by = minutesBySubject(s);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              'Level ${levelForXp(xp)} · $xp XP',
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
            ),
            Text(
              '${xpForNextLevel(xp)} XP to next level. '
              'Completed minute = 2 XP, finish bonus 10 XP.',
              style: AppType.bodySecondary,
            ),
            const SizedBox(height: AppSpacing.lg),
            for (final FocusBadge b in focusBadges(s))
              SettingsRow(
                icon: b.earned ? CustomIconName.check : CustomIconName.lock,
                title: b.name,
                subtitle: b.earned ? 'Earned · ${b.why}' : b.why,
                onTap: () {},
              ),
            const SizedBox(height: AppSpacing.lg),
            if (by.isEmpty)
              const Text(
                'No completed focus yet. Start one from Today.',
                style: AppType.bodySecondary,
              )
            else
              for (final MapEntry<String, int> e in by.entries)
                SettingsRow(
                  icon: CustomIconName.timer,
                  title: e.key,
                  subtitle: '${e.value} min completed',
                  onTap: () {},
                ),
          ],
        );
      },
    );
  }
}
