import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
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

class _LogoutSheet extends StatelessWidget {
  const _LogoutSheet();
  @override
  Widget build(BuildContext context) {
    final app = context.read<AppState>();
    final ownerName = app.displayName;
    // Navigator and messenger are captured up front: the sheet's own context is
    // gone once it pops, so neither can be looked up after the await.
    final navigator = Navigator.of(context, rootNavigator: true);
    final messenger = ScaffoldMessenger.of(context);

    Future<void> doLogout(String msg, {bool allDevices = false}) async {
      Navigator.of(context).pop();
      // signOut revokes the refresh token server-side and always clears local
      // state, even when the network call fails.
      await app.signOut(allDevices: allDevices);
      navigator.pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const LoginScreen()),
        (route) => false,
      );
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Center(child: Text(msg))));
    }

    return SafeArea(
      bottom: false,
      child: Container(
        // mock: padding:30px 26px 40px — the 40px also covers the home indicator.
        padding: EdgeInsets.fromLTRB(26, 30, 26, math.max(40, MediaQuery.of(context).padding.bottom + 16)),
        decoration: const BoxDecoration(color: AppColors.linen),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Kicker('Session', color: AppColors.brass, size: 9.5, track: .2),
            const SizedBox(height: 8),
            Text('Sign out?', style: AppText.serif(size: 28)),
            Container(
              padding: const EdgeInsets.symmetric(vertical: 16),
              margin: const EdgeInsets.only(top: 20),
              decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.line), bottom: BorderSide(color: AppColors.line))),
              child: Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: AppColors.brass)),
                    child: Center(child: Text(app.initials, style: AppText.serif(size: 15))),
                  ),
                  const SizedBox(width: 14),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(ownerName, style: AppText.sans(size: 14, weight: FontWeight.w600)),
                      const SizedBox(height: 2),
                      Text('Session opened today, 8:04 AM · Multan', style: AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400)),
                    ],
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Text(
                'Two other sessions remain active on tablet and web. Sign them out as well for security.',
                style: AppText.sans(size: 12.5, color: const Color(0xFF7A4A40), weight: FontWeight.w400, height: 1.6),
              ),
            ),
            const SizedBox(height: 22),
            PrimaryButton(label: 'Sign out of this device', height: 54, background: AppColors.clay, onTap: () => doLogout('Signed out')),
            const SizedBox(height: 8),
            OutlineActionButton(
              label: 'Sign out everywhere',
              height: 54,
              color: AppColors.clay,
              borderColor: const Color(0xFFE4CFC8),
              track: .24,
              onTap: () => doLogout('Signed out of all devices', allDevices: true),
            ),
            const SizedBox(height: 4),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text('Cancel', style: AppText.sans(size: 12.5, color: AppColors.muted, weight: FontWeight.w500)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
