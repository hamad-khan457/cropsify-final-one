import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../l10n/l10n.dart';
import '../manager_theme.dart';
import '../state/app_state.dart';
import '../widgets/common.dart' show styleFor;
import '../widgets/manager_ui.dart';
import '../widgets/profile_avatar.dart';
import 'ai_chat_screen.dart';
import 'messages_screen.dart';
import 'notifications_screen.dart';
import 'profile_screen.dart';
import 'tabs/worker_today_tab.dart';
import 'tabs/worker_tasks_tab.dart';
import 'tabs/worker_attendance_tab.dart';
import 'tabs/worker_wallet_tab.dart';

/// The worker's frame, in the same design as the landowner's and manager's:
/// the header (green on Today), five tabs in the floating bottom bar, and the
/// page in between. Urdu by default (FR1.34); every label is localised.
class WorkerShell extends StatelessWidget {
  const WorkerShell({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final l = AppLocalizations.of(context);
    final rtl = app.lang == 'ur';
    final tab = app.workerTab;
    void open(Widget page) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));

    // Filled icons: the bottom bar draws them dark green, as on the other roles.
    final navItems = [
      (Icons.wb_sunny_rounded, l.workerToday),
      (Icons.check_circle_rounded, l.workerTasks),
      (Icons.schedule_rounded, l.workerAttend),
      (Icons.account_balance_wallet_rounded, l.workerWallet),
      (Icons.chat_bubble_rounded, l.workerMessages),
    ];

    return Scaffold(
      backgroundColor: MColors.page,
      extendBody: false,
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        // Light status-bar icons over the green header, dark over the mint page.
        value: tab == 0 ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
        child: Column(
          children: [
            _Header(
              green: tab == 0,
              kicker: l.workerKicker,
              name: app.displayName,
              langLabel: l.workerSwitchLanguage,
              rtl: rtl,
              unreadNotifications: app.unreadNotifCount,
              onHelper: () => open(const AiChatScreen()),
              onLanguage: app.toggleLang,
              onNotifications: () => open(const NotificationsScreen()),
              onMenu: () => open(const ProfileScreen()),
            ),
            Expanded(
              child: IndexedStack(
                index: tab,
                children: [
                  WorkerTodayTab(onViewAllTasks: () => app.setWorkerTab(1)),
                  const WorkerTasksTab(),
                  const WorkerAttendanceTab(),
                  const WorkerWalletTab(),
                  MessagesScreen(asTab: true, tabTitle: l.workerMessages),
                ],
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: MBottomNav(items: navItems, index: tab, onTap: app.setWorkerTab),
    );
  }
}

/// The worker's header: picture, "Worker" and the name, then the Work Helper,
/// the language switch, and notifications and the menu in one white capsule.
/// On Today it sits on a short dark green panel with rounded bottom corners.
class _Header extends StatelessWidget {
  final bool green;
  final String kicker;
  final String name;
  final String langLabel;
  final bool rtl;
  final int unreadNotifications;
  final VoidCallback onHelper;
  final VoidCallback onLanguage;
  final VoidCallback onNotifications;
  final VoidCallback onMenu;

  const _Header({
    required this.green,
    required this.kicker,
    required this.name,
    required this.langLabel,
    required this.rtl,
    required this.unreadNotifications,
    required this.onHelper,
    required this.onLanguage,
    required this.onNotifications,
    required this.onMenu,
  });

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    final ink = green ? Colors.white : MColors.ink;
    final row = Padding(
      padding: EdgeInsets.fromLTRB(MShape.gutter, top + 12, MShape.gutter, green ? 20 : 6),
      child: Row(
        children: [
          const ProfileAvatar(size: 44, initialsSize: 16),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(kicker,
                    maxLines: 1,
                    style: styleFor(kicker, MText.pill(color: green ? MColors.heroText : MColors.muted),
                        minUrdu: 12, height: 1.5)),
                Text(name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: styleFor(name, MText.cardTitle(color: ink), minUrdu: 16, height: 1.5)),
              ],
            ),
          ),
          const SizedBox(width: 6),
          MIconButton(icon: Icons.auto_awesome_outlined, tooltip: 'Work Helper', tone: MTone.leaf, onTap: onHelper),
          const SizedBox(width: 6),
          _LangPill(label: langLabel, rtl: rtl, onTap: onLanguage),
          const SizedBox(width: 6),
          DecoratedBox(
            decoration: BoxDecoration(
              color: MColors.card,
              borderRadius: MShape.r(999),
              boxShadow: MShape.iconButtonShadow,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _CapsuleButton(
                  icon: Icons.notifications_none_rounded,
                  tooltip: 'Notifications',
                  count: unreadNotifications,
                  onTap: onNotifications,
                ),
                _CapsuleButton(icon: Icons.menu_rounded, tooltip: 'Menu', onTap: onMenu),
              ],
            ),
          ),
        ],
      ),
    );
    if (!green) return row;
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [MColors.forest, MColors.forestDeep],
        ),
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(28)),
        boxShadow: [BoxShadow(color: Color(0x331E6B3F), blurRadius: 18, offset: Offset(0, 6))],
      ),
      child: row,
    );
  }
}

/// The language switch: a white pill with a globe and the language it would
/// switch to (اردو from English, EN from Urdu).
class _LangPill extends StatelessWidget {
  final String label;
  final bool rtl;
  final VoidCallback onTap;
  const _LangPill({required this.label, required this.rtl, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(borderRadius: MShape.r(999), boxShadow: MShape.iconButtonShadow),
      child: Material(
        color: MColors.card,
        shape: const StadiumBorder(),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: SizedBox(
            height: 44,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.language_rounded, size: 18, color: MColors.forest),
                const SizedBox(width: 4),
                Text(label,
                    style: styleFor(label, MText.pill(color: MColors.forest, weight: FontWeight.w700),
                        minUrdu: 13, height: 1.4)),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// One button inside the header capsule, 40 × 44, with an unread count badge.
class _CapsuleButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final int count;
  final VoidCallback onTap;
  const _CapsuleButton({required this.icon, required this.tooltip, required this.onTap, this.count = 0});

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkResponse(
        onTap: onTap,
        radius: 22,
        child: SizedBox(
          width: 40,
          height: 44,
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.center,
            children: [
              Icon(icon, size: 22, color: MColors.ink),
              if (count > 0)
                Positioned(
                  top: 9,
                  right: 8,
                  child: Container(
                    width: 9,
                    height: 9,
                    decoration: BoxDecoration(
                      color: MColors.badge,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 1.5),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
