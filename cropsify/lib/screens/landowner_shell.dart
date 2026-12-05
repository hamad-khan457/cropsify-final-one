import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../manager_theme.dart';
import '../state/app_state.dart';
import '../widgets/app_header.dart';
import '../widgets/manager_ui.dart';
import '../l10n/l10n.dart';
import '../widgets/common.dart' show showToast;
import 'ai_chat_screen.dart';
import 'edit_profile_screen.dart';
import 'managers_screen.dart';
import 'messages_screen.dart';
import 'notifications_screen.dart';
import 'profile_screen.dart';
import 'tabs/estate_tab.dart';
import 'tabs/portfolio_tab.dart';
import 'tabs/tasks_tab.dart';
import 'tabs/finance_tab.dart';

/// The landowner's frame, built the same way as the manager's
/// (`manager_shell.dart`): the shared header, green on Home, and the floating
/// bottom bar. The AI advisor opens from the header's brass button — the same
/// chat screen the manager uses — so Managers can have the fifth tab.
///
/// Tab order matters: `notification_router.dart` jumps to tabs by index.
class LandownerShell extends StatelessWidget {
  const LandownerShell({super.key});

  // Filled icons: the bottom bar draws them dark green, as on the manager's.
  static const _navItems = [
    (Icons.home_rounded, 'Home'),
    (Icons.layers, 'Land'),
    (Icons.check_circle, 'Tasks'),
    (Icons.groups, 'Managers'),
    (Icons.account_balance_wallet, 'Ledger'),
  ];

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    // The selected tab lives in AppState so a notification can jump to one.
    final tab = app.landownerTab;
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
            MAppHeader(
              green: tab == 0,
              name: app.displayName,
              unreadMessages: app.unreadMessages,
              unreadNotifications: app.unreadNotifCount,
              onAssistant: () => open(const AiChatScreen()),
              onMessages: () => open(const MessagesScreen()),
              onNotifications: () => open(const NotificationsScreen()),
              onMenu: () => open(const ProfileScreen()),
              // The picture and name open Edit profile, as the name in the menu does.
              onProfile: () => app.isAuthenticated
                  ? open(const EditProfileScreen())
                  : showToast(context, AppLocalizations.of(context).menuSignInToEditProfile),
            ),
            Expanded(
              child: IndexedStack(
                index: tab,
                children: const [
                  EstateTab(),
                  PortfolioTab(),
                  TasksTab(),
                  ManagersScreen(asTab: true),
                  FinanceTab(),
                ],
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: MBottomNav(items: _navItems, index: tab, onTap: app.setLandownerTab),
    );
  }
}
