import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'health_map_screen.dart';
import 'managers_screen.dart';
import 'messages_screen.dart';
import 'weather_screen.dart';

class NotificationsScreen extends StatelessWidget {
  const NotificationsScreen({super.key});

  /// Where each notification lands, mirroring the mock's `openNotif(tag)`:
  /// satellite/weather/manager alerts open their own screen, while task and
  /// ledger alerts drop back onto the shell with that tab selected.
  void _open(BuildContext context, String tag) {
    final app = context.read<AppState>();

    // Tab indices differ per shell, so each role gets its own mapping. A null
    // entry means the tag has no home in that shell and opens a screen below.
    final tabForRole = switch (app.role) {
      // Today · Tasks · Workers · Ledger · Field
      'manager' => const {'Task': 1, 'Ledger': 3, 'Managers': 2, 'Satellite': 4},
      // Today · My tasks · Attendance · Wallet
      'worker' => const {'Task': 1, 'Ledger': 3},
      // Estate · Portfolio · Tasks · Ledger · Advisor
      _ => const {'Task': 2, 'Ledger': 3},
    };

    final tab = tabForRole[tag];
    if (tab != null) {
      switch (app.role) {
        case 'manager':
          app.setManagerTab(tab);
        case 'worker':
          app.setWorkerTab(tab);
        default:
          app.setLandownerTab(tab);
      }
      Navigator.of(context).popUntil((r) => r.isFirst);
      return;
    }

    switch (tag) {
      case 'Satellite':
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => const HealthMapScreen()));
      case 'Weather':
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => const WeatherScreen()));
      case 'Managers':
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ManagersScreen()));
      case 'Message':
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => const MessagesScreen()));
      default:
        Navigator.of(context).maybePop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final notifs = app.notifs;
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 4, 22, 16),
              child: Row(
                children: [
                  BackSquareButton(onTap: () => Navigator.of(context).maybePop()),
                  const SizedBox(width: 14),
                  Expanded(child: Text('Notifications', style: AppText.serif(size: 24))),
                  InkWell(
                    onTap: () {
                      final unread = app.unreadNotifCount;
                      app.markAllNotifsRead();
                      showToast(
                        context,
                        unread == 0
                            ? 'Nothing left to read'
                            : 'Marked $unread notification${unread == 1 ? '' : 's'} as read',
                      );
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                      child: Text('READ ALL',
                          style: AppText.kicker(color: AppColors.brass, size: 9, letterSpacing: .16)),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.fromLTRB(22, 0, 22, 30),
                itemCount: notifs.length,
                itemBuilder: (context, i) {
                  final n = notifs[i];
                  return InkWell(
                    onTap: () => _open(context, n.tag),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 2),
                      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(padding: const EdgeInsets.only(top: 2), child: Icon(n.icon, size: 17, color: n.tone)),
                          const SizedBox(width: 15),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Text('${n.tag.toUpperCase()} — ${n.time.toUpperCase()}', style: AppText.kicker(size: 8.5, letterSpacing: .16)),
                                    const SizedBox(width: 9),
                                    if (n.unread)
                                      Container(width: 5, height: 5, decoration: const BoxDecoration(shape: BoxShape.circle, color: AppColors.clay)),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Text(n.title, style: AppText.serif(size: 19, height: 1.5)),
                                const SizedBox(height: 4),
                                Text(n.body, style: AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400, height: 1.7)),
                              ],
                            ),
                          ),
                          const SizedBox(width: 15),
                          const Padding(
                            padding: EdgeInsets.only(top: 6),
                            child: Icon(Icons.chevron_right, size: 14, color: Color(0xFFC3CBC4)),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
