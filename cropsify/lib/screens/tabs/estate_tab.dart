import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../data/models/farm_models.dart';
import '../../data/sample_data.dart';
import '../../models.dart';
import '../../state/app_state.dart';
import '../../manager_theme.dart';
import '../../widgets/announcement_banner.dart';
import '../../widgets/landowner_ui.dart';
import '../../widgets/manager_ui.dart';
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

    void open(Widget page) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    final log = (signedIn ? app.notifs.take(6).map(_activityFromNotif) : SampleData.activity).toList();

    return RefreshIndicator(
      onRefresh: app.refreshAll,
      color: MColors.forest,
      child: ListView(
        padding: mTabPadding(context),
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          const AnnouncementBanner(),
          MScreenHeading(kicker: 'Overview', title: headline),
          mGap,
          _StatStrip(stats: stats),
          if (app.showBriefing) ...[
            mGap,
            _MorningBriefing(
              briefing: app.briefing,
              onReview: () => open(const HealthMapScreen()),
            ),
          ],
          mGap,
          _KpiGrid(dashboard: d, reviewCount: app.reviewCount, alertCount: alerts.length),
          mGap,
          MSectionLabel(
            'Alerts',
            trailing: MLinkButton(label: 'View all', onTap: () => open(const HealthMapScreen())),
          ),
          const SizedBox(height: 8),
          if (alerts.isEmpty)
            const MEmptyState(
              icon: Icons.check_circle_outline,
              compact: true,
              message: 'Nothing needs your attention right now.',
            ),
          for (final a in alerts) ...[
            _AlertCard(alert: a, onTap: () => open(const HealthMapScreen())),
            if (a != alerts.last) const SizedBox(height: 10),
          ],
          mGap,
          const MSectionLabel('Shortcuts'),
          const SizedBox(height: 8),
          Row(
            children: [
              _tool('Register parcel', Icons.add, () => open(const AddParcelScreen())),
              const SizedBox(width: 10),
              _tool('Weather', Icons.wb_sunny_outlined, () => open(const WeatherScreen())),
              const SizedBox(width: 10),
              _tool('Mandi prices', Icons.storefront_outlined, () => open(const MarketPricesScreen())),
            ],
          ),
          const SizedBox(height: 10),
          MListRow(
            leading: const MIconBadge(Icons.groups_outlined),
            title: 'View all managers',
            subtitle: 'Team',
            trailing: const Icon(Icons.chevron_right, size: 22, color: MColors.forest),
            onTap: () => open(const ManagersScreen()),
          ),
          mGap,
          const MSectionLabel('Field log'),
          const SizedBox(height: 8),
          // What actually happened, from the notification feed. The old list was
          // four fixed sentences that never changed however the farm was running.
          if (signedIn && app.notifs.isEmpty)
            const MEmptyState(icon: Icons.history, compact: true, message: 'No activity recorded yet.')
          else
            MCard(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Column(
                children: [
                  for (var i = 0; i < log.length; i++) ...[
                    if (i > 0) const Divider(height: 1, color: MColors.skeleton),
                    _FieldLogRow(entry: log[i]),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _tool(String label, IconData icon, VoidCallback onTap) {
    return Expanded(
      child: MCard(
        radius: MShape.tile,
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
        onTap: onTap,
        child: Column(
          children: [
            MIconBadge(icon),
            const SizedBox(height: 8),
            Text(label,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MText.body(weight: FontWeight.w500).copyWith(fontSize: 14)),
          ],
        ),
      ),
    );
  }
}

/// Parcels · Acres · Alerts in one white card, split by thin rules.
class _StatStrip extends StatelessWidget {
  final List<(String, String)> stats;
  const _StatStrip({required this.stats});

  @override
  Widget build(BuildContext context) {
    return MCard(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: IntrinsicHeight(
        child: Row(
          children: [
            for (var i = 0; i < stats.length; i++) ...[
              if (i > 0) const VerticalDivider(width: 1, color: MColors.skeleton),
              Expanded(
                child: Column(
                  children: [
                    Text(stats[i].$1, style: MText.figure(size: 26, color: MColors.forest)),
                    const SizedBox(height: 2),
                    Text(stats[i].$2, style: MText.secondary()),
                  ],
                ),
              ),
            ],
          ],
        ),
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
    'critical' => MColors.clay,
    'high' => MColors.clay,
    'medium' => MColors.amber,
    _ => MColors.slate,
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

/// The day's summary on the dark green hero card, as the manager's
/// auto-assigned task card is drawn.
class _MorningBriefing extends StatelessWidget {
  final VoidCallback onReview;

  /// Null before the first load, or when the request failed. The sample
  /// sentence stands in rather than an empty card.
  final Briefing? briefing;

  const _MorningBriefing({required this.onReview, this.briefing});
  @override
  Widget build(BuildContext context) {
    return MCard(
      color: MColors.hero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const MPill('Morning briefing', tone: MTone(Color(0x24FFFFFF), Colors.white), icon: Icons.auto_awesome),
          const SizedBox(height: 12),
          Text(
            briefing?.headline ??
                'Green Acres is showing water stress — vegetation down eighteen percent. '
                    'Rain reaches Muzaffargarh within two days, so hold the spraying on Riverside.',
            style: MText.cardTitle(color: Colors.white).copyWith(height: 1.4),
          ),

          // Each line states a figure the landowner could go and verify. Urgent
          // ones are marked, because "2 tasks are overdue" and "6 of 8 workers
          // checked in" should not read with the same weight.
          if (briefing != null && briefing!.lines.isNotEmpty) ...[
            const SizedBox(height: 12),
            ...briefing!.lines.take(4).map((line) => Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        margin: const EdgeInsets.only(top: 7, right: 10),
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: line.tone == 'urgent'
                              ? MColors.badge
                              : line.tone == 'action'
                                  ? MColors.brass
                                  : const Color(0x99CFE3D5),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          line.text,
                          style: MText.secondary(
                            color: line.tone == 'neutral' ? MColors.heroText : Colors.white,
                            weight: line.tone == 'urgent' ? FontWeight.w600 : FontWeight.w400,
                          ),
                        ),
                      ),
                    ],
                  ),
                )),
          ],
          const SizedBox(height: 14),
          FilledButton(
            onPressed: onReview,
            style: FilledButton.styleFrom(
              backgroundColor: Colors.white,
              foregroundColor: MColors.hero,
              minimumSize: const Size(0, 46),
              shape: const StadiumBorder(),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Review satellite', style: MText.button(color: MColors.hero)),
                const SizedBox(width: 8),
                const Icon(Icons.arrow_forward, size: 18),
              ],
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
            ('Pending tasks', '7', '2 awaiting review', Icons.fact_check_outlined, MTone.leaf),
            ('Active alerts', '$alertCount', '2 marked high', Icons.warning_amber_rounded, MTone.clay),
            ('Managers', '3', 'across 4 parcels', Icons.groups_outlined, MTone.slate),
            ('Budget used', '68%', 'of PKR 2.4M', Icons.account_balance_wallet_outlined, MTone.brass),
          ]
        : [
            ('Pending tasks', '${d.tasksPending}',
                d.tasksOverdue > 0
                    ? '${d.tasksOverdue} overdue'
                    : '${d.tasksAwaitingReview} awaiting review',
                Icons.fact_check_outlined, MTone.leaf),
            ('Active alerts', '${d.weatherAlerts + d.openRisks}',
                d.criticalRisks > 0 ? '${d.criticalRisks} high severity' : 'none critical',
                Icons.warning_amber_rounded, MTone.clay),
            ('Workers today', '${d.workersPresentToday}',
                'of ${d.workersRegistered} registered', Icons.groups_outlined, MTone.slate),
            // Null is "no budget set", which is a different answer from 0%.
            // Showing a percentage there would invent a denominator.
            ('Budget used',
                d.utilisationPct == null ? '—' : '${d.utilisationPct}%',
                d.utilisationPct == null
                    ? 'no budget set'
                    : 'of PKR ${_thousands(d.allocatedPkr)}',
                Icons.account_balance_wallet_outlined, MTone.brass),
          ];
    final overdue = d != null && d.tasksOverdue > 0;

    Widget tile(int i) => Expanded(
          child: MStatTile(
            icon: kpis[i].$4,
            tone: kpis[i].$5,
            value: kpis[i].$2,
            label: kpis[i].$1,
            note: kpis[i].$3,
            noteColor: i == 0 && overdue ? MColors.clay : null,
          ),
        );

    return Column(
      children: [
        for (var row = 0; row < 2; row++) ...[
          if (row > 0) const SizedBox(height: 12),
          Row(
            // Each tile sizes to its own content: a label that wraps on a
            // large-text phone grows its tile instead of overflowing it.
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [tile(row * 2), const SizedBox(width: 12), tile(row * 2 + 1)],
          ),
        ],
      ],
    );
  }
}

/// One open risk: what kind it is, how serious, and what happened.
class _AlertCard extends StatelessWidget {
  final ({String type, String sev, String title, String desc, IconData icon, Color tone}) alert;
  final VoidCallback onTap;
  const _AlertCard({required this.alert, required this.onTap});

  static String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  @override
  Widget build(BuildContext context) {
    final sevTone = switch (alert.sev.toLowerCase()) {
      'critical' || 'high' => MTone.clay,
      'medium' => MTone.amber,
      _ => MTone.slate,
    };
    return MCard(
      radius: MShape.tile,
      padding: const EdgeInsets.all(16),
      onTap: onTap,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MIconBadge(alert.icon),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(alert.title, style: MText.body(weight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(alert.desc, style: MText.secondary()),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    MPill(_cap(alert.sev), tone: sevTone),
                    MPill(_cap(alert.type), tone: MTone.neutral),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// One "Field log" entry: an initial, bold actor + sentence, and the time.
class _FieldLogRow extends StatelessWidget {
  final ActivityEntry entry;
  const _FieldLogRow({required this.entry});
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MAvatar(entry.i, size: 36),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text.rich(
                  TextSpan(
                    style: MText.secondary(color: MColors.body),
                    children: [
                      TextSpan(text: entry.who, style: const TextStyle(fontWeight: FontWeight.w600, color: MColors.ink)),
                      TextSpan(text: ' ${entry.act}'),
                    ],
                  ),
                ),
                const SizedBox(height: 4),
                Text(entry.t, style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
              ],
            ),
          ),
        ],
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
