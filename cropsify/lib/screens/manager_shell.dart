import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/profile_avatar.dart';
import 'ai_chat_screen.dart';
import 'messages_screen.dart';
import 'notifications_screen.dart';
import 'profile_screen.dart';
import 'tabs/manager_today_tab.dart';
import 'tabs/manager_tasks_tab.dart';
import 'tabs/manager_workers_tab.dart';
import 'tabs/manager_ledger_tab.dart';
import 'tabs/manager_field_tab.dart';

class ManagerShell extends StatelessWidget {
  const ManagerShell({super.key});

  static const _navItems = [
    (Icons.today_outlined, 'Today'),
    (Icons.task_alt_outlined, 'Tasks'),
    (Icons.groups_outlined, 'Workers'),
    (Icons.account_balance_wallet_outlined, 'Ledger'),
    (Icons.grass_outlined, 'Field'),
  ];

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final tab = app.managerTab;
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
                        Text('Manager', style: AppText.kicker(size: 9)),
                        const SizedBox(height: 2),
                        Text(app.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppText.serif(size: 20)),
                      ],
                    ),
                  ),
                  // Keeps a long name, cut short with "…", off the first button.
                  const SizedBox(width: 10),
                  // Mock order: advisor, messages, notifications, menu — all 14px apart.
                  _iconBtn(context, Icons.auto_awesome_outlined, iconColor: AppColors.brass, onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AiChatScreen()))),
                  const SizedBox(width: 14),
                  _iconBtn(context, Icons.mail_outline, badge: app.unreadMessages > 0, onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const MessagesScreen()))),
                  const SizedBox(width: 14),
                  _iconBtn(context, Icons.notifications_none, badge: app.unreadNotifCount > 0, onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const NotificationsScreen()))),
                  const SizedBox(width: 14),
                  _iconBtn(context, Icons.menu, onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ProfileScreen()))),
                ],
              ),
            ),
            const Divider(height: 1, color: AppColors.line),
            Expanded(
              child: IndexedStack(
                index: tab,
                children: const [
                  ManagerTodayTab(),
                  ManagerTasksTab(),
                  ManagerWorkersTab(),
                  ManagerLedgerTab(),
                  ManagerFieldTab(),
                ],
              ),
            ),
            Container(
              decoration: const BoxDecoration(color: AppColors.linen, border: Border(top: BorderSide(color: AppColors.line))),
              padding: const EdgeInsets.fromLTRB(8, 10, 8, 24),
              child: Row(
                children: List.generate(_navItems.length, (i) {
                  final on = tab == i;
                  final color = on ? AppColors.ink : const Color(0xFFA7ADA2);
                  return Expanded(
                    child: InkWell(
                      onTap: () => app.setManagerTab(i),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Column(
                          children: [
                            Icon(_navItems[i].$1, size: 19, color: color),
                            const SizedBox(height: 7),
                            Text(_navItems[i].$2, style: AppText.sans(size: 8.5, color: color, weight: FontWeight.w600, letterSpacing: 1.2)),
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

  Widget _iconBtn(BuildContext context, IconData icon, {bool badge = false, Color iconColor = AppColors.ink, VoidCallback? onTap}) {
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
              shape: context.corners.border,
            ),
            child: Icon(icon, size: 17, color: iconColor),
          ),
          if (badge)
            Positioned(
              top: 7,
              right: 8,
              child: Container(width: 5, height: 5, decoration: const BoxDecoration(shape: BoxShape.circle, color: AppColors.clay)),
            ),
        ],
      ),
    );
  }
}
