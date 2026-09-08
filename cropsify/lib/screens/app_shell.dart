import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../state/app_state.dart';
import 'landowner_shell.dart';
import 'manager_shell.dart';
import 'worker_shell.dart';

/// Stable navigation target used throughout login/otp/logout flows.
/// Routes to the correct role-specific shell without callers needing
/// to know which role is active.
class AppShell extends StatelessWidget {
  const AppShell({super.key});
  @override
  Widget build(BuildContext context) {
    final role = context.watch<AppState>().role;
    return switch (role) {
      'manager' => const ManagerShell(),
      'worker' => const WorkerShell(),
      _ => const LandownerShell(),
    };
  }
}
