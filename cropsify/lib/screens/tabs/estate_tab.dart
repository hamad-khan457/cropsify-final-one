import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../data/sample_data.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../add_parcel_screen.dart';
import '../health_map_screen.dart';
import '../plan_picker_screen.dart';
import '../weather_screen.dart';

class EstateTab extends StatelessWidget {
  const EstateTab({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    return ListView(
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 26),
      children: [
        const Kicker('Estate overview'),
        const SizedBox(height: 9),
        Text('Four parcels across the southern Punjab.', style: AppText.serif(size: 31, height: 1.16)),
        const SizedBox(height: 20),
        Container(
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: AppColors.ink), bottom: BorderSide(color: AppColors.line)),
          ),
          child: Row(
            children: SampleData.estateStats.map((e) {
              return Expanded(
                child: Container(
                  padding: const EdgeInsets.only(left: 14),
                  margin: const EdgeInsets.symmetric(vertical: 16),
                  decoration: const BoxDecoration(border: Border(left: BorderSide(color: AppColors.line))),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(e.$1, style: AppText.serif(size: 28, color: AppColors.forest, height: 1)),
                      const SizedBox(height: 7),
                      Kicker(e.$2, size: 8.5),
                    ],
                  ),
                ),
              );
            }).toList(),
          ),
        ),
        if (app.showBriefing) ...[
          const SizedBox(height: 24),
          _MorningBriefing(onReview: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const HealthMapScreen()))),
        ],
        const SizedBox(height: 24),
        _KpiGrid(reviewCount: app.reviewCount, alertCount: SampleData.alerts.length),
        const SizedBox(height: 30),
        SectionHeaderRow(
          title: 'Alerts',
          trailing: InkWell(
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const HealthMapScreen())),
            child: Text('View all', style: AppText.kicker(color: AppColors.brass, size: 9.5)),
          ),
        ),
        ...SampleData.alerts.map((a) => _AlertCard(
              alert: a,
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const HealthMapScreen())),
            )),
        const SizedBox(height: 28),
        const Kicker('Shortcuts'),
        const SizedBox(height: 14),
        _Shortcuts(
          onAdd: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AddParcelScreen())),
          onPlan: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PlanPickerScreen())),
          onWeather: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const WeatherScreen())),
        ),
        const SizedBox(height: 30),
        const SectionHeaderRow(title: 'Field log'),
        ...SampleData.activity.map((f) => Container(
              padding: const EdgeInsets.symmetric(vertical: 16),
              decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 22, child: Text(f.i, style: AppText.serif(size: 14, color: AppColors.brass))),
                  const SizedBox(width: 15),
                  Expanded(
                    child: RichText(
                      text: TextSpan(
                        style: AppText.sans(size: 12.5, color: AppColors.moss, weight: FontWeight.w400, height: 1.6),
                        children: [
                          TextSpan(text: '${f.who} ', style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.ink)),
                          TextSpan(text: f.act),
                          TextSpan(text: '\n${f.t}', style: AppText.kicker(color: const Color(0xFFA7ADA2), size: 8.5)),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            )),
      ],
    );
  }
}

class _MorningBriefing extends StatelessWidget {
  final VoidCallback onReview;
  const _MorningBriefing({required this.onReview});
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 24),
      decoration: BoxDecoration(color: AppColors.forest, borderRadius: BorderRadius.circular(2)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.auto_awesome, size: 14, color: AppColors.brass),
              const SizedBox(width: 9),
              Text('Morning briefing', style: AppText.kicker(color: AppColors.brass, size: 8.5)),
            ],
          ),
          const SizedBox(height: 15),
          Text(
            'Green Acres is showing water stress — vegetation down eighteen percent. Rain reaches Muzaffargarh within two days, so hold the spraying on Riverside.',
            style: AppText.serif(size: 20, height: 1.44, color: AppColors.cream, style: FontStyle.italic),
          ),
          const SizedBox(height: 20),
          InkWell(
            onTap: onReview,
            child: Container(
              padding: const EdgeInsets.only(bottom: 5),
              decoration: BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.brass.withOpacity(.5)))),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Review satellite', style: AppText.kicker(color: AppColors.brass, size: 9.5)),
                  const SizedBox(width: 9),
                  const Icon(Icons.arrow_forward, size: 14, color: AppColors.brass),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _KpiGrid extends StatelessWidget {
  final int reviewCount;
  final int alertCount;
  const _KpiGrid({required this.reviewCount, required this.alertCount});
  @override
  Widget build(BuildContext context) {
    final kpis = [
      ('Pending tasks', '7', '2 awaiting review', Icons.fact_check_outlined),
      ('Active alerts', '$alertCount', '2 marked high', Icons.warning_amber_outlined),
      ('Managers', '3', 'across 4 parcels', Icons.groups_outlined),
      ('Budget used', '68%', 'of PKR 2.4M', Icons.payments_outlined),
    ];
    return Container(
      color: AppColors.line,
      child: GridView.count(
        crossAxisCount: 2,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        crossAxisSpacing: 1,
        mainAxisSpacing: 1,
        childAspectRatio: 1.15,
        children: kpis.map((k) {
          return Container(
            color: AppColors.card,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    SizedBox(width: 76, child: Text(k.$1.toUpperCase(), style: AppText.kicker(size: 8.5, letterSpacing: 1))),
                    Icon(k.$4, size: 16, color: AppColors.brass),
                  ],
                ),
                const Spacer(),
                Text(k.$2, style: AppText.serif(size: 34, height: 1)),
                const SizedBox(height: 5),
                Text(k.$3, style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400)),
              ],
            ),
          );
        }).toList(),
      ),
    );
  }
}

class _AlertCard extends StatelessWidget {
  final ({String type, String sev, String title, String desc, IconData icon, Color tone}) alert;
  final VoidCallback onTap;
  const _AlertCard({required this.alert, required this.onTap});
  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 17, horizontal: 2),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(padding: const EdgeInsets.only(top: 2), child: Icon(alert.icon, size: 18, color: alert.tone)),
            const SizedBox(width: 15),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(alert.sev.toUpperCase(), style: AppText.kicker(color: alert.tone, size: 8.5)),
                      const SizedBox(width: 9),
                      Container(width: 14, height: 1, color: AppColors.line2),
                      const SizedBox(width: 9),
                      Text(alert.type.toUpperCase(), style: AppText.kicker(color: const Color(0xFFA7ADA2), size: 8.5, letterSpacing: .9)),
                    ],
                  ),
                  const SizedBox(height: 7),
                  Text(alert.title, style: AppText.serif(size: 18, height: 1.32)),
                  const SizedBox(height: 4),
                  Text(alert.desc, style: AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Shortcuts extends StatelessWidget {
  final VoidCallback onAdd;
  final VoidCallback onPlan;
  final VoidCallback onWeather;
  const _Shortcuts({required this.onAdd, required this.onPlan, required this.onWeather});
  @override
  Widget build(BuildContext context) {
    final items = [
      ('Register parcel', Icons.add, onAdd),
      ('Crop plan', Icons.eco_outlined, onPlan),
      ('Weather', Icons.wb_sunny_outlined, onWeather),
    ];
    return Container(
      color: AppColors.line,
      child: Row(
        children: items
            .map((it) => Expanded(
                  child: Container(
                    color: AppColors.card,
                    margin: const EdgeInsets.only(right: 1),
                    child: InkWell(
                      onTap: it.$3,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 8),
                        child: Column(
                          children: [
                            Icon(it.$2, size: 20, color: AppColors.forest),
                            const SizedBox(height: 11),
                            Text(it.$1.toUpperCase(), textAlign: TextAlign.center, style: AppText.kicker(color: AppColors.moss, size: 8.5, letterSpacing: .8)),
                          ],
                        ),
                      ),
                    ),
                  ),
                ))
            .toList(),
      ),
    );
  }
}
