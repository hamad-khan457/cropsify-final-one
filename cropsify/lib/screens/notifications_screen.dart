import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../data/api/app_exception.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'notification_router.dart';

/// The notification feed. Re-read every time it opens and on pull-down, so it
/// shows what arrived while the app was in the background; tapping a row marks
/// it read and opens what it is about (notification_router.dart).
class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
  }

  Future<void> _refresh() async {
    try {
      await context.read<AppState>().loadNotifications();
    } on AppException catch (e) {
      if (mounted) showToast(context, e.message);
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
              child: RefreshIndicator(
                color: AppColors.brass,
                onRefresh: _refresh,
                child: notifs.isEmpty
                    ? ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(22, 40, 22, 30),
                        children: [
                          const Icon(Icons.notifications_none, size: 30, color: AppColors.faint),
                          const SizedBox(height: 12),
                          Text(
                            app.myNotifications == null ? 'Loading…' : 'Nothing yet',
                            textAlign: TextAlign.center,
                            style: AppText.serif(size: 20),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Tasks, expenses, weather and crop alerts will appear here — '
                            'and on your phone as they happen.',
                            textAlign: TextAlign.center,
                            style: AppText.sans(
                                size: 12, color: AppColors.muted, weight: FontWeight.w400, height: 1.6),
                          ),
                        ],
                      )
                    : ListView.builder(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(22, 0, 22, 30),
                itemCount: notifs.length,
                itemBuilder: (context, i) {
                  final n = notifs[i];
                  return InkWell(
                    onTap: () => openNotificationFrom(context, id: n.id, type: n.type, entityId: n.entityId),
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
            ),
          ],
        ),
      ),
    );
  }
}
