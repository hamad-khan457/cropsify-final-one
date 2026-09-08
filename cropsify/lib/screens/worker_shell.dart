import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../state/app_state.dart';
import '../theme.dart';
import 'ai_chat_screen.dart';
import 'messages_screen.dart';
import 'notifications_screen.dart';
import 'profile_screen.dart';
import 'tabs/worker_today_tab.dart';
import 'tabs/worker_tasks_tab.dart';
import 'tabs/worker_attendance_tab.dart';
import 'tabs/worker_wallet_tab.dart';

class WorkerShell extends StatefulWidget {
  const WorkerShell({super.key});
  @override
  State<WorkerShell> createState() => _WorkerShellState();
}

class _WorkerShellState extends State<WorkerShell> {
  int tab = 0;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final rtl = app.lang == 'ur';
    final navItems = [
      (Icons.today_outlined, rtl ? 'آج' : 'Today'),
      (Icons.task_alt_outlined, rtl ? 'کام' : 'Tasks'),
      (Icons.event_available_outlined, rtl ? 'حاضری' : 'Attend'),
      (Icons.account_balance_wallet_outlined, rtl ? 'بٹوہ' : 'Wallet'),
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
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: AppColors.brass)),
                    child: Center(child: Text(app.initials, style: AppText.serif(size: 15))),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(rtl ? 'ورکر' : 'Worker', style: AppText.kicker(size: 9)),
                        const SizedBox(height: 2),
                        Text(app.displayName, style: AppText.serif(size: 20)),
                      ],
                    ),
                  ),
                  _iconBtn(Icons.support_agent_outlined, onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AiChatScreen()))),
                  const SizedBox(width: 10),
                  _iconBtn(Icons.notifications_none, badge: true, onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const NotificationsScreen()))),
                  const SizedBox(width: 10),
                  _iconBtn(Icons.mail_outline, onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const MessagesScreen()))),
                  const SizedBox(width: 10),
                  _iconBtn(Icons.menu, onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ProfileScreen()))),
                ],
              ),
            ),
            const Divider(height: 1, color: AppColors.line),
            Expanded(
              child: IndexedStack(
                index: tab,
                children: const [
                  WorkerTodayTab(),
                  WorkerTasksTab(),
                  WorkerAttendanceTab(),
                  WorkerWalletTab(),
                ],
              ),
            ),
            Container(
              decoration: const BoxDecoration(color: AppColors.linen, border: Border(top: BorderSide(color: AppColors.line))),
              padding: const EdgeInsets.fromLTRB(8, 10, 8, 10),
              child: Row(
                children: List.generate(navItems.length, (i) {
                  final on = tab == i;
                  final color = on ? AppColors.ink : const Color(0xFFA7ADA2);
                  return Expanded(
                    child: InkWell(
                      onTap: () => setState(() => tab = i),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Column(
                          children: [
                            Icon(navItems[i].$1, size: 19, color: color),
                            const SizedBox(height: 7),
                            Text(navItems[i].$2, style: rtl ? AppText.urdu(size: 10, color: color) : AppText.sans(size: 8.5, color: color, weight: FontWeight.w600, letterSpacing: 1.2)),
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

  Widget _iconBtn(IconData icon, {bool badge = false, VoidCallback? onTap}) {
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
            child: Icon(icon, size: 18, color: AppColors.ink),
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
