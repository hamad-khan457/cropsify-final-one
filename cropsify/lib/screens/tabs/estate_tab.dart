import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../data/models/farm_models.dart';
import '../../data/sample_data.dart';
import '../../models.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/announcement_banner.dart';
import '../../widgets/common.dart';
import '../add_parcel_screen.dart';
import '../health_map_screen.dart';
import '../managers_screen.dart';
import '../market_prices_screen.dart';
import '../weather_screen.dart';

class EstateTab extends StatelessWidget {
  const EstateTab({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final d = app.dashboard;

    // Before the first load the sample figures stand in, exactly as the parcel
    // and task lists do — the screen never shows a row of zeroes that reads as
    // "you have no farm".
    final stats = d == null
        ? SampleData.estateStats
        : [
            ('${d.parcelCount}', 'Parcels'),
            (d.totalAcres.round().toString(), 'Acres'),
            ('${d.weatherAlerts + d.openRisks}', 'Alerts'),
          ];

    // The Risk Log is what the system spotted and what it already did about it
    // (FR3.5). Before sign-in there is none, and the design's sample alerts stand
    // in; after sign-in an empty list means nothing is wrong, which is worth
    // saying rather than padding with invented warnings.
    final signedIn = app.isAuthenticated;
    final alerts = signedIn
        ? app.risks.where((r) => r.status == 'open' || r.status == 'assigned')
            .take(4)
            .map(_alertFromRisk)
            .toList()
        : SampleData.alerts;

    final headline = d == null
        ? 'Four parcels across the southern Punjab.'
        : d.parcelCount == 0
            ? 'No parcels registered yet.'
            : '${d.parcelCount} parcel${d.parcelCount == 1 ? '' : 's'}, '
                '${d.totalAcres.round()} acres under management.';

    return RefreshIndicator(
      onRefresh: app.refreshAll,
      color: AppColors.forest,
      child: ListView(
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 26),
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        const AnnouncementBanner(),
        const Kicker('Overview', track: .24),
        const SizedBox(height: 9),
        Text(headline, style: AppText.serif(size: 31, height: 1.16)),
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
              children: stats.map((e) {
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
          _MorningBriefing(
            briefing: app.briefing,
            onReview: () => Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => const HealthMapScreen())),
          ),
        ],
        const SizedBox(height: 24),
        _KpiGrid(dashboard: d, reviewCount: app.reviewCount,
                 alertCount: alerts.length),
        const SizedBox(height: 30),
        SectionHeaderRow(
          title: 'Alerts',
          trailing: InkWell(
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const HealthMapScreen())),
            child: Text('VIEW ALL', style: AppText.kicker(color: AppColors.brass, size: 9.5, letterSpacing: .18)),
          ),
        ),
        if (alerts.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Text('Nothing needs your attention right now.',
                style: AppText.sans(
                    size: 12.5, color: AppColors.muted, weight: FontWeight.w400)),
          ),
        ...alerts.map((a) => _AlertCard(
              alert: a,
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const HealthMapScreen())),
            )),
        const SizedBox(height: 28),
        const Kicker('Shortcuts', track: .24),
        const SizedBox(height: 14),
        _Shortcuts(
          onAdd: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AddParcelScreen())),
          onWeather: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const WeatherScreen())),
          onPrices: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const MarketPricesScreen())),
        ),
        _TeamRow(
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ManagersScreen())),
        ),
        const SizedBox(height: 30),
        const SectionHeaderRow(title: 'Field log'),
        // What actually happened, from the notification feed. The old list was
        // four fixed sentences that never changed however the farm was running.
        if (signedIn && app.notifs.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Text('No activity recorded yet.',
                style: AppText.sans(
                    size: 12.5, color: AppColors.muted, weight: FontWeight.w400)),
          ),
        ...(signedIn
                ? app.notifs.take(6).map(_activityFromNotif)
                : SampleData.activity)
            .map((f) => _FieldLogRow(entry: f)),
      ],
      ),
    );
  }
}

/// A Risk Log row in the shape the alert card renders.
///
/// Severity drives the tone, and `actionTaken` is preferred over `detail` for the
/// body: what the system already did is more use to a landowner than a restated
/// description of the problem.
({String type, String sev, String title, String desc, IconData icon, Color tone})
    _alertFromRisk(RiskEntry r) {
  final tone = switch (r.severity) {
    'critical' => AppColors.clay,
    'high' => AppColors.clay,
    'medium' => AppColors.amber,
    _ => AppColors.slate,
  };
  final icon = switch (r.source) {
    'weather' => Icons.cloud_outlined,
    'disease' => Icons.coronavirus_outlined,
    'satellite' => Icons.satellite_alt_outlined,
    _ => Icons.warning_amber_outlined,
  };
  return (
    type: r.source,
    sev: r.severity,
    title: r.headline,
    desc: [
      if (r.parcelName != null) r.parcelName!,
      r.actionTaken ?? r.detail ?? 'No action taken yet.',
    ].join(' — '),
    icon: icon,
    tone: tone,
  );
}

/// A notification in the shape the field-log row renders.
ActivityEntry _activityFromNotif(NotifItem n) => ActivityEntry(
      who: n.title,
      act: n.body,
      t: n.time,
      i: n.title.isEmpty ? '?' : n.title.characters.first.toUpperCase(),
    );

class _MorningBriefing extends StatelessWidget {
  final VoidCallback onReview;

  /// Null before the first load, or when the request failed. The sample
  /// sentence stands in rather than an empty card.
  final Briefing? briefing;

  const _MorningBriefing({required this.onReview, this.briefing});
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 24),
      // `radial-gradient(circle at 86% 6%, rgba(169,140,75,.24),
      // transparent 56%)` at .5 opacity over the forest ground.
      decoration: BoxDecoration(
        borderRadius: context.corners.br,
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
            briefing?.headline ??
                'Green Acres is showing water stress — vegetation down eighteen percent. '
                    'Rain reaches Muzaffargarh within two days, so hold the spraying on Riverside.',
            style: AppText.serif(
                size: 20, height: 1.44, color: AppColors.cream, style: FontStyle.italic),
          ),

          // Each line states a figure the landowner could go and verify. Urgent
          // ones are marked, because "2 tasks are overdue" and "6 of 8 workers
          // checked in" should not read with the same weight.
          if (briefing != null && briefing!.lines.isNotEmpty) ...[
            const SizedBox(height: 14),
            ...briefing!.lines.take(4).map((line) => Padding(
                  padding: const EdgeInsets.only(bottom: 7),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        margin: const EdgeInsets.only(top: 6, right: 9),
                        width: 5,
                        height: 5,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: line.tone == 'urgent'
                              ? AppColors.clay
                              : line.tone == 'action'
                                  ? AppColors.brass
                                  : AppColors.brass.withOpacity(.45),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          line.text,
                          style: AppText.sans(
                            size: 12.5,
                            height: 1.42,
                            color: AppColors.cream.withOpacity(
                                line.tone == 'neutral' ? .72 : .92),
                            weight: line.tone == 'urgent'
                                ? FontWeight.w600
                                : FontWeight.w400,
                          ),
                        ),
                      ),
                    ],
                  ),
                )),
          ],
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
  final DashboardData? dashboard;
  const _KpiGrid({required this.reviewCount, required this.alertCount, this.dashboard});

  @override
  Widget build(BuildContext context) {
    final d = dashboard;
    final kpis = d == null
        ? [
            ('Pending tasks', '7', '2 awaiting review', Icons.fact_check_outlined),
            ('Active alerts', '$alertCount', '2 marked high', Icons.warning_amber_outlined),
            ('Managers', '3', 'across 4 parcels', Icons.groups_outlined),
            ('Budget used', '68%', 'of PKR 2.4M', Icons.payments_outlined),
          ]
        : [
            ('Pending tasks', '${d.tasksPending}',
                d.tasksOverdue > 0
                    ? '${d.tasksOverdue} overdue'
                    : '${d.tasksAwaitingReview} awaiting review',
                Icons.fact_check_outlined),
            ('Active alerts', '${d.weatherAlerts + d.openRisks}',
                d.criticalRisks > 0 ? '${d.criticalRisks} high severity' : 'none critical',
                Icons.warning_amber_outlined),
            ('Workers today', '${d.workersPresentToday}',
                'of ${d.workersRegistered} registered', Icons.groups_outlined),
            // Null is "no budget set", which is a different answer from 0%.
            // Showing a percentage there would invent a denominator.
            ('Budget used',
                d.utilisationPct == null ? '—' : '${d.utilisationPct}%',
                d.utilisationPct == null
                    ? 'no budget set'
                    : 'of PKR ${_thousands(d.allocatedPkr)}',
                Icons.payments_outlined),
          ];
    // `grid-template-columns:1fr 1fr;gap:1px;background:line;border:1px solid
    // line` — the 1px padding draws the outer rule, the gaps the inner ones.
    // Rows are intrinsically sized so each pair hugs its content, as CSS grid
    // rows do; a single childAspectRatio cannot reproduce that.
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: AppColors.line, borderRadius: context.corners.br),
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
  final VoidCallback onWeather;
  final VoidCallback onPrices;
  const _Shortcuts({required this.onAdd, required this.onWeather, required this.onPrices});
  @override
  Widget build(BuildContext context) {
    final items = [
      ('Register parcel', Icons.add, onAdd),
      ('Weather', Icons.wb_sunny_outlined, onWeather),
      ('Mandi prices', Icons.storefront_outlined, onPrices),
    ];
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: context.corners.br,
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

/// '2.4M', '340K', '8,400' — the compact money form the KPI captions use.
String _thousands(double v) {
  if (v >= 1000000) return '${(v / 1000000).toStringAsFixed(1)}M';
  if (v >= 1000) return '${(v / 1000).round()}K';
  return v.round().toString();
}
