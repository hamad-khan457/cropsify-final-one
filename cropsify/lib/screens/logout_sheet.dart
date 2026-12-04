import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../data/models/device_session.dart';
import '../l10n/l10n.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
// AppText.urdu: workers see this sheet in Urdu, which Lexend cannot draw.
import '../theme.dart' show AppText;
import '../widgets/common.dart' show styleFor;
import '../widgets/manager_ui.dart';
import 'login_screen.dart';

Future<void> showLogoutSheet(BuildContext context) {
  return showModalBottomSheet(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: const Color(0x8C101A14),
    showDragHandle: false,
    isScrollControlled: true,
    builder: (context) => const _LogoutSheet(),
  );
}

/// "Log out?" — with the truth about this phone: its model, where it is and
/// when it logged in; how many other phones are logged in (and the option to log
/// those out too, only when there are any); and a warning if work saved offline
/// has not reached the server yet, since logging out deletes it from the phone.
class _LogoutSheet extends StatefulWidget {
  const _LogoutSheet();

  @override
  State<_LogoutSheet> createState() => _LogoutSheetState();
}

class _LogoutSheetState extends State<_LogoutSheet> {
  List<DeviceSession>? _sessions;
  bool _syncing = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final list = await context.read<AppState>().deviceSessions();
      if (mounted) setState(() => _sessions = list);
    } catch (_) {
      // Offline: the sheet still works, just without the device details.
    }
  }

  Future<void> _syncFirst() async {
    setState(() => _syncing = true);
    await context.read<AppState>().syncNow();
    if (mounted) setState(() => _syncing = false);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final sessions = _sessions;
    final current = sessions?.where((s) => s.current).firstOrNull;
    final others = sessions?.where((s) => !s.current).length ?? 0;
    final unsent = app.outbox.length;
    // Read before signing out: afterwards there is no worker to be in Urdu for.
    final ur = app.workerUrdu;
    // Captured now for the same reason: signing out switches the app's locale
    // back to English while this sheet is still on screen.
    final l = AppLocalizations.of(context);

    // Navigator and messenger are captured up front: the sheet's own context is
    // gone once it pops, so neither can be looked up after the await.
    final navigator = Navigator.of(context, rootNavigator: true);
    final messenger = ScaffoldMessenger.of(context);

    Future<void> doLogout(String msg, {bool allDevices = false}) async {
      Navigator.of(context).pop();
      // signOut revokes this phone's session (or all of them) server-side and
      // always clears the phone, even when the network call fails.
      await app.signOut(allDevices: allDevices);
      navigator.pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const LoginScreen()),
        (route) => false,
      );
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
            content: Center(
                child: Text(msg, style: ur ? AppText.urdu(size: 13, color: Colors.white, height: 1.8) : null))));
    }

    // Shown once the device list arrives; offline it stays "This phone".
    final details = current == null
        ? l.logoutPhone
        : [
            current.model,
            if (current.location != null) current.location!,
            if (current.startedAt != null) l.logoutLoggedValue(_loginTime(current.startedAt!)),
          ].join(' · ');

    return SafeArea(
      bottom: false,
      child: Container(
        padding: EdgeInsets.fromLTRB(18, 10, 18, math.max(24, MediaQuery.of(context).padding.bottom + 16)),
        decoration: const BoxDecoration(
          color: MColors.card,
          borderRadius: BorderRadius.vertical(top: Radius.circular(MShape.card)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 16),
                decoration: BoxDecoration(color: MColors.line, borderRadius: MShape.r(4)),
              ),
            ),
            Row(children: [
              const MIconBadge(Icons.logout, tone: MTone.clay),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(l.logoutSession,
                      style: ur ? AppText.urdu(size: 12, color: MColors.muted, height: 1.7) : MText.secondary()),
                  Text(l.logoutLogOut, style: ur ? AppText.urdu(size: 22, height: 1.8) : MText.pageTitle()),
                ]),
              ),
            ]),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: MColors.quiet, borderRadius: MShape.r(MShape.tile)),
              child: Row(
                children: [
                  MAvatar(app.initials, size: 42),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(app.displayName, style: MText.body(weight: FontWeight.w600)),
                        Text(details, style: styleFor(details, MText.secondary())),
                      ],
                    ),
                  ),
                  const Icon(Icons.phone_android, color: MColors.forest),
                ],
              ),
            ),
            if (unsent > 0) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
                decoration: BoxDecoration(color: MColors.warnBannerBg, borderRadius: MShape.r(MShape.field)),
                child: Row(
                  children: [
                    const Icon(Icons.cloud_upload_outlined, size: 18, color: MColors.warnBannerInk),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        l.logoutUnsentWarning(unsent),
                        style: ur
                            ? AppText.urdu(size: 13, height: 1.9)
                            : MText.secondary(color: MColors.warnBannerInk),
                      ),
                    ),
                    TextButton(
                      onPressed: _syncing ? null : _syncFirst,
                      child: Text(_syncing ? l.logoutSending : l.logoutSendNow,
                          style: ur ? AppText.urdu(size: 13, color: MColors.forest, height: 1.5) : null),
                    ),
                  ],
                ),
              ),
            ],
            if (others > 0) ...[
              const SizedBox(height: 12),
              Text(
                l.logoutOtherDevices(others),
                style: ur ? AppText.urdu(size: 13, color: MColors.clay, height: 1.9) : MText.secondary(color: MColors.clay),
              ),
            ],
            const SizedBox(height: 18),
            MPrimaryButton(
              label: l.logoutLogOutDevice,
              icon: Icons.logout,
              color: MColors.clay,
              onTap: () => doLogout(l.logoutLoggedOut),
            ),
            if (others > 0) ...[
              const SizedBox(height: 8),
              MSecondaryButton(
                label: l.logoutLogOutAllDevices,
                color: MColors.clay,
                onTap: () => doLogout(l.logoutLoggedOutAllDevices, allDevices: true),
              ),
            ],
            const SizedBox(height: 4),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(l.logoutCancel,
                    style: ur
                        ? AppText.urdu(size: 13, color: MColors.forest, height: 1.5)
                        : MText.button(color: MColors.forest, size: 14)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _loginTime(DateTime at) {
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final l = at.toLocal();
    final hh = l.hour % 12 == 0 ? 12 : l.hour % 12;
    return '${l.day} ${months[l.month - 1]}, $hh:${l.minute.toString().padLeft(2, '0')} ${l.hour < 12 ? 'AM' : 'PM'}';
  }
}
