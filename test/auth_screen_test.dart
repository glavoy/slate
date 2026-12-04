import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slate/app.dart';
import 'package:slate/providers/auth_provider.dart';
import 'package:slate/providers/supabase_provider.dart';
import 'package:slate/screens/auth_screen.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _FakeAuth extends Fake implements GoTrueClient {
  final calls = <String>[];
  String? verifiedToken;
  String? newPassword;
  bool failUpdate = false;
  void Function()? onUpdate;

  @override
  Future<void> resetPasswordForEmail(
    String email, {
    String? redirectTo,
    String? captchaToken,
  }) async {
    calls.add('reset:$email');
  }

  @override
  Future<AuthResponse> verifyOTP({
    String? email,
    String? phone,
    String? token,
    required OtpType type,
    String? redirectTo,
    String? captchaToken,
    String? tokenHash,
  }) async {
    calls.add('verify:${type.name}:$email');
    verifiedToken = token;
    return AuthResponse();
  }

  @override
  Future<UserResponse> updateUser(
    UserAttributes attributes, {
    String? emailRedirectTo,
  }) async {
    calls.add('update');
    onUpdate?.call();
    if (failUpdate) {
      throw const AuthException(
        'New password should be different from the old password.',
      );
    }
    newPassword = attributes.password;
    return UserResponse.fromJson({
      'id': 'u1',
      'app_metadata': <String, dynamic>{},
      'user_metadata': <String, dynamic>{},
      'aud': 'authenticated',
      'created_at': '',
    });
  }
}

class _FakeClient extends Fake implements SupabaseClient {
  _FakeClient(this.auth);

  @override
  final GoTrueClient auth;
}

void main() {
  late _FakeAuth auth;
  late ProviderContainer container;

  Future<void> pumpAuthScreen(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    auth = _FakeAuth();
    container = ProviderContainer(
      overrides: [supabaseClientProvider.overrideWithValue(_FakeClient(auth))],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: AuthScreen()),
      ),
    );
  }

  Future<void> goToVerifyStep(WidgetTester tester) async {
    await tester.tap(find.text('Forgot password?'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('auth_email')),
      'me@example.com',
    );
    await tester.tap(find.text('Send code'));
    await tester.pumpAndSettle();
  }

  Future<void> fillReset(
    WidgetTester tester, {
    String code = '123456',
    String password = 'newpass1',
    String? confirm,
  }) async {
    await tester.enterText(find.byKey(const ValueKey('auth_code')), code);
    await tester.enterText(
      find.byKey(const ValueKey('auth_password')),
      password,
    );
    await tester.enterText(
      find.byKey(const ValueKey('auth_confirm_password')),
      confirm ?? password,
    );
  }

  testWidgets('"Forgot password?" shows only in sign-in mode', (tester) async {
    await pumpAuthScreen(tester);
    expect(find.text('Forgot password?'), findsOneWidget);

    await tester.tap(find.text("Don't have an account? Sign up"));
    await tester.pumpAndSettle();
    expect(find.text('Forgot password?'), findsNothing);
  });

  testWidgets('sending a code moves to the code and new-password step', (
    tester,
  ) async {
    await pumpAuthScreen(tester);
    await goToVerifyStep(tester);

    expect(auth.calls, ['reset:me@example.com']);
    expect(find.byKey(const ValueKey('auth_code')), findsOneWidget);
    expect(find.text('Reset password'), findsOneWidget);
    expect(find.text('Resend code'), findsOneWidget);
  });

  testWidgets('reset step validates the code and the password match', (
    tester,
  ) async {
    await pumpAuthScreen(tester);
    await goToVerifyStep(tester);

    await fillReset(tester, code: '123', confirm: 'different');
    await tester.tap(find.text('Reset password'));
    await tester.pumpAndSettle();

    expect(find.text('Enter the full code'), findsOneWidget);
    expect(find.text("Passwords don't match"), findsOneWidget);
    expect(auth.calls, ['reset:me@example.com']);
  });

  testWidgets('a valid code saves the new password and releases the gate', (
    tester,
  ) async {
    await pumpAuthScreen(tester);
    await goToVerifyStep(tester);
    bool? heldDuringUpdate;
    auth.onUpdate = () =>
        heldDuringUpdate = container.read(passwordRecoveryInProgressProvider);

    await fillReset(tester);
    await tester.tap(find.text('Reset password'));
    await tester.pumpAndSettle();

    expect(auth.calls, [
      'reset:me@example.com',
      'verify:recovery:me@example.com',
      'update',
    ]);
    expect(auth.verifiedToken, '123456');
    expect(auth.newPassword, 'newpass1');
    expect(heldDuringUpdate, isTrue);
    expect(container.read(passwordRecoveryInProgressProvider), isFalse);
  });

  testWidgets('a failed password update keeps the screen and skips re-verify', (
    tester,
  ) async {
    await pumpAuthScreen(tester);
    await goToVerifyStep(tester);
    auth.failUpdate = true;

    await fillReset(tester);
    await tester.tap(find.text('Reset password'));
    await tester.pumpAndSettle();

    expect(
      find.text('New password should be different from the old password.'),
      findsOneWidget,
    );
    expect(container.read(passwordRecoveryInProgressProvider), isTrue);
    // The single-use code was accepted, so its field is gone.
    expect(find.byKey(const ValueKey('auth_code')), findsNothing);

    auth.failUpdate = false;
    await tester.enterText(
      find.byKey(const ValueKey('auth_password')),
      'another1',
    );
    await tester.enterText(
      find.byKey(const ValueKey('auth_confirm_password')),
      'another1',
    );
    await tester.tap(find.text('Reset password'));
    await tester.pumpAndSettle();

    expect(auth.calls.where((c) => c.startsWith('verify')), hasLength(1));
    expect(auth.newPassword, 'another1');
    expect(container.read(passwordRecoveryInProgressProvider), isFalse);
  });

  testWidgets('AuthGate keeps the auth screen while a reset is finishing', (
    tester,
  ) async {
    const user = User(
      id: 'u1',
      appMetadata: {},
      userMetadata: {},
      aud: 'authenticated',
      createdAt: '',
    );
    final gateContainer = ProviderContainer(
      overrides: [
        currentUserProvider.overrideWithValue(user),
        supabaseClientProvider.overrideWithValue(_FakeClient(_FakeAuth())),
      ],
    );
    addTearDown(gateContainer.dispose);
    gateContainer.read(passwordRecoveryInProgressProvider.notifier).set(true);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: gateContainer,
        child: const MaterialApp(home: AuthGate()),
      ),
    );

    expect(find.byType(AuthScreen), findsOneWidget);
  });
}
