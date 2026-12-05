import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import '../theme.dart' show AppText;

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
              color: MColors.leafWash,
              borderRadius: MShape.r(MShape.tile),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: const BoxDecoration(color: MColors.forest, shape: BoxShape.circle),
                  child: const Icon(Icons.campaign_rounded, size: 18, color: Colors.white),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Directionality(
                    textDirection: a.isUrdu ? TextDirection.rtl : TextDirection.ltr,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(a.title,
                            style: a.isUrdu
                                ? AppText.urdu(size: 15, weight: FontWeight.w700, height: 1.8)
                                : MText.body(weight: FontWeight.w700).copyWith(fontSize: 14)),
                        const SizedBox(height: 4),
                        Text(a.body,
                            style: a.isUrdu
                                ? AppText.urdu(size: 14, height: 1.9)
                                : MText.secondary(color: MColors.body)),
                      ],
                    ),
                  ),
                ),
                IconButton(
                  tooltip: l.announcementDismiss,
                  icon: const Icon(Icons.close_rounded, size: 18, color: MColors.forest),
                  onPressed: () => context.read<AppState>().dismissAnnouncement(a.id).catchError((_) {}),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
