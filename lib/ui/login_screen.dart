/// Login + reinstall restore.
///
/// Signing in on a fresh install pulls the active contract and locked
/// rules from the server and re-arms every blocker — reinstalling is
/// not an escape. The restore is logged as a `reinstall_restore`
/// bypass event by the app root.
library;

import 'package:flutter/material.dart';

import '../data/contract_store.dart';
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
  });

  /// Backend client (login + active-contract fetch).
  final SupabaseRpcClient backend;

  /// Restore handler owned by the app root (persist, sync, log).
  final RestoreCallback onRestore;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  bool _busy = false;
  String? _error;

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
        setState(() {
          _busy = false;
          _error = 'No active contract on this account. '
              'Sign a new contract from onboarding.';
        });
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
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Restore contract')),
      body: ListView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        children: <Widget>[
          const Text('Already signed?', style: AppType.title),
          const SizedBox(height: AppSpacing.sm),
          const Text(
            'Log in to pull your active contract and locked rules from '
            'the server. Blockers re-arm immediately; the restore is '
            'logged. Reinstalling does not reset the 90 days.',
            style: AppType.bodySecondary,
          ),
          const SizedBox(height: AppSpacing.lg),
          if (!widget.backend.isConfigured)
            const ErrorBanner(
              'Backend is not configured in this build, so restore is '
              'unavailable. A locally signed contract still enforces.',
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
          if (_error != null) ...<Widget>[
            ErrorBanner(_error!),
            const SizedBox(height: AppSpacing.md),
          ],
          PrimaryButton(
            label: 'Log in and restore',
            busy: _busy,
            onPressed: widget.backend.isConfigured ? _loginAndRestore : null,
          ),
        ],
      ),
    );
  }
}
