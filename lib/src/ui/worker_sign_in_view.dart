import 'package:data_repository/data_repository.dart';
import 'package:flutter/material.dart';

import 'worker_style.dart';

/// Username and password sign-in with DataRepository's auth. Calls
/// [onSignedIn] once the worker is signed in.
class WorkerSignInView extends StatefulWidget {
  const WorkerSignInView({
    super.key,
    required this.onSignedIn,
    this.appId = 'com.iwayplus.navigation',
    this.title = 'Sign in',
    this.subtitle,
  });

  final VoidCallback onSignedIn;

  /// The `appId` sent with the sign-in.
  final String appId;
  final String title;

  /// Under the title; "With your worker account on (server)." when null.
  final String? subtitle;

  @override
  State<WorkerSignInView> createState() => _WorkerSignInViewState();
}

class _WorkerSignInViewState extends State<WorkerSignInView> {
  final _username = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  String? _message;

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _signIn() async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final r = await DataRepository.instance.auth.signIn(
        username: _username.text.trim(),
        password: _password.text,
        appId: widget.appId,
      );
      _password.clear();
      if (r.success) {
        widget.onSignedIn();
        return;
      }
      _message = r.message ?? 'Sign-in failed';
    } catch (e) {
      _message = e.toString();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final host = DataRepository.isReady ? Uri.parse(DataRepository.instance.config.baseUrl).host : null;
    final theme = Theme.of(context).textTheme;
    return Scaffold(
      body: SafeArea(
        child: AutofillGroup(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(24, 64, 24, 24),
            children: [
              Text(widget.title, style: theme.headlineLarge),
              const SizedBox(height: 8),
              Text(
                widget.subtitle ?? (host == null ? 'With your worker account.' : 'With your worker account on $host.'),
                style: theme.bodyLarge?.copyWith(color: WorkerColors.muted),
              ),
              const SizedBox(height: 32),
              TextField(
                controller: _username,
                autofillHints: const [AutofillHints.username],
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(labelText: 'Username'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _password,
                obscureText: true,
                autofillHints: const [AutofillHints.password],
                decoration: const InputDecoration(labelText: 'Password'),
                onSubmitted: (_) => _signIn(),
              ),
              if (_message != null)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Text(_message!, style: const TextStyle(color: WorkerColors.red, fontSize: 15)),
                ),
              const SizedBox(height: 28),
              WorkerButton(label: 'Sign in', busy: _busy, onPressed: _signIn),
            ],
          ),
        ),
      ),
    );
  }
}
