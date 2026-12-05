import 'package:flutter/material.dart';
import '../l10n/l10n.dart';
import 'package:provider/provider.dart';
import '../data/api/app_exception.dart';
import '../manager_theme.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../widgets/common.dart' show showToast, styleFor;
import '../widgets/manager_ui.dart';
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
    final l = AppLocalizations.of(context);
    final notifs = app.notifs;
    final unread = notifs.where((n) => n.unread).toList();
    final read = notifs.where((n) => !n.unread).toList();

    return MPage(
      title: l.notifTitle,
      onRefresh: _refresh,
      actions: [
        TextButton(
          onPressed: () {
            final count = app.unreadNotifCount;
            app.markAllNotifsRead();
            showToast(
              context,
              count == 0 ? l.notifNothingLeft : l.notifMarkedRead(count),
            );
          },
          style: TextButton.styleFrom(backgroundColor: MColors.card, shape: const StadiumBorder()),
          child: Text(l.notifReadAll, style: styleFor(l.notifReadAll, MText.secondary(color: MColors.forest, weight: FontWeight.w600), minUrdu: 13)),
        ),
      ],
      children: [
        if (notifs.isEmpty)
          MEmptyState(
            icon: Icons.notifications_none,
            message: app.myNotifications == null
                ? l.msgLoading
                : l.notifEmpty,
          ),
        if (unread.isNotEmpty) ...[
          MSectionLabel(l.notifNew),
          for (final n in unread) _row(n),
        ],
        if (read.isNotEmpty) ...[
          MSectionLabel(l.notifEarlier),
          for (final n in read) _row(n),
        ],
      ],
    );
  }

  Widget _row(NotifItem n) {
    final tone = n.tone;
    final mTone = MTone(tone.withOpacity(.14), tone);
    final isUnread = n.unread;
    return MCard(
      radius: MShape.tile,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      // Read ones step back.
      color: isUnread ? MColors.card : MColors.quiet,
      outlined: !isUnread,
      onTap: () => openNotificationFrom(context, id: n.id, type: n.type, entityId: n.entityId),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MIconBadge(n.icon, tone: mTone, size: 40),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  MPill(n.tag, tone: mTone),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(n.time,
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
                  ),
                ]),
                const SizedBox(height: 4),
                Text(n.title,
                    style: MText.body(weight: isUnread ? FontWeight.w500 : FontWeight.w400).copyWith(fontSize: 14)),
                if (n.body.isNotEmpty)
                  Text(n.body, style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
              ],
            ),
          ),
          if (isUnread)
            Container(
              width: 10,
              height: 10,
              margin: const EdgeInsets.only(top: 6, left: 8),
              decoration: const BoxDecoration(color: MColors.barGood, shape: BoxShape.circle),
            ),
        ],
      ),
    );
  }
}
