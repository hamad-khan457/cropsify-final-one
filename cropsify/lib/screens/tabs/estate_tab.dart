import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../data/sample_data.dart';
import '../../models.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../add_parcel_screen.dart';
import '../health_map_screen.dart';
import '../managers_screen.dart';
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
        const Kicker('Overview', track: .24),
        const SizedBox(height: 9),
        Text('Four parcels across the southern Punjab.', style: AppText.serif(size: 31, height: 1.16)),
        const SizedBox(height: 20),
        Container(
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: AppColors.ink), bottom: BorderSide(color: AppColors.line)),
          ),
          // `flex:1;padding:16px 0 15px;border-left:1px solid #E2DBCC;padding-left:14px`
          // — the rule runs the full height of the padded cell, so the inset is
          // padding (not margin) and the row stretches its children.
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: SampleData.estateStats.map((e) {
                return Expanded(
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(14, 16, 0, 15),
                    decoration: const BoxDecoration(border: Border(left: BorderSide(color: AppColors.line))),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(e.$1, style: AppText.serif(size: 28, color: AppColors.forest, height: 1)),
                        const SizedBox(height: 7),
                        Kicker(e.$2, size: 8.5, track: .18),
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),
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
            child: Text('VIEW ALL', style: AppText.kicker(color: AppColors.brass, size: 9.5, letterSpacing: .18)),
          ),
        ),
        ...SampleData.alerts.map((a) => _AlertCard(
              alert: a,
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const HealthMapScreen())),
            )),
        const SizedBox(height: 28),
        const Kicker('Shortcuts', track: .24),
        const SizedBox(height: 14),
        _Shortcuts(
          onAdd: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AddParcelScreen())),
          onPlan: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PlanPickerScreen())),
          onWeather: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const WeatherScreen())),
        ),
        _TeamRow(
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ManagersScreen())),
        ),
        const SizedBox(height: 30),
        const SectionHeaderRow(title: 'Field log'),
        ...SampleData.activity.map((f) => _FieldLogRow(entry: f)),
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
      // `radial-gradient(circle at 86% 6%, rgba(169,140,75,.24),
      // transparent 56%)` at .5 opacity over the forest ground.
      decoration: BoxDecoration(
        color: AppColors.forest,
        gradient: RadialGradient(
          center: const Alignment(.72, -.88),
          radius: .9,
          colors: [AppColors.brass.withOpacity(.24 * .5), AppColors.forest],
          stops: const [0, 1],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.auto_awesome, size: 14, color: AppColors.brass),
              const SizedBox(width: 9),
              Text('MORNING BRIEFING', style: AppText.kicker(color: AppColors.brass, size: 8.5, letterSpacing: .24)),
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
                  Text('REVIEW SATELLITE', style: AppText.kicker(color: AppColors.brass, size: 9.5, letterSpacing: .2)),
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
    // `grid-template-columns:1fr 1fr;gap:1px;background:line;border:1px solid
    // line` — the 1px padding draws the outer rule, the gaps the inner ones.
    // Rows are intrinsically sized so each pair hugs its content, as CSS grid
    // rows do; a single childAspectRatio cannot reproduce that.
    return Container(
      color: AppColors.line,
      padding: const EdgeInsets.all(1),
      child: Column(
        children: [
          for (var row = 0; row < 2; row++) ...[
            if (row > 0) const SizedBox(height: 1),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: _tile(kpis[row * 2])),
                  const SizedBox(width: 1),
                  Expanded(child: _tile(kpis[row * 2 + 1])),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _tile((String, String, String, IconData) k) {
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
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 76),
                child: Text(
                  k.$1.toUpperCase(),
                  style: AppText.sans(size: 8.5, color: AppColors.faint, weight: FontWeight.w600, height: 1.6, letterSpacing: 8.5 * .16),
                ),
              ),
              Icon(k.$4, size: 16, color: AppColors.brass),
            ],
          ),
          const SizedBox(height: 14),
          Text(k.$2, style: AppText.serif(size: 34, height: 1)),
          const SizedBox(height: 5),
          Text(k.$3, style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400)),
        ],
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
                      Text(alert.sev.toUpperCase(), style: AppText.kicker(color: alert.tone, size: 8.5, letterSpacing: .18)),
                      const SizedBox(width: 9),
                      Container(width: 14, height: 1, color: AppColors.line2),
                      const SizedBox(width: 9),
                      Text(alert.type.toUpperCase(), style: AppText.kicker(color: const Color(0xFFA7ADA2), size: 8.5, letterSpacing: .16)),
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
      decoration: BoxDecoration(
        color: AppColors.line,
        border: Border.all(color: AppColors.line),
      ),
      child: Row(
        children: items
            .map((it) => Expanded(
                  child: Container(
                    color: AppColors.card,
                    margin: EdgeInsets.only(right: it == items.last ? 0 : 1),
                    child: InkWell(
                      onTap: it.$3,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 8),
                        child: Column(
                          children: [
                            Icon(it.$2, size: 20, color: AppColors.forest),
                            const SizedBox(height: 11),
                            Text(it.$1.toUpperCase(),
                                textAlign: TextAlign.center,
                                style: AppText.sans(size: 8.5, color: AppColors.moss, weight: FontWeight.w600, height: 1.5, letterSpacing: 8.5 * .14)),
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

/// "Team → View all managers" row that hangs off the bottom of the shortcut
/// grid, matching the mock's border-top:0 attachment.
class _TeamRow extends StatelessWidget {
  final VoidCallback onTap;
  const _TeamRow({required this.onTap});
  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(top: 1),
        padding: const EdgeInsets.all(16),
        decoration: const BoxDecoration(
          color: AppColors.card,
          border: Border(
            left: BorderSide(color: AppColors.line),
            right: BorderSide(color: AppColors.line),
            bottom: BorderSide(color: AppColors.line),
          ),
        ),
        child: Row(
          children: [
            const Icon(Icons.groups_outlined, size: 20, color: AppColors.forest),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Kicker('Team', size: 8.5, track: .16),
                  const SizedBox(height: 2),
                  Text('View all managers', style: AppText.serif(size: 18)),
                ],
              ),
            ),
            const Icon(Icons.chevron_right, size: 15, color: Color(0xFFC3CBC4)),
          ],
        ),
      ),
    );
  }
}

/// One "Field log" entry: roman numeral, bold actor + sentence, timestamp and
/// the trailing chevron the mock puts on every row.
class _FieldLogRow extends StatelessWidget {
  final ActivityEntry entry;
  const _FieldLogRow({required this.entry});
  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () {},
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 2),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 22,
              child: Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Text(entry.i, style: AppText.serif(size: 14, color: AppColors.brass)),
              ),
            ),
            const SizedBox(width: 15),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  RichText(
                    text: TextSpan(
                      style: AppText.sans(size: 12.5, color: AppColors.moss, weight: FontWeight.w400, height: 1.6),
                      children: [
                        TextSpan(text: entry.who, style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.ink)),
                        TextSpan(text: ' ${entry.act}'),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(entry.t.toUpperCase(),
                      style: AppText.kicker(color: const Color(0xFFA7ADA2), size: 8.5, letterSpacing: .16)),
                ],
              ),
            ),
            const SizedBox(width: 15),
            const Padding(
              padding: EdgeInsets.only(top: 2),
              child: Icon(Icons.chevron_right, size: 14, color: Color(0xFFC3CBC4)),
            ),
          ],
        ),
      ),
    );
  }
}
