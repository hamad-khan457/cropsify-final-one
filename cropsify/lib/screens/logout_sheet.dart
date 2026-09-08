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
    void doLogout(String msg) {
      Navigator.of(context).pop();
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const LoginScreen()),
        (route) => false,
      );
      showToast(context, msg);
    }

    return SafeArea(
      child: Container(
        padding: const EdgeInsets.fromLTRB(26, 30, 26, 24),
        decoration: const BoxDecoration(color: AppColors.linen),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Kicker('Session', color: AppColors.brass),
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
              onTap: () => doLogout('Signed out of all devices'),
            ),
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
