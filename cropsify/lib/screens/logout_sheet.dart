import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../data/models/device_session.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'login_screen.dart';

Future<void> showLogoutSheet(BuildContext context) {
  return showModalBottomSheet(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: const Color(0x8C101A14),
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
    String t(String en, String urdu) => ur ? urdu : en;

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
        ? t('This phone', 'یہ فون')
        : [
            current.model,
            if (current.location != null) current.location!,
            if (current.startedAt != null) t('logged in ${_loginTime(current.startedAt!)}', 'سائن ان ${_loginTime(current.startedAt!)}'),
          ].join(' · ');

    return Directionality(
      textDirection: ur ? TextDirection.rtl : TextDirection.ltr,
      child: SafeArea(
      bottom: false,
      child: Container(
        // mock: padding:30px 26px 40px — the 40px also covers the home indicator.
        padding: EdgeInsets.fromLTRB(26, 30, 26, math.max(40, MediaQuery.of(context).padding.bottom + 16)),
        decoration: const BoxDecoration(color: AppColors.linen),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Kicker(t('Session', 'سیشن'), color: AppColors.brass, size: 9.5, track: .2),
            const SizedBox(height: 8),
            Text(t('Log out?', 'سائن آؤٹ کریں؟'),
                style: ur ? AppText.urdu(size: 26, height: 1.9) : AppText.serif(size: 28)),
            Container(
              padding: const EdgeInsets.symmetric(vertical: 16),
              margin: const EdgeInsets.only(top: 20),
              decoration: const BoxDecoration(
                  border: Border(top: BorderSide(color: AppColors.line), bottom: BorderSide(color: AppColors.line))),
              child: Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: AppColors.brass)),
                    child: Center(child: Text(app.initials, style: AppText.serif(size: 15))),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(app.displayName, style: AppText.sans(size: 14, weight: FontWeight.w600)),
                        const SizedBox(height: 2),
                        Text(details,
                            style: styleFor(details,
                                AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400))),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (unsent > 0) ...[
              Container(
                margin: const EdgeInsets.only(top: 16),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.amberWash,
                  border: Border.all(color: AppColors.amber.withOpacity(.4)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        t('$unsent item${unsent == 1 ? '' : 's'} saved offline ${unsent == 1 ? 'has' : 'have'} '
                            'not been sent yet and will be lost if you log out now.',
                            'فون میں محفوظ $unsent چیزیں ابھی نہیں بھیجی گئیں۔ ابھی سائن آؤٹ کیا تو یہ ضائع ہو جائیں گی۔'),
                        style: ur
                            ? AppText.urdu(size: 13, height: 1.9)
                            : AppText.sans(size: 12, color: AppColors.ink, weight: FontWeight.w500, height: 1.5),
                      ),
                    ),
                    TextButton(
                      onPressed: _syncing ? null : _syncFirst,
                      child: Text(_syncing ? t('Sending…', 'بھیج رہے ہیں…') : t('Send now', 'ابھی بھیجیں'),
                          style: ur ? AppText.urdu(size: 13, color: AppColors.forest, height: 1.5) : null),
                    ),
                  ],
                ),
              ),
            ],
            if (others > 0)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Text(
                  ur
                      ? 'آپ کا اکاؤنٹ $others اور فون پر بھی کھلا ہے۔ آپ انہیں بھی سائن آؤٹ کر سکتے ہیں۔'
                      : others == 1
                          ? 'One other device is also logged in to your account. You can log it out as well.'
                          : '$others other devices are also logged in to your account. You can log them out as well.',
                  style: ur
                      ? AppText.urdu(size: 13, color: const Color(0xFF7A4A40), height: 1.9)
                      : AppText.sans(size: 12.5, color: const Color(0xFF7A4A40), weight: FontWeight.w400, height: 1.6),
                ),
              ),
            const SizedBox(height: 22),
            PrimaryButton(
                label: t('Log out of this device', 'اس فون سے سائن آؤٹ'),
                height: 54,
                background: AppColors.clay,
                onTap: () => doLogout(t('Logged out', 'سائن آؤٹ ہو گیا'))),
            if (others > 0) ...[
              const SizedBox(height: 8),
              OutlineActionButton(
                label: t('Log out of all devices', 'سب فونز سے سائن آؤٹ'),
                height: 54,
                color: AppColors.clay,
                borderColor: const Color(0xFFE4CFC8),
                track: .24,
                onTap: () => doLogout(t('Logged out of all devices', 'سب فونز سے سائن آؤٹ ہو گیا'), allDevices: true),
              ),
            ],
            const SizedBox(height: 4),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(t('Cancel', 'واپس'),
                    style: ur
                        ? AppText.urdu(size: 13, color: AppColors.muted, height: 1.5)
                        : AppText.sans(size: 12.5, color: AppColors.muted, weight: FontWeight.w500)),
              ),
            ),
          ],
        ),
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
