import 'package:flutter/material.dart';
import '../manager_theme.dart';
import 'package:provider/provider.dart';
import '../state/app_state.dart';
import 'landowner_shell.dart';
import 'login_screen.dart';
import 'manager_shell.dart';
import 'settings_detail_screen.dart';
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

    // The shell is on screen: a notification that launched the app can open now.
    if (!app.shellReady) {
      WidgetsBinding.instance.addPostFrameCallback((_) => app.shellShown());
    }

    final Widget shell = switch (app.role) {
      'manager' => const ManagerShell(),
      'worker' => const WorkerShell(),
      _ => const LandownerShell(),
    };
    final banner = _banner(context, app);
    if (banner == null) return shell;

    return Column(
      children: [
        banner,
        Expanded(child: MediaQuery.removePadding(context: context, removeTop: true, child: shell)),
      ],
    );
  }

  /// One line above every screen when the data or the queue needs saying:
  ///  * offline — the farm as it was at the last sync, and how much is waiting;
  ///  * back online with work still to send — that it is being sent;
  ///  * a load that failed with no offline copy — that this may be sample data.
  /// Tapping it opens Offline & sync.
  Widget? _banner(BuildContext context, AppState app) {
    final waiting = app.outbox.length;
    final String text;
    final IconData icon;
    if (app.isOffline) {
      final at = app.offlineDataSavedAt ?? app.lastSyncedAt;
      text = [
        'Offline',
        if (at != null) 'showing your data from ${_ago(at)}',
        if (waiting > 0) '$waiting waiting to sync',
      ].join(' · ');
      icon = Icons.cloud_off;
    } else if (waiting > 0) {
      text = app.syncing
          ? 'Back online · sending $waiting saved item${waiting == 1 ? '' : 's'}…'
          : '$waiting item${waiting == 1 ? '' : 's'} waiting to sync';
      icon = Icons.cloud_upload_outlined;
    } else if (app.loadFailed) {
      text = 'Some of your farm’s data could not be loaded. What you see may be sample data.';
      icon = Icons.cloud_off;
    } else {
      return null;
    }

    return Material(
      color: MColors.warnBannerBg,
      child: InkWell(
        onTap: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const SettingsDetailScreen(title: 'Offline & sync'))),
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 6, 6),
            child: Row(
              children: [
                Icon(icon, size: 18, color: MColors.warnBannerInk),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(text,
                      style: MText.secondary(color: MColors.warnBannerInk, weight: FontWeight.w500)),
                ),
                if (app.syncing)
                  const Padding(
                    padding: EdgeInsets.all(12),
                    child: SizedBox(
                        width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: MColors.forest)),
                  )
                else
                  TextButton(
                      onPressed: app.syncNow,
                      child: Text('Sync', style: MText.secondary(color: MColors.forest, weight: FontWeight.w700))),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// "5 min ago", "2 h ago", "yesterday".
String _ago(DateTime at) {
  final d = DateTime.now().difference(at);
  if (d.inMinutes < 1) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  if (d.inDays == 1) return 'yesterday';
  return '${d.inDays} days ago';
}
