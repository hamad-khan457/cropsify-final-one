import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../state/app_state.dart';
import '../theme.dart';

/// The admins' announcements (FR10.14), at the top of each role's home tab
/// until the window ends or the user dismisses them. The text is the server's,
/// already in the language this user reads, so it is laid out by its own
/// language rather than the screen's.
class AnnouncementBanner extends StatelessWidget {
  const AnnouncementBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final items = context.watch<AppState>().announcements;
    if (items.isEmpty) return const SizedBox.shrink();
    final l = AppLocalizations.of(context);

    return Column(
      children: [
        for (final a in items)
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
            decoration: BoxDecoration(
              color: AppColors.card,
              border: Border.all(color: AppColors.brass),
              borderRadius: BorderRadius.circular(3),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.only(top: 2),
                  child: Icon(Icons.campaign_outlined, size: 18, color: AppColors.brass),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Directionality(
                    textDirection: a.isUrdu ? TextDirection.rtl : TextDirection.ltr,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(a.title, style: AppText.sans(size: 13, weight: FontWeight.w700)),
                        const SizedBox(height: 4),
                        Text(a.body,
                            style: a.isUrdu
                                ? AppText.urdu(size: 14, height: 1.9)
                                : AppText.sans(size: 12.5, color: AppColors.body, weight: FontWeight.w400, height: 1.5)),
                      ],
                    ),
                  ),
                ),
                IconButton(
                  tooltip: l.announcementDismiss,
                  icon: const Icon(Icons.close, size: 16, color: AppColors.muted),
                  onPressed: () => context.read<AppState>().dismissAnnouncement(a.id).catchError((_) {}),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
