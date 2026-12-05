import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../manager_theme.dart';
import '../state/app_state.dart';
import '../widgets/manager_ui.dart';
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

/// The top of every manager tab: who is signed in, greeted by time of day, and
/// the four ways out — the assistant on its own in brass, then messages,
/// notifications and the menu grouped in one white capsule so the row reads as
/// two calm pieces rather than four loose buttons.
class _Header extends StatelessWidget {
  final String name;
  final int unreadMessages;
  final int unreadNotifications;
  final VoidCallback onAssistant;
  final VoidCallback onMessages;
  final VoidCallback onNotifications;
  final VoidCallback onMenu;

  /// The main page's look: a short dark green panel behind the header, with
  /// rounded bottom corners, running up under the status bar.
  final bool green;

  const _Header({
    this.green = false,
    required this.name,
    required this.unreadMessages,
    required this.unreadNotifications,
    required this.onAssistant,
    required this.onMessages,
    required this.onNotifications,
    required this.onMenu,
  });

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    final row = Padding(
      padding: EdgeInsets.fromLTRB(MShape.gutter, top + 12, MShape.gutter, green ? 20 : 6),
      child: Row(
        children: [
          const ProfileAvatar(size: 46, initialsSize: 16),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Short enough never to be cut off.
                Text('Hello 👋', maxLines: 1, style: MText.pill(color: green ? MColors.heroText : MColors.muted)),
                const SizedBox(height: 2),
                Text(name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MText.cardTitle(color: green ? Colors.white : MColors.ink).copyWith(fontSize: 18)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          MIconButton(
            icon: Icons.auto_awesome_outlined,
            tooltip: 'AI assistant',
            tone: MTone.brass,
            onTap: onAssistant,
          ),
          const SizedBox(width: 8),
          DecoratedBox(
            decoration: BoxDecoration(
              color: MColors.card,
              borderRadius: MShape.r(999),
              boxShadow: MShape.iconButtonShadow,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _CapsuleButton(icon: Icons.mail_outline, tooltip: 'Messages', count: unreadMessages, onTap: onMessages),
                  _CapsuleButton(
                    icon: Icons.notifications_none,
                    tooltip: 'Notifications',
                    count: unreadNotifications,
                    onTap: onNotifications,
                  ),
                  _CapsuleButton(icon: Icons.menu, tooltip: 'Menu', onTap: onMenu),
                ],
              ),
            ),
          ),
        ],
      ),
    );
    if (!green) return row;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF1E6B3F), Color(0xFF14502E)],
        ),
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(28)),
        boxShadow: [BoxShadow(color: Color(0x331E6B3F), blurRadius: 18, offset: Offset(0, 6))],
      ),
      child: Stack(
        children: [
          const Positioned.fill(child: CustomPaint(painter: _HeaderShapes())),
          row,
        ],
      ),
    );
  }
}

/// The soft diagonal highlight and rings on the green header, drawn faint so
/// they add depth without competing with the name and buttons.
class _HeaderShapes extends CustomPainter {
  const _HeaderShapes();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final light = Paint()..color = const Color(0x14FFFFFF);
    canvas.drawPath(
      Path()
        ..moveTo(w * .52, 0)
        ..lineTo(w, 0)
        ..lineTo(w, h)
        ..lineTo(w * .78, h)
        ..close(),
      light,
    );
    final ring = Paint()
      ..color = const Color(0x12FFFFFF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 14;
    canvas.drawCircle(Offset(w * .08, h * 1.05), h * .45, ring);
  }

  @override
  bool shouldRepaint(_HeaderShapes oldDelegate) => false;
}

/// One button inside the header capsule, 40 × 44, with an unread count in a
/// red badge (9+ past nine).
class _CapsuleButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final int count;
  final VoidCallback onTap;
  const _CapsuleButton({required this.icon, required this.tooltip, required this.onTap, this.count = 0});

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: count > 0 ? '$tooltip, $count unread' : tooltip,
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
              Icon(icon, size: 21, color: MColors.ink),
              if (count > 0)
                Positioned(
                  top: 6,
                  right: 2,
                  child: Container(
                    constraints: const BoxConstraints(minWidth: 17),
                    height: 17,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: MColors.badge,
                      borderRadius: MShape.r(99),
                      border: Border.all(color: Colors.white, width: 1.5),
                    ),
                    child: Text(count > 9 ? '9+' : '$count',
                        style: MText.pill(color: Colors.white, weight: FontWeight.w600).copyWith(fontSize: 10, height: 1)),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class ManagerShell extends StatelessWidget {
  const ManagerShell({super.key});

  // Filled icons: the bottom bar draws them dark green.
  static const _navItems = [
    (Icons.wb_sunny, 'Today'),
    (Icons.check_circle, 'Tasks'),
    (Icons.groups, 'Workers'),
    (Icons.account_balance_wallet, 'Ledger'),
    (Icons.eco, 'Field'),
  ];

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final tab = app.managerTab;
    void open(Widget page) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));

    return Scaffold(
      backgroundColor: MColors.page,
      // The page ends above the bar, so nothing can ever sit hidden behind it.
      extendBody: false,
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        // Light status-bar icons over the green header, dark over the mint page.
        value: tab == 0 ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
        child: Column(
          children: [
            _Header(
              green: tab == 0,
              name: app.displayName,
              unreadMessages: app.unreadMessages,
              unreadNotifications: app.unreadNotifCount,
              onAssistant: () => open(const AiChatScreen()),
              onMessages: () => open(const MessagesScreen()),
              onNotifications: () => open(const NotificationsScreen()),
              onMenu: () => open(const ProfileScreen()),
            ),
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
          ],
        ),
      ),
      bottomNavigationBar: MBottomNav(items: _navItems, index: tab, onTap: app.setManagerTab),
    );
  }
}
