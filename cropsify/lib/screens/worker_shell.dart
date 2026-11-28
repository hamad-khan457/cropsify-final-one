import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../l10n/l10n.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/listen_button.dart';
import '../widgets/profile_avatar.dart';
import 'ai_chat_screen.dart';
import 'messages_screen.dart';
import 'notifications_screen.dart';
import 'profile_screen.dart';
import 'tabs/worker_today_tab.dart';
import 'tabs/worker_tasks_tab.dart';
import 'tabs/worker_attendance_tab.dart';
import 'tabs/worker_wallet_tab.dart';

class WorkerShell extends StatelessWidget {
  const WorkerShell({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final l = AppLocalizations.of(context);
    final rtl = app.lang == 'ur';
    // Messages is the fifth nav item in the mock; it pushes a screen rather
    // than switching tabs, so it owns no index in the IndexedStack.
    final navItems = [
      (Icons.home_outlined, l.workerToday),
      (Icons.task_alt_outlined, l.workerTasks),
      (Icons.schedule_outlined, l.workerAttend),
      (Icons.account_balance_wallet_outlined, l.workerWallet),
      (Icons.chat_bubble_outline, l.workerMessages),
    ];

    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 4, 22, 14),
              child: Row(
                children: [
                  const ProfileAvatar(size: 40, initialsSize: 15),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(l.workerKicker, style: AppText.kicker(size: 9)),
                        const SizedBox(height: 2),
                        Text(app.displayName,
                            maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.serif(size: 20)),
                      ],
                    ),
                  ),
                  // Mock order: advisor, language, notifications, menu — 14px apart.
                  _iconBtn(Icons.auto_awesome_outlined,
                      iconColor: AppColors.brass,
                      onTap: () =>
                          Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AiChatScreen()))),
                  const SizedBox(width: 14),
                  _LangButton(label: l.workerSwitchLanguage, rtl: rtl, onTap: app.toggleLang),
                  const SizedBox(width: 14),
                  _iconBtn(Icons.notifications_none,
                      badge: app.unreadNotifCount > 0,
                      onTap: () => Navigator.of(context)
                          .push(MaterialPageRoute(builder: (_) => const NotificationsScreen()))),
                  const SizedBox(width: 14),
                  _iconBtn(Icons.menu,
                      onTap: () =>
                          Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ProfileScreen()))),
                ],
              ),
            ),
            const Divider(height: 1, color: AppColors.line),
            Expanded(
              child: Stack(
                children: [
                  IndexedStack(
                    index: app.workerTab,
                    children: [
                      WorkerTodayTab(onViewAllTasks: () => app.setWorkerTab(1)),
                      const WorkerTasksTab(),
                      const WorkerAttendanceTab(),
                      const WorkerWalletTab(),
                    ],
                  ),
                  // Reads the open tab's main instruction aloud (FR1.37), for a
                  // worker who reads little. Each tab says what that is.
                  PositionedDirectional(
                    end: 18,
                    bottom: 16,
                    child: ListenButton(
                      key: const ValueKey('worker-listen'),
                      size: 46,
                      text: () => _spokenSummary(l, app),
                    ),
                  ),
                ],
              ),
            ),
            Container(
              decoration: const BoxDecoration(
                  color: AppColors.linen, border: Border(top: BorderSide(color: AppColors.line))),
              padding: const EdgeInsets.fromLTRB(8, 10, 8, 24),
              child: Row(
                children: List.generate(navItems.length, (i) {
                  final isMessages = i == 4;
                  final on = !isMessages && app.workerTab == i;
                  final color = on ? AppColors.ink : const Color(0xFFA7ADA2);
                  return Expanded(
                    child: InkWell(
                      onTap: () => isMessages
                          ? Navigator.of(context)
                              .push(MaterialPageRoute(builder: (_) => const MessagesScreen()))
                          : app.setWorkerTab(i),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Column(
                          children: [
                            Icon(navItems[i].$1, size: 19, color: color),
                            const SizedBox(height: 7),
                            Text(
                              rtl ? navItems[i].$2 : navItems[i].$2.toUpperCase(),
                              maxLines: 1,
                              style: rtl
                                  ? AppText.urdu(size: 9.5, color: color, height: 1.4)
                                  : AppText.sans(
                                      size: 8.5,
                                      color: color,
                                      weight: FontWeight.w600,
                                      letterSpacing: 8.5 * .14),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _spokenSummary(AppLocalizations l, AppState app) => switch (app.workerTab) {
        0 => WorkerTodayTab.spokenSummary(l, app),
        1 => WorkerTasksTab.spokenSummary(l, app),
        2 => WorkerAttendanceTab.spokenSummary(l, app),
        _ => WorkerWalletTab.spokenSummary(l, app),
      };

  Widget _iconBtn(IconData icon,
      {bool badge = false, Color iconColor = AppColors.ink, VoidCallback? onTap}) {
    return SizedBox(
      width: 38,
      height: 38,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          OutlinedButton(
            onPressed: onTap,
            style: OutlinedButton.styleFrom(
              padding: EdgeInsets.zero,
              side: const BorderSide(color: AppColors.line2),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(3)),
            ),
            child: Icon(icon, size: 17, color: iconColor),
          ),
          if (badge)
            Positioned(
              top: 7,
              right: 8,
              child: Container(
                  width: 5,
                  height: 5,
                  decoration:
                      const BoxDecoration(shape: BoxShape.circle, color: Color(0xFF9A4B3C))),
            ),
        ],
      ),
    );
  }
}

/// The worker-only language pill: a 38px-high outlined button carrying a globe
/// glyph and the language it would switch to.
class _LangButton extends StatelessWidget {
  final String label;
  final bool rtl;
  final VoidCallback onTap;
  const _LangButton({required this.label, required this.rtl, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 38,
      child: OutlinedButton(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          side: const BorderSide(color: AppColors.line2),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(3)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.language, size: 14, color: AppColors.forest),
            const SizedBox(width: 6),
            Text(label,
                style: rtl
                    ? AppText.sans(size: 9.5, weight: FontWeight.w600, letterSpacing: 9.5 * .08)
                    : AppText.urdu(size: 9.5, height: 1.4)),
          ],
        ),
      ),
    );
  }
}
