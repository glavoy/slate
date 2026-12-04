import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'supabase_provider.dart';

part 'auth_provider.g.dart';

@riverpod
// ignore: deprecated_member_use_from_same_package
Stream<AuthState> authState(Ref ref) {
  final client = ref.watch(supabaseClientProvider);
  return client.auth.onAuthStateChange;
}

@riverpod
// ignore: deprecated_member_use_from_same_package
User? currentUser(Ref ref) {
  ref.watch(authStateProvider);
  return ref.watch(supabaseClientProvider).auth.currentUser;
}

/// True while the sign-in screen's "Forgot password" flow is mid-reset.
///
/// Verifying the emailed recovery code signs the user in, which would make
/// the auth gate swap to the main screen before the new password is saved.
/// The gate keeps showing [AuthScreen] while this is set, so a failed
/// password update can still be shown and retried there.
@Riverpod(keepAlive: true)
class PasswordRecoveryInProgress extends _$PasswordRecoveryInProgress {
  @override
  bool build() => false;

  void set(bool value) => state = value;
}
