/// Emergency key double confirm (Nur): type KEY, then press and
/// hold. An accidental tap can never spend a key.
///
/// One key cancels only the current lock session: it stays open
/// until that lock would have ended. The next lock is normal.
/// Prayer lock can never be opened with a key, so this page is
/// never offered there. Emergency calls are always free.
/// Display is plain: "You have X keys left" for the 90 days.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../domain/emergency_keys.dart';
import '../foundation/custom_icons.dart';
import '../foundation/tokens.dart';
import '../foundation/widgets.dart';

/// Strict double-confirm page before one key is spent.
///
/// Pops `true` only after [onUseKey] confirms the key was spent
/// natively; pops `false`/null when the user keeps the lock.
class EmergencyKeyPage extends StatefulWidget {
  /// Creates the key confirm page.
  const EmergencyKeyPage({
    required this.keysLeft,
    required this.onUseKey,
    super.key,
  });

  /// Keys left for the 90 days, shown before anything is spent.
  final int keysLeft;

  /// Spends one key natively; true when spent.
  final Future<bool> Function() onUseKey;

  @override
  State<EmergencyKeyPage> createState() => _EmergencyKeyPageState();
}

class _EmergencyKeyPageState extends State<EmergencyKeyPage> {
  final TextEditingController _phrase = TextEditingController();
  int _step = 0;
  String? _error;
  bool _busy = false;
  Timer? _holdTimer;
  int _holdSecondsLeft = 3;

  @override
  void dispose() {
    _holdTimer?.cancel();
    _phrase.dispose();
    super.dispose();
  }

  void _continue() {
    if (_phrase.text.trim().toUpperCase() == emergencyKeyPhrase) {
      setState(() {
        _step = 1;
        _error = null;
      });
    } else {
      setState(() => _error = 'Type KEY exactly to continue.');
    }
  }

  void _holdStart() {
    if (_busy) {
      return;
    }
    _holdTimer?.cancel();
    setState(() => _holdSecondsLeft = 3);
    _holdTimer = Timer.periodic(const Duration(seconds: 1), (Timer timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() => _holdSecondsLeft -= 1);
      if (_holdSecondsLeft <= 0) {
        timer.cancel();
        unawaited(_spend());
      }
    });
  }

  void _holdEnd() {
    _holdTimer?.cancel();
    if (mounted && !_busy) {
      setState(() => _holdSecondsLeft = 3);
    }
  }

  Future<void> _spend() async {
    setState(() => _busy = true);
    final bool spent = await widget.onUseKey();
    if (!mounted) {
      return;
    }
    if (spent) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _busy = false;
        _step = 0;
        _phrase.clear();
        _error =
            'No key was used. No keys left, or time could not '
            'be trusted. The lock stays.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final int left = widget.keysLeft;
    final int after = left - 1;
    return DetailPage(
      icon: CustomIconName.key,
      title: 'Use one key?',
      subtitle: 'You have $left ${left == 1 ? 'key' : 'keys'} left.',
      children: <Widget>[
        const Text(
          'This cancels only this lock. It stays open until '
          'this lock would have ended. The next lock is normal. '
          'Emergency calls never need a key.',
          style: AppType.bodySecondary,
        ),
        const SizedBox(height: AppSpacing.md),
        Text(
          'After this, $after ${after == 1 ? 'key' : 'keys'} '
          'left for the 90 days.',
          style: AppType.body.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: AppSpacing.xl),
        if (_step == 0) ...<Widget>[
          TextField(
            controller: _phrase,
            textCapitalization: TextCapitalization.characters,
            inputFormatters: <TextInputFormatter>[
              FilteringTextInputFormatter.allow(RegExp('[a-zA-Z]')),
              LengthLimitingTextInputFormatter(3),
            ],
            decoration: const InputDecoration(
              labelText: 'Type KEY',
              hintText: 'KEY',
            ),
            onSubmitted: (_) => _continue(),
          ),
          if (_error != null) ...<Widget>[
            const SizedBox(height: AppSpacing.md),
            Text(_error!, style: AppType.bodySecondary),
          ],
          const SizedBox(height: AppSpacing.xl),
          PrimaryButton(label: 'Continue', onPressed: _continue),
        ] else ...<Widget>[
          const Text(
            'Are you sure? Press and hold the button for '
            '3 seconds to spend one key. Let go to cancel.',
            style: AppType.bodySecondary,
          ),
          const SizedBox(height: AppSpacing.xl),
          GestureDetector(
            onTapDown: (_) => _holdStart(),
            onTapUp: (_) => _holdEnd(),
            onTapCancel: _holdEnd,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 16),
              decoration: BoxDecoration(
                color: AppColors.accent,
                borderRadius: BorderRadius.circular(AppRadii.md),
              ),
              child: Text(
                _busy
                    ? 'Using one key...'
                    : _holdSecondsLeft < 3
                    ? 'Keep holding... $_holdSecondsLeft'
                    : 'Press and hold to use one key',
                textAlign: TextAlign.center,
                style: AppType.button.copyWith(color: AppColors.onAccent),
              ),
            ),
          ),
        ],
        const SizedBox(height: AppSpacing.md),
        SecondaryButton(
          label: 'Keep the lock',
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
        ),
      ],
    );
  }
}
