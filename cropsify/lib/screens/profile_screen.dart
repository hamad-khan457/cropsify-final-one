import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../data/sample_data.dart';
import '../l10n/l10n.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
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

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final ur = app.workerUrdu;
    return Scaffold(
    backgroundColor: AppColors.paper,
    body: SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 4, 22, 10),
            child: Row(children: [BackSquareButton(onTap: () => Navigator.of(context).maybePop())]),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(22, 0, 22, 30),
              children: [
                // Tapping the name opens the editor: picture, name, qualification,
                // email and password.
                InkWell(
                  onTap: () => app.isAuthenticated
                      ? Navigator.of(context).push(MaterialPageRoute(builder: (_) => const EditProfileScreen()))
                      : showToast(context, l.menuSignInToEditProfile),
                  child: Container(
                    padding: const EdgeInsets.only(top: 14, bottom: 26),
                    decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.ink))),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const ProfileAvatar(size: 66, initialsSize: 24),
                            const Spacer(),
                            Row(mainAxisSize: MainAxisSize.min, children: [
                              const Icon(Icons.edit_outlined, size: 14, color: AppColors.forest),
                              const SizedBox(width: 6),
                              Text(l.menuEditProfile,
                                  style: ur
                                      ? AppText.urdu(size: 13, color: AppColors.forest, height: 1.6)
                                      : AppText.sans(size: 12, color: AppColors.forest, weight: FontWeight.w600)),
                            ]),
                          ],
                        ),
                        const SizedBox(height: 20),
                        Text(app.displayName, style: AppText.serif(size: 32, height: 1.1)),
                        const SizedBox(height: 9),
                        Kicker(ur ? app.workerRoleLine(urdu: true) : app.headerRole, size: 9.5, track: .2),
                        if (app.user?.qualification != null) ...[
                          const SizedBox(height: 8),
                          Text(app.user!.qualification!,
                              style: AppText.sans(size: 12.5, color: AppColors.body, weight: FontWeight.w500)),
                        ],
                        const SizedBox(height: 8),
                        Text(app.user?.email ?? '${app.displayName.toLowerCase().replaceAll(' ', '.')}@email.com',
                            style: AppText.sans(size: 12, color: AppColors.muted, weight: FontWeight.w400)),
                      ],
                    ),
                  ),
                ),
                // Only landowners have a plan; managers and workers work under theirs.
                ...SampleData.settingsRows
                    .where((r) => r.$1 != 'Billing & plan' || !app.isAuthenticated || app.role == 'landowner')
                    .map((r) {
                  final isLang = r.$1 == 'Language';
                  return InkWell(
                      onTap: isLang
                          ? app.toggleLang
                          // Re-read on return: a device logged out or a switch
                          // flipped in there changes the figure here.
                          : () => Navigator.of(context)
                              .push(MaterialPageRoute(builder: (_) => SettingsDetailScreen(title: r.$1)))
                              .then((_) => _load()),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 17, horizontal: 2),
                        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
                        child: Row(
                          children: [
                            Icon(r.$3, size: 17, color: AppColors.moss),
                            const SizedBox(width: 15),
                            Expanded(
                                child: Text(settingsRowLabel(r.$1, ur),
                                    style: ur
                                        ? AppText.urdu(size: 15, height: 1.7)
                                        : AppText.sans(size: 13, weight: FontWeight.w600))),
                            Text(_subtitle(r.$1, r.$2, app),
                                style: styleFor(_subtitle(r.$1, r.$2, app),
                                    AppText.sans(size: 11, color: AppColors.faint, weight: FontWeight.w400),
                                    minUrdu: 12)),
                            const SizedBox(width: 15),
                            // Mirrors itself under right-to-left.
                            const Icon(Icons.chevron_right, size: 13, color: Color(0xFFC3CBC4)),
                          ],
                        ),
                      ),
                    );
                }),
                // Moderation (FE-2): decisions about what this user wrote, and —
                // for a manager — the landowners' written feedback they can report.
                if (app.isAuthenticated) ...[
                  _plainRow(context, Icons.gavel_outlined, l.moderationNoticesTitle, ur,
                      () => Navigator.of(context)
                          .push(MaterialPageRoute(builder: (_) => const ModerationNoticesScreen()))),
                  if (app.role == 'manager')
                    _plainRow(context, Icons.reviews_outlined, l.feedbackAboutMeTitle, ur,
                        () => Navigator.of(context)
                            .push(MaterialPageRoute(builder: (_) => const MyFeedbackScreen()))),
                ],
                const SizedBox(height: 26),
                OutlineActionButton(
                  label: l.menuSignOut,
                  height: 52,
                  color: AppColors.clay,
                  borderColor: AppColors.hair,
                  onTap: () => showLogoutSheet(context),
                ),
                const SizedBox(height: 18),
                Center(child: Text('CROPSIFY — VERSION 2.4', style: AppText.kicker(color: const Color(0xFFB6C0B8), size: 9.5, letterSpacing: .16))),
              ],
            ),
          ),
        ],
      ),
    ),
  );
  }
}

/// A menu row that opens a screen, styled like the settings rows above it.
Widget _plainRow(BuildContext context, IconData icon, String label, bool ur, VoidCallback onTap) => InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 17, horizontal: 2),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
        child: Row(
          children: [
            Icon(icon, size: 17, color: AppColors.moss),
            const SizedBox(width: 15),
            Expanded(
                child: Text(label,
                    style: ur ? AppText.urdu(size: 15, height: 1.7) : AppText.sans(size: 13, weight: FontWeight.w600))),
            const Icon(Icons.chevron_right, size: 13, color: Color(0xFFC3CBC4)),
          ],
        ),
      ),
    );
