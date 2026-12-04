import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'providers/auth_provider.dart';
import 'providers/task_providers.dart';
import 'providers/theme_provider.dart';
import 'services/session_service.dart';
import 'screens/auth_screen.dart';
import 'screens/main_screen.dart';
import 'sync/sync_service.dart';

class SlateApp extends ConsumerStatefulWidget {
  const SlateApp({super.key});

  @override
  ConsumerState<SlateApp> createState() => _SlateAppState();
}

class _SlateAppState extends ConsumerState<SlateApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ref.listenManual(authStateProvider, (previous, next) {
      next.whenData((authState) {
        if (authState.event == AuthChangeEvent.signedOut) {
          unawaited(_clearSignedOutSession());
        }
      });
    });
  }

  Future<void> _clearSignedOutSession() async {
    await SessionService.clearSignedOutData();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        // Foreground: re-subscribe realtime, restart the safety timer, and
        // reconcile with the other device.
        SyncService.instance.syncSoonAfterResume();
        // Re-evaluate due alerts at once rather than waiting out the
        // one-minute tick after waking from sleep.
        ref.invalidate(taskListProvider);
      case AppLifecycleState.paused:
        // Background: flush pending writes, then drop the realtime socket and
        // foreground timer so a backgrounded app holds no open connection.
        SyncService.instance.pause();
      case AppLifecycleState.inactive:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(themeNotifierProvider);

    return MaterialApp(
      title: 'Slate',
      debugShowCheckedModeBanner: false,
      themeMode: themeMode,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF5B8DEF),
          brightness: Brightness.light,
        ),
        useMaterial3: true,
      ),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF5B8DEF),
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: const AuthGate(),
    );
  }
}

/// Shows [AuthScreen] until a user is signed in, and keeps showing it while a
/// password reset is finishing (see [PasswordRecoveryInProgress]).
class AuthGate extends ConsumerWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(currentUserProvider);
    final recovering = ref.watch(passwordRecoveryInProgressProvider);
    return user == null || recovering ? const AuthScreen() : const MainScreen();
  }
}
