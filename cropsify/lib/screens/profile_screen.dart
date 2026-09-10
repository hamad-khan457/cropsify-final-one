import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../data/sample_data.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'logout_sheet.dart';
import 'settings_detail_screen.dart';

class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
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
                  Container(
                    padding: const EdgeInsets.only(top: 14, bottom: 26),
                    decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.ink))),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: 66,
                          height: 66,
                          decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: AppColors.brass)),
                          child: Center(child: Text(app.initials, style: AppText.serif(size: 24))),
                        ),
                        const SizedBox(height: 20),
                        Text(app.displayName, style: AppText.serif(size: 32, height: 1.1)),
                        const SizedBox(height: 9),
                        Kicker(app.headerRole, size: 9.5, track: .2),
                        const SizedBox(height: 8),
                        Text('${app.displayName.toLowerCase().replaceAll(' ', '.')}@email.com', style: AppText.sans(size: 12, color: AppColors.muted, weight: FontWeight.w400)),
                      ],
                    ),
                  ),
                  ...SampleData.settingsRows.map((r) {
                    final isLang = r.$1 == 'Language';
                    return InkWell(
                        onTap: isLang
                            ? app.toggleLang
                            : () => Navigator.of(context)
                                .push(MaterialPageRoute(builder: (_) => SettingsDetailScreen(title: r.$1))),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 17, horizontal: 2),
                          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
                          child: Row(
                            children: [
                              Icon(r.$3, size: 17, color: AppColors.moss),
                              const SizedBox(width: 15),
                              Expanded(child: Text(r.$1, style: AppText.sans(size: 13, weight: FontWeight.w600))),
                              Text(isLang ? (app.lang == 'ur' ? 'اردو' : 'English') : r.$2,
                                  style: AppText.sans(size: 11, color: AppColors.faint, weight: FontWeight.w400)),
                              const SizedBox(width: 15),
                              const Icon(Icons.chevron_right, size: 13, color: Color(0xFFC3CBC4)),
                            ],
                          ),
                        ),
                      );
                  }),
                  const SizedBox(height: 26),
                  OutlineActionButton(
                    label: 'Sign out',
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
