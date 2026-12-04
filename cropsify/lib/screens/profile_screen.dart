import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../data/sample_data.dart';
import '../l10n/l10n.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
// AppText.urdu: a worker reads this screen in Urdu, which Lexend cannot draw.
import '../theme.dart' show AppText;
import '../widgets/common.dart' show showToast, styleFor;
import '../widgets/manager_ui.dart';
import '../widgets/profile_avatar.dart';
import 'edit_profile_screen.dart';
import 'logout_sheet.dart';
import 'moderation_notices_screen.dart';
import 'my_feedback_screen.dart';
import 'settings_detail_screen.dart';

/// The row's name as shown. The English name stays the row's key — it is
/// what [SettingsDetailScreen] opens on.
String settingsRowLabel(String row, bool ur) => !ur
    ? row
    : switch (row) {
        'Language' => 'زبان',
        'Notifications' => 'اطلاعات',
        'Offline & sync' => 'آف لائن اور ہم آہنگی',
        'Security & devices' => 'حفاظت اور فون',
        'Billing & plan' => 'بلنگ اور پلان',
        'Help & support' => 'مدد اور رابطہ',
        _ => row,
      };

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  /// How many phones are logged in to this account, and whether push is on —
  /// read from the server each time the profile opens. Null until then (or
  /// offline), when the row shows nothing rather than a made-up figure.
  int? _devices;
  bool? _pushOn;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final app = context.read<AppState>();
    if (!app.isAuthenticated) return;
    try {
      final sessions = await app.deviceSessions();
      if (mounted) setState(() => _devices = sessions.length);
    } catch (_) {}
    try {
      final prefs = (await app.notificationPrefs()).preferences;
      if (mounted) setState(() => _pushOn = prefs?['push_alerts'] != false);
    } catch (_) {}
    if (app.role == 'landowner') {
      try {
        await app.billing(); // kept on AppState as app.plan
      } catch (_) {}
    }
    try {
      await app.supportHome(); // kept on AppState as app.supportActive
    } catch (_) {}
  }

  AppLocalizations get l => AppLocalizations.of(context);

  /// The grey text at the end of each row: what is actually true now.
  String _subtitle(String row, String sample, AppState app) {
    if (!app.isAuthenticated) return sample; // the signed-out preview
    return switch (row) {
      'Language' => app.lang == 'ur' ? 'اردو' : 'English',
      'Notifications' => _pushOn == null ? '' : (_pushOn! ? l.menuOn : l.menuOff),
      'Offline & sync' => app.isOffline
          ? l.menuOffline
          : app.outbox.length > 0
              ? l.menuWaiting(app.outbox.length)
              : l.menuUpToDate,
      'Security & devices' => _devices == null ? '' : l.menuDevices(_devices!),
      'Billing & plan' => app.plan == null ? '' : (app.plan!.isPro ? 'Pro' : 'Free'),
      'Help & support' => app.supportActive == 0 ? '' : l.menuOpenRequests(app.supportActive),
      _ => sample,
    };
  }

  /// The icon for each settings row, drawn dark green on a leaf-green square.
  static const _rowIcons = {
    'Language': Icons.language,
    'Notifications': Icons.notifications_none,
    'Offline & sync': Icons.sync,
    'Security & devices': Icons.shield_outlined,
    'Billing & plan': Icons.credit_card_outlined,
    'Help & support': Icons.help_outline,
  };

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final ur = app.workerUrdu;
    TextStyle label() => ur ? AppText.urdu(size: 15, height: 1.7) : MText.body(weight: FontWeight.w500);

    final rows = <Widget>[
      // Only landowners have a plan; managers and workers work under theirs.
      for (final r in SampleData.settingsRows
          .where((r) => r.$1 != 'Billing & plan' || !app.isAuthenticated || app.role == 'landowner'))
        _row(
          r.$1,
          icon: _rowIcons[r.$1] ?? r.$3,
          label: Text(settingsRowLabel(r.$1, ur), style: label()),
          value: _subtitle(r.$1, r.$2, app),
          onTap: r.$1 == 'Language'
              ? app.toggleLang
              // Re-read on return: a device logged out or a switch flipped in
              // there changes the figure here.
              : () => Navigator.of(context)
                  .push(MaterialPageRoute(builder: (_) => SettingsDetailScreen(title: r.$1)))
                  .then((_) => _load()),
        ),
      // Moderation (FE-2): decisions about what this user wrote, and — for a
      // manager — the landowners' written feedback they can report.
      if (app.isAuthenticated) ...[
        _row(
          'moderation',
          icon: Icons.gavel_outlined,
          label: Text(l.moderationNoticesTitle, style: label()),
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ModerationNoticesScreen())),
        ),
        if (app.role == 'manager')
          _row(
            'feedback',
            icon: Icons.star_outline_rounded,
            label: Text(l.feedbackAboutMeTitle, style: label()),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const MyFeedbackScreen())),
          ),
      ],
    ];

    return MPage(
      title: ur ? '' : 'Menu',
      children: [
        // Tapping the name opens the editor: picture, name, qualification, email
        // and password.
        MCard(
          padding: const EdgeInsets.all(18),
          onTap: () => app.isAuthenticated
              ? Navigator.of(context).push(MaterialPageRoute(builder: (_) => const EditProfileScreen()))
              : showToast(context, l.menuSignInToEditProfile),
          child: Row(
            children: [
              const ProfileAvatar(size: 60, initialsSize: 20),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Short: the name and the role. Email and the rest are in
                    // Edit profile, one tap away.
                    Text(app.displayName,
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: MText.cardTitle().copyWith(fontSize: 18)),
                    Text(ur ? app.workerRoleLine(urdu: true) : app.headerRole,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: ur ? AppText.urdu(size: 13, color: MColors.muted) : MText.secondary()),
                    const SizedBox(height: 2),
                    Row(children: [
                      const Icon(Icons.edit_outlined, size: 15, color: MColors.forest),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(l.menuEditProfile,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: ur
                                ? AppText.urdu(size: 13, color: MColors.forest, height: 1.6)
                                : MText.secondary(color: MColors.forest, weight: FontWeight.w600)),
                      ),
                    ]),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, color: MColors.forest),
            ],
          ),
        ),
        MMenuGroup(title: ur ? null : 'Settings', rows: rows),
        Material(
          color: MColors.card,
          borderRadius: MShape.r(MShape.tile),
          child: InkWell(
            borderRadius: MShape.r(MShape.tile),
            onTap: () => showLogoutSheet(context),
            child: SizedBox(
              height: 56,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.logout, size: 20, color: MColors.clay),
                  const SizedBox(width: 10),
                  Text(l.menuSignOut,
                      style: ur ? AppText.urdu(size: 15, color: MColors.clay) : MText.button(color: MColors.clay)),
                ],
              ),
            ),
          ),
        ),
        Center(child: Text('Cropsify — version 2.4', style: MText.pill(color: MColors.muted, weight: FontWeight.w400))),
      ],
    );
  }

  /// The section last opened from this menu, kept highlighted.
  String? _selected;

  /// One menu row. Tapping marks it as the selected section, then opens it.
  Widget _row(String key,
      {required IconData icon, required Widget label, String value = '', required VoidCallback onTap}) {
    return MMenuRow(
      icon: icon,
      label: label,
      value: value,
      valueStyle: styleFor(value, MText.secondary(), minUrdu: 12),
      selected: _selected == key,
      onTap: () {
        setState(() => _selected = key);
        onTap();
      },
    );
  }
}
