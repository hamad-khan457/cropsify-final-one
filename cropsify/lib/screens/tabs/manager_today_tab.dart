import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../data/api/app_exception.dart';
import '../../data/models/farm_models.dart' show WeatherAlert;
import '../../manager_theme.dart';
import '../../models.dart';
import '../../state/app_state.dart';
import '../../widgets/announcement_banner.dart';
import '../../widgets/manager_ui.dart';
import '../add_expense_screen.dart';
import '../agent_screen.dart';
import '../crop_scan_screen.dart';
import '../manager_task_detail_screen.dart';
import '../weather_screen.dart';

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

String _todayLabel() {
  final d = DateTime.now();
  return 'Today · ${_weekdays[d.weekday - 1]} ${d.day} ${_months[d.month - 1]}';
}

class ManagerTodayTab extends StatelessWidget {
  const ManagerTodayTab({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    // The parcels actually assigned to this manager. Two fixed sample parcels
    // used to be printed here, and the heading below claimed "two parcels"
    // however many they really had.
    final parcels = app.parcelChoices.take(3).toList();
    // The auto-agent task the briefing card points at. A real one is any task an
    // agent raised (TaskModel.isAutomatic); the sample set labels its own.
    final live = app.myTasks != null;
    final autoModel =
        app.myTasks?.where((t) => t.isAutomatic && !const ['approved', 'cancelled'].contains(t.status)).firstOrNull;
    final autoTask = live
        ? (autoModel == null ? null : app.mgrTasks.where((t) => t.id == autoModel.id).firstOrNull)
        : app.mgrTasks.where((t) => t.from == 'Auto agent').firstOrNull;

    void open(Widget page) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));

    return ListView(
      padding: mTabPadding(context),
      children: [
        const AnnouncementBanner(),
        MScreenHeading(
          kicker: _todayLabel(),
          title: parcels.isEmpty
              ? 'Field operations'
              : '${parcels.length} parcel${parcels.length == 1 ? '' : 's'} under your watch today',
        ),
        mGap,
        if (parcels.isEmpty)
          const MEmptyState(
            icon: Icons.eco_outlined,
            compact: true,
            message: 'No parcels assigned to you yet. Your landowner will add you to one.',
          )
        else
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final p in parcels) ...[
                Expanded(
                  child: MCard(
                    radius: MShape.tile,
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        MIconBadge(Icons.eco_outlined, size: 34, tone: p.crop == null ? MTone.neutral : MTone.leaf),
                        const SizedBox(height: 8),
                        Text(p.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: MText.body(weight: FontWeight.w600).copyWith(fontSize: 14)),
                        Text(p.crop ?? 'No crop recorded',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
                      ],
                    ),
                  ),
                ),
                if (p != parcels.last) const SizedBox(width: 10),
              ],
            ],
          ),
        const _WeatherBanner(),
        mGap,
        _KpiGrid(app: app),
        // Signed in with nothing raised by an agent: no card, rather than the
        // sample's invented investigation on someone else's parcel.
        if (!live || autoTask != null) ...[
          mGap,
          MCard(
            color: MColors.hero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Wraps, not a Row: with larger text the two pills no longer
                // fit side by side on a small phone, and a Row overflowed.
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    const MPill('Auto-assigned',
                        tone: MTone(Color(0x24FFFFFF), Colors.white), icon: Icons.auto_awesome),
                    if (autoTask != null) MPill(autoTask.priority.label, tone: autoTask.priority.tone),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  live ? autoTask!.title : 'Investigate the Green Acres SE zone — likely water stress',
                  style: MText.cardTitle(color: Colors.white).copyWith(fontSize: 19, height: 1.3),
                ),
                const SizedBox(height: 4),
                Text(
                  live
                      ? '${autoTask!.parcel} · raised by the ${autoModel!.source} agent'
                      : 'Reach the GPS pin and file photo proof today.',
                  style: MText.secondary(color: MColors.heroText),
                ),
                if (autoTask != null) ...[
                  const SizedBox(height: 14),
                  FilledButton(
                    onPressed: () => open(ManagerTaskDetailScreen(task: autoTask)),
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: MColors.hero,
                      minimumSize: const Size(0, 46),
                      shape: const StadiumBorder(),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('Open task', style: MText.button(color: MColors.hero)),
                        const SizedBox(width: 8),
                        const Icon(Icons.arrow_forward, size: 18),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
        mGap,
        const MSectionLabel('Field tools'),
        const SizedBox(height: 8),
        Row(
          children: [
            _tool('Scan crop', Icons.center_focus_weak, MTone.leaf, () => open(const CropScanScreen())),
            const SizedBox(width: 10),
            _tool('Log expense', Icons.receipt_long_outlined, MTone.brass, () => open(const AddExpenseScreen())),
            const SizedBox(width: 10),
            // Irrigation planning stays on the Field tab ("Plan irrigation").
            _tool('AI agent', Icons.auto_awesome, MTone.slate, () => open(const AgentScreen())),
          ],
        ),
      ],
    );
  }

  Widget _tool(String label, IconData icon, MTone tone, VoidCallback onTap) {
    return Expanded(
      child: MCard(
        radius: MShape.tile,
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
        onTap: onTap,
        child: Column(
          children: [
            MIconBadge(icon, tone: tone),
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

class _KpiGrid extends StatelessWidget {
  final AppState app;
  const _KpiGrid({required this.app});

  static String _pkr(double v) => v >= 1e6
      ? 'PKR ${(v / 1e6).toStringAsFixed(2)}M'
      : v >= 1e3
          ? 'PKR ${(v / 1e3).round()}k'
          : 'PKR ${v.round()}';

  @override
  Widget build(BuildContext context) {
    // Signed in, every figure comes from the server; the fixed numbers below
    // are the sample's, shown only before sign-in.
    final tasks = app.myTasks;
    final openTasks = tasks?.where((t) => !const ['approved', 'cancelled'].contains(t.status)).length;
    final overdue = tasks?.where((t) => t.isOverdue).length;
    final openRisks = app.risks.where((r) => const ['open', 'assigned'].contains(r.status)).toList();
    final summary = app.financeSummary;

    final (taskValue, taskNote) =
        tasks == null ? ('${app.mgrTasks.length}', '2 overdue') : ('$openTasks', '$overdue overdue');
    final overdueCount = tasks == null ? 2 : (overdue ?? 0);
    final (alertValue, alertNote) = !app.isAuthenticated
        ? ('2', '1 with a task')
        : ('${openRisks.length}', '${openRisks.where((r) => r.taskId != null).length} with a task');
    final (budgetValue, budgetNote) = summary == null
        ? (app.isAuthenticated ? ('—', 'No budget loaded') : ('38%', 'of PKR 1.26M'))
        : summary.allocatedPkr <= 0
            ? ('—', 'No budget set')
            : ('${(summary.remainingPkr / summary.allocatedPkr * 100).round()}%', 'of ${_pkr(summary.allocatedPkr)}');

    Widget tile(Widget child) => Expanded(child: child);

    return Column(
      children: [
        Row(
          // Each tile sizes to its own content: a label that wraps on a
          // large-text phone grows its tile instead of overflowing it.
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            tile(MStatTile(
              icon: Icons.check_circle_outline,
              value: taskValue,
              label: 'Open tasks',
              note: taskNote,
              noteColor: overdueCount > 0 ? MColors.clay : null,
              onTap: () => app.setManagerTab(1),
            )),
            const SizedBox(width: 12),
            tile(MStatTile(
              icon: Icons.groups_outlined,
              tone: MTone.slate,
              value: '${app.mgrActiveWorkers}',
              label: 'Workers present',
              note: 'of ${app.workers.length} rostered',
              onTap: () => app.setManagerTab(2),
            )),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          // Each tile sizes to its own content: a label that wraps on a
          // large-text phone grows its tile instead of overflowing it.
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            tile(MStatTile(
              icon: Icons.warning_amber_rounded,
              tone: MTone.clay,
              value: alertValue,
              label: 'Field alerts',
              note: alertNote,
              onTap: () => app.setManagerTab(4),
            )),
            const SizedBox(width: 12),
            tile(MStatTile(
              icon: Icons.account_balance_wallet_outlined,
              tone: MTone.brass,
              value: budgetValue,
              label: 'Budget left',
              note: budgetNote,
              onTap: () => app.setManagerTab(3),
            )),
          ],
        ),
      ],
    );
  }
}

/// FR1.26 / UI-7: the most serious weather alert on the manager's parcels, at
/// the top of the day, so a storm is not something they find by opening the
/// weather screen. Tap opens that parcel's weather; the cross hides it for this
/// session only — the alert itself stays until someone acknowledges it (FR8.8).
class _WeatherBanner extends StatefulWidget {
  const _WeatherBanner();

  @override
  State<_WeatherBanner> createState() => _WeatherBannerState();
}

class _WeatherBannerState extends State<_WeatherBanner> {
  List<WeatherAlert> alerts = const [];

  static const _rank = {'severe': 0, 'warning': 1, 'watch': 2};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final app = context.read<AppState>();
    if (!app.isAuthenticated) return;
    try {
      final list = await app.weatherAlerts();
      if (mounted) setState(() => alerts = list);
    } on AppException {
      // No banner is the honest fallback: the weather screen still has the alerts.
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final open = alerts.where((a) => !a.isAcknowledged && !app.dismissedWeatherBanners.contains(a.id)).toList()
      ..sort((a, b) {
        final bySeverity = (_rank[a.severity] ?? 3).compareTo(_rank[b.severity] ?? 3);
        return bySeverity != 0 ? bySeverity : a.forecastDate.compareTo(b.forecastDate);
      });
    if (open.isEmpty) return const SizedBox.shrink();
    final alert = open.first;

    return Padding(
      padding: const EdgeInsets.only(top: MShape.gap),
      child: Container(
        decoration: BoxDecoration(
          color: MColors.warnBannerBg,
          border: Border.all(color: const Color(0xFFEEDDB8)),
          borderRadius: MShape.r(MShape.card),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: MShape.r(MShape.card),
            onTap: () =>
                Navigator.of(context).push(MaterialPageRoute(builder: (_) => WeatherScreen(parcelId: alert.parcelId))),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 8, 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      MPill(alert.severity == 'watch' ? 'Weather alert' : 'Weather ${alert.severity}',
                          tone: alert.severity == 'watch'
                              ? const MTone(Color(0xFFF2E2BF), MColors.warnBannerInk)
                              : severityTone(alert.severity),
                          icon: Icons.warning_amber_rounded),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          [
                            if (alert.parcelName != null) alert.parcelName!,
                            alert.forecastDate,
                            if (open.length > 1) '+${open.length - 1} more',
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MText.pill(color: MColors.muted, weight: FontWeight.w400),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Hide for now',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.close, size: 16, color: MColors.warnBannerInk),
                        onPressed: () => app.dismissWeatherBanner(alert.id),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(alert.headline, style: MText.cardTitle()),
                            if (alert.recommendations.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(alert.recommendations.first,
                                  maxLines: 2, overflow: TextOverflow.ellipsis, style: MText.secondary()),
                            ],
                          ],
                        ),
                      ),
                      const Padding(
                        padding: EdgeInsets.only(right: 8),
                        child: Icon(Icons.chevron_right, color: MColors.ink),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
