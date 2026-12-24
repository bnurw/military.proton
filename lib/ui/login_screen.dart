/// Login + reinstall restore.
///
/// Signing in on a fresh install pulls the active contract and locked
/// rules from the server and re-arms every blocker — reinstalling is
/// not an escape. The restore is logged as a `reinstall_restore`
/// bypass event by the app root.
library;

import 'dart:io' show SocketException;

import 'package:flutter/material.dart';

import '../data/contract_store.dart';
import '../domain/auth_session.dart';
import '../domain/contract.dart';
import '../foundation/tokens.dart';
import '../foundation/widgets.dart';

/// Callback after a successful restore. Returns an error message to
/// display, or null on success.
typedef RestoreCallback = Future<String?> Function(
  DisciplineContract contract,
  String sessionJson,
);

/// Email + password login that restores the signed contract.
class LoginScreen extends StatefulWidget {
  /// Creates the login screen.
  const LoginScreen({
    required this.backend,
    required this.onRestore,
    super.key,
    this.restoreGate = false,
    this.onSession,
  });

  /// Backend client (login + active-contract fetch).
  final SupabaseRpcClient backend;

  /// Restore handler owned by the app root (persist, sync, log).
  final RestoreCallback onRestore;

  /// True when shown as the mandatory restore gate (UI-04): a signed
  /// policy exists but is unreadable/cleared, so there is no way
  /// back to onboarding from here.
  final bool restoreGate;

  /// Persists a fresh session (sign-up / login without a contract
  /// to restore yet) so signing readiness survives restart.
  final Future<void> Function(String sessionJson)? onSession;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  bool _busy = false;
  String? _error;
  String? _notice;
  bool _signUpMode = false;

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _loginAndRestore() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final String sessionJson = await widget.backend.login(
        _emailController.text.trim(),
        _passwordController.text,
      );
      final DisciplineContract? contract =
          await widget.backend.fetchActiveContract();
      if (!mounted) {
        return;
      }
      if (contract == null) {
        if (widget.restoreGate) {
          setState(() {
            _busy = false;
            _error = 'No active contract on this account, but this '
                'device holds a signed policy. Log in with the '
                'account that signed it.';
          });
          return;
        }
        await widget.onSession?.call(sessionJson);
        if (!mounted) {
          return;
        }
        setState(() {
          _busy = false;
          _notice = 'Logged in. No active contract yet — sign from '
              'onboarding.';
        });
        Navigator.of(context).pop();
        return;
      }
      final String? failure = await widget.onRestore(contract, sessionJson);
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _error = failure;
      });
      if (failure == null) {
        Navigator.of(context).pop();
      }
    } on SupabaseException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _error = error.message;
      });
    } on FormatException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _error = 'Restore data could not be read: ${error.message}';
      });
    } on SocketException {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _error = 'No connection. Restore requires the server.';
      });
    }
  }

  Future<void> _signUp() async {
    final List<String> errors = validateSignUpInput(
      _emailController.text,
      _passwordController.text,
    );
    if (errors.isNotEmpty) {
      setState(() => _error = errors.join('\n'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      final ({SignUpOutcome outcome, String? sessionJson}) result =
          await widget.backend.signUp(
        _emailController.text.trim(),
        _passwordController.text,
      );
      if (!mounted) {
        return;
      }
      if (result.sessionJson != null) {
        await widget.onSession?.call(result.sessionJson!);
      }
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        if (result.outcome == SignUpOutcome.confirmationPending) {
          _notice = 'Account created. Verify your email, then log in '
              'here. Signing unlocks only after verification.';
          _signUpMode = false;
        } else {
          _notice = 'Account created and verified. You can now sign '
              'the contract from onboarding.';
          _signUpMode = false;
        }
      });
    } on SupabaseException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _error = error.message;
      });
    } on SocketException {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _error = 'No connection. Sign-up requires the server.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.restoreGate ? 'Restore required' : 'Restore contract',
        ),
        automaticallyImplyLeading: !widget.restoreGate,
      ),
      body: ListView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        children: <Widget>[
          Text(
            widget.restoreGate
                ? 'Your signed contract must be restored'
                : _signUpMode
                    ? 'Create your account'
                    : 'Already signed?',
            style: AppType.title,
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            widget.restoreGate
                ? 'A signed contract exists for this device but its '
                    'local copy is unreadable or was cleared. Log in '
                    'to restore it from the server — starting over '
                    'is not an option while the 90 days run.'
                : _signUpMode
                    ? 'Your contract binds to this verified account '
                        'and this device. Verify your email after '
                        'signing up, then log in.'
                    : 'Log in to pull your active contract and '
                        'locked rules from the server. Blockers '
                        're-arm immediately; the restore is logged. '
                        'Reinstalling does not reset the 90 days.',
            style: AppType.bodySecondary,
          ),
          const SizedBox(height: AppSpacing.lg),
          if (!widget.backend.isConfigured)
            const ErrorBanner(
              'Backend is not configured in this build '
              '(SUPABASE_URL / SUPABASE_ANON_KEY missing). Login, '
              'sign-up, signing, and restore are disabled — there '
              'is no local-only mode.',
            ),
          AppTextField(
            controller: _emailController,
            label: 'Email',
            keyboardType: TextInputType.emailAddress,
          ),
          AppTextField(
            controller: _passwordController,
            label: 'Password',
            obscureText: true,
          ),
          if (_notice != null) ...<Widget>[
            AppCard(child: Text(_notice!, style: AppType.body)),
            const SizedBox(height: AppSpacing.md),
          ],
          if (_error != null) ...<Widget>[
            ErrorBanner(_error!),
            const SizedBox(height: AppSpacing.md),
          ],
          PrimaryButton(
            label: _signUpMode ? 'Create account' : 'Log in and restore',
            busy: _busy,
            onPressed: widget.backend.isConfigured
                ? (_signUpMode ? _signUp : _loginAndRestore)
                : null,
          ),
          if (!widget.restoreGate) ...<Widget>[
            const SizedBox(height: AppSpacing.md),
            SecondaryButton(
              label: _signUpMode
                  ? 'Already have an account? Log in'
                  : 'New here? Create account',
            onPressed: () {
              setState(() {
                _signUpMode = !_signUpMode;
                _error = null;
                _notice = null;
              });
              },
            ),
          ],
        ],
      ),
    );
  }
}
