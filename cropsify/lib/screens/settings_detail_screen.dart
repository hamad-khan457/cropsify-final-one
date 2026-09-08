import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../data/sample_data.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

class SettingsDetailScreen extends StatefulWidget {
  final String title;
  const SettingsDetailScreen({super.key, required this.title});
  @override
  State<SettingsDetailScreen> createState() => _SettingsDetailScreenState();
}

class _SettingsDetailScreenState extends State<SettingsDetailScreen> {
  late Map<String, bool> toggles;

  @override
  void initState() {
    super.initState();
    final rows = SampleData.settingsDetail[widget.title] ?? const [];
    toggles = {for (final r in rows) r.$1: r.$2};
  }

  @override
  Widget build(BuildContext context) {
    final hasToggles = toggles.isNotEmpty;
    final isLanguage = widget.title == 'Language';
    final app = isLanguage ? context.watch<AppState>() : null;
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            SubScreenHeader(title: widget.title),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                children: [
                  if (isLanguage)
                    Column(
                      children: [
                        _langRow('English', 'en', app!.lang, () {
                          if (app.lang != 'en') app.toggleLang();
                        }),
                        _langRow('اردو', 'ur', app.lang, () {
                          if (app.lang != 'ur') app.toggleLang();
                        }),
                      ],
                    )
                  else if (hasToggles)
                    ...toggles.entries.map((e) => Container(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
                          child: Row(
                            children: [
                              Expanded(child: Text(e.key, style: AppText.sans(size: 13.5, weight: FontWeight.w600))),
                              Switch(
                                value: e.value,
                                activeColor: AppColors.forest,
                                onChanged: (v) => setState(() => toggles[e.key] = v),
                              ),
                            ],
                          ),
                        ))
                  else
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 60),
                      child: Column(
                        children: [
                          const Icon(Icons.support_agent_outlined, size: 30, color: Color(0xFFC3CBC4)),
                          const SizedBox(height: 16),
                          Text('Reach the Cropsify team', style: AppText.serif(size: 20, color: AppColors.muted)),
                          const SizedBox(height: 6),
                          Text('support@cropsify.app · +92 300 0000000', style: AppText.sans(size: 12, color: const Color(0xFFA7ADA2), weight: FontWeight.w400)),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _langRow(String label, String code, String active, VoidCallback onTap) {
    final on = active == code;
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 16),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
        child: Row(
          children: [
            Expanded(child: Text(label, style: AppText.sans(size: 14, weight: FontWeight.w600))),
            if (on) const Icon(Icons.check, size: 17, color: AppColors.forest),
          ],
        ),
      ),
    );
  }
}
