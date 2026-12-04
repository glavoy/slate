import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../providers/auth_provider.dart';
import '../providers/supabase_provider.dart';
import '../services/session_service.dart';

/// [resetRequest] asks for the email to send a recovery code to;
/// [resetVerify] takes that code plus the new password. A code rather than
/// a reset link, because the app registers no deep-link URL scheme.
enum _Mode { signIn, signUp, resetRequest, resetVerify }

class AuthScreen extends ConsumerStatefulWidget {
  const AuthScreen({super.key});

  @override
  ConsumerState<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends ConsumerState<AuthScreen> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmController = TextEditingController();
  final _codeController = TextEditingController();
  _Mode _mode = _Mode.signIn;
  bool _busy = false;
  String? _error;
  String? _info;

  /// Set once the recovery code is accepted. The code is single-use and
  /// accepting it signs the user in, so a retry after a failed password
  /// update only repeats the update.
  bool _codeVerified = false;

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    _confirmController.dispose();
    _codeController.dispose();
    super.dispose();
  }

  void _switchTo(_Mode mode, {String? info}) {
    setState(() {
      _mode = mode;
      _error = null;
      _info = info;
      _passwordController.clear();
      _confirmController.clear();
      if (mode != _Mode.resetVerify) _codeController.clear();
    });
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    await _run(switch (_mode) {
      _Mode.signIn => _signIn,
      _Mode.signUp => _signUp,
      _Mode.resetRequest => _sendResetCode,
      _Mode.resetVerify => _verifyAndReset,
    });
  }

  /// Runs [action] with the busy spinner up, showing any error it throws.
  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    try {
      await action();
    } on AuthException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = 'Something went wrong: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  SupabaseClient get _client => ref.read(supabaseClientProvider);
  String get _email => _emailController.text.trim();

  Future<void> _signIn() async {
    await _client.auth.signInWithPassword(
      email: _email,
      password: _passwordController.text,
    );
  }

  Future<void> _signUp() async {
    final res = await _client.auth.signUp(
      email: _email,
      password: _passwordController.text,
    );
    if (mounted && res.session == null) {
      _switchTo(
        _Mode.signIn,
        info: 'Check your email to confirm your account, then sign in.',
      );
    }
  }

  Future<void> _sendResetCode() async {
    await _client.auth.resetPasswordForEmail(_email);
    if (!mounted) return;
    _codeVerified = false;
    _switchTo(
      _Mode.resetVerify,
      info: 'If an account exists for that email, we sent it a code.',
    );
  }

  Future<void> _verifyAndReset() async {
    final recovery = ref.read(passwordRecoveryInProgressProvider.notifier);
    if (!_codeVerified) {
      // Hold the auth gate on this screen before the session appears.
      recovery.set(true);
      try {
        await _client.auth.verifyOTP(
          type: OtpType.recovery,
          email: _email,
          token: _codeController.text.trim(),
        );
      } catch (_) {
        recovery.set(false);
        rethrow;
      }
      if (mounted) setState(() => _codeVerified = true);
    }
    await _client.auth.updateUser(
      UserAttributes(password: _passwordController.text),
    );
    // Lets the gate show the main screen; this screen is disposed.
    recovery.set(false);
  }

  Future<void> _backToSignIn() async {
    if (_codeVerified) {
      // The accepted code signed the user in, but no new password was saved:
      // don't leave them half signed in.
      await _run(() => SessionService.signOut(_client));
      _codeVerified = false;
    }
    ref.read(passwordRecoveryInProgressProvider.notifier).set(false);
    if (mounted) _switchTo(_Mode.signIn);
  }

  Future<void> _resendCode() async {
    await _run(() async {
      await _client.auth.resetPasswordForEmail(_email);
      if (mounted) setState(() => _info = 'We sent a new code.');
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isReset = _mode == _Mode.resetRequest || _mode == _Mode.resetVerify;
    final needsPassword = _mode != _Mode.resetRequest;
    final isNewPassword = _mode == _Mode.signUp || _mode == _Mode.resetVerify;

    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Form(
              key: _formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Image.asset('assets/icon/slate.png', height: 64, width: 64),
                  const SizedBox(height: 16),
                  Text(
                    'Slate',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                      letterSpacing: 1.2,
                    ),
                  ),
                  if (isReset) ...[
                    const SizedBox(height: 8),
                    Text(
                      _mode == _Mode.resetRequest
                          ? "Enter your email and we'll send you a code to "
                                'reset your password.'
                          : 'Enter the code from the email and choose a new '
                                'password.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium,
                    ),
                  ],
                  const SizedBox(height: 32),
                  TextFormField(
                    key: const ValueKey('auth_email'),
                    controller: _emailController,
                    decoration: const InputDecoration(
                      labelText: 'Email',
                      border: OutlineInputBorder(),
                    ),
                    keyboardType: TextInputType.emailAddress,
                    autocorrect: false,
                    autofillHints: const [AutofillHints.email],
                    enabled: !_busy,
                    readOnly: _mode == _Mode.resetVerify,
                    validator: (v) {
                      final value = v?.trim() ?? '';
                      if (value.isEmpty) return 'Required';
                      if (!value.contains('@')) return 'Invalid email';
                      return null;
                    },
                    onFieldSubmitted: (_) =>
                        _busy || needsPassword ? null : _submit(),
                  ),
                  if (_mode == _Mode.resetVerify && !_codeVerified) ...[
                    const SizedBox(height: 12),
                    TextFormField(
                      key: const ValueKey('auth_code'),
                      controller: _codeController,
                      decoration: const InputDecoration(
                        labelText: 'Code',
                        border: OutlineInputBorder(),
                      ),
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(10),
                      ],
                      autocorrect: false,
                      autofillHints: const [AutofillHints.oneTimeCode],
                      enabled: !_busy,
                      validator: (v) {
                        final value = v?.trim() ?? '';
                        if (value.isEmpty) return 'Required';
                        if (value.length < 6) return 'Enter the full code';
                        return null;
                      },
                    ),
                  ],
                  if (needsPassword) ...[
                    const SizedBox(height: 12),
                    TextFormField(
                      key: const ValueKey('auth_password'),
                      controller: _passwordController,
                      decoration: InputDecoration(
                        labelText: _mode == _Mode.resetVerify
                            ? 'New password'
                            : 'Password',
                        border: const OutlineInputBorder(),
                      ),
                      obscureText: true,
                      enabled: !_busy,
                      autofillHints: [
                        isNewPassword
                            ? AutofillHints.newPassword
                            : AutofillHints.password,
                      ],
                      validator: (v) {
                        if ((v ?? '').isEmpty) return 'Required';
                        if (isNewPassword && (v ?? '').length < 6) {
                          return 'At least 6 characters';
                        }
                        return null;
                      },
                      onFieldSubmitted: (_) =>
                          _busy || _mode == _Mode.resetVerify
                          ? null
                          : _submit(),
                    ),
                  ],
                  if (_mode == _Mode.signIn)
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: _busy
                            ? null
                            : () => _switchTo(_Mode.resetRequest),
                        child: const Text('Forgot password?'),
                      ),
                    ),
                  if (_mode == _Mode.resetVerify) ...[
                    const SizedBox(height: 12),
                    TextFormField(
                      key: const ValueKey('auth_confirm_password'),
                      controller: _confirmController,
                      decoration: const InputDecoration(
                        labelText: 'Confirm new password',
                        border: OutlineInputBorder(),
                      ),
                      obscureText: true,
                      enabled: !_busy,
                      autofillHints: const [AutofillHints.newPassword],
                      validator: (v) {
                        if ((v ?? '').isEmpty) return 'Required';
                        if (v != _passwordController.text) {
                          return "Passwords don't match";
                        }
                        return null;
                      },
                      onFieldSubmitted: (_) => _busy ? null : _submit(),
                    ),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      _error!,
                      style: TextStyle(color: theme.colorScheme.error),
                      textAlign: TextAlign.center,
                    ),
                  ],
                  if (_info != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      _info!,
                      style: TextStyle(color: theme.colorScheme.primary),
                      textAlign: TextAlign.center,
                    ),
                  ],
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: _busy ? null : _submit,
                    child: _busy
                        ? const SizedBox(
                            height: 18,
                            width: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Text(switch (_mode) {
                            _Mode.signIn => 'Sign in',
                            _Mode.signUp => 'Create account',
                            _Mode.resetRequest => 'Send code',
                            _Mode.resetVerify => 'Reset password',
                          }),
                  ),
                  const SizedBox(height: 8),
                  if (_mode == _Mode.resetVerify && !_codeVerified)
                    TextButton(
                      onPressed: _busy ? null : _resendCode,
                      child: const Text('Resend code'),
                    ),
                  TextButton(
                    onPressed: _busy
                        ? null
                        : switch (_mode) {
                            _Mode.signIn => () => _switchTo(_Mode.signUp),
                            _Mode.signUp => () => _switchTo(_Mode.signIn),
                            _Mode.resetRequest ||
                            _Mode.resetVerify => _backToSignIn,
                          },
                    child: Text(switch (_mode) {
                      _Mode.signIn => "Don't have an account? Sign up",
                      _Mode.signUp => 'Already have an account? Sign in',
                      _Mode.resetRequest ||
                      _Mode.resetVerify => 'Back to sign in',
                    }),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
