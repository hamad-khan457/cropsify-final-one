import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../l10n/l10n.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/profile_avatar.dart';
import 'ai_chat_screen.dart';
import 'edit_profile_screen.dart';
import 'messages_screen.dart';
import 'notifications_screen.dart';
import 'profile_screen.dart';
import 'tabs/estate_tab.dart';
import 'tabs/portfolio_tab.dart';
import 'tabs/tasks_tab.dart';
import 'tabs/finance_tab.dart';
import 'tabs/managers_tab.dart';

class LandownerShell extends StatefulWidget {
  const LandownerShell({super.key});
  @override
  State<LandownerShell> createState() => _LandownerShellState();
}

class _LandownerShellState extends State<LandownerShell> {
  static const _navItems = [
    (Icons.home_outlined, 'Home'),
    (Icons.layers_outlined, 'Land'),
    (Icons.task_alt_outlined, 'Tasks'),
    // The advisor is the gold button in the header, as in the manager app.
    (Icons.groups_outlined, 'Managers'),
    (Icons.account_balance_wallet_outlined, 'Ledger'),
  ];

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    // The selected tab lives in AppState so a notification can jump to one.
    final tab = app.landownerTab;
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 4, 22, 14),
              child: Row(
                children: [
                  // The landowner's picture and name, on every main page: a tap
                  // opens Edit profile, as tapping the name in the menu does.
                  Expanded(
                    child: InkWell(
                      onTap: () => app.isAuthenticated
                          ? Navigator.of(context)
                              .push(MaterialPageRoute(builder: (_) => const EditProfileScreen()))
                          : showToast(context, AppLocalizations.of(context).menuSignInToEditProfile),
                      borderRadius: context.corners.br,
                      child: Row(
                        children: [
                          const ProfileAvatar(size: 40, initialsSize: 15),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Kicker(app.headerRole, size: 9),
                                const SizedBox(height: 2),
                                Text(app.displayName,
                                    maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.serif(size: 20, height: 1.2)),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  // Keeps a long name, cut short with "…", off the first button.
                  const SizedBox(width: 10),
                  // Same order as the manager app: advisor, messages, notifications, menu.
                  _iconBtn(Icons.auto_awesome_outlined,
                      iconColor: AppColors.brass,
                      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AiChatScreen()))),
                  const SizedBox(width: 14),
                  _iconBtn(Icons.mail_outline, badge: app.unreadMessages > 0, onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const MessagesScreen()))),
                  const SizedBox(width: 14),
                  _iconBtn(Icons.notifications_none,
                      badge: app.unreadNotifCount > 0,
                      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const NotificationsScreen()))),
                  const SizedBox(width: 14),
                  _iconBtn(Icons.menu, onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ProfileScreen()))),
                ],
              ),
            ),
            const Divider(height: 1, color: AppColors.line),
            Expanded(
              child: IndexedStack(
                index: tab,
                children: const [
                  EstateTab(),
                  PortfolioTab(),
                  TasksTab(),
                  ManagersTab(),
                  FinanceTab(),
                ],
              ),
            ),
            Container(
              decoration: const BoxDecoration(color: AppColors.linen, border: Border(top: BorderSide(color: AppColors.line))),
              // The mock reserves 24px under the bar for the home indicator; on
              // hardware with a real inset we honour whichever is larger.
              padding: EdgeInsets.fromLTRB(8, 10, 8, math.max(24, MediaQuery.of(context).padding.bottom)),
              child: Row(
                children: List.generate(_navItems.length, (i) {
                  final on = tab == i;
                  final color = on ? AppColors.ink : const Color(0xFFA7ADA2);
                  return Expanded(
                    child: InkWell(
                      onTap: () => app.setLandownerTab(i),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Column(
                          children: [
                            Icon(_navItems[i].$1, size: 19, color: color),
                            const SizedBox(height: 7),
                            Text(_navItems[i].$2.toUpperCase(), style: AppText.kicker(color: color, size: 8.5, letterSpacing: .14)),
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

  Widget _iconBtn(IconData icon, {bool badge = false, Color iconColor = AppColors.ink, VoidCallback? onTap}) {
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
            child: Icon(icon, size: 18, color: iconColor),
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
