import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../state/app_state.dart';
import 'landowner_shell.dart';
import 'login_screen.dart';
import 'manager_shell.dart';
import 'worker_shell.dart';

/// Stable navigation target used throughout login/otp/logout flows.
/// Routes to the correct role-specific shell without callers needing
/// to know which role is active.
class AppShell extends StatelessWidget {
  const AppShell({super.key});
  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();

    // role only carries meaning once a user is loaded; without a session it
    // would silently fall through to the default shell.
    if (!app.isAuthenticated) return const LoginScreen();

    return switch (app.role) {
      'manager' => const ManagerShell(),
      'worker' => const WorkerShell(),
      _ => const LandownerShell(),
    };
  }
}
