import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../data/api/app_exception.dart';
import '../../data/models/farm_models.dart' show WeatherAlert;
import '../../models.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/announcement_banner.dart';
import '../../widgets/common.dart';
import '../add_expense_screen.dart';
import '../crop_scan_screen.dart';
import '../irrigation_screen.dart';
import '../manager_task_detail_screen.dart';
import '../weather_screen.dart';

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
    final autoModel = app.myTasks
        ?.where((t) => t.isAutomatic && !const ['approved', 'cancelled'].contains(t.status))
        .firstOrNull;
    final autoTask = live
        ? (autoModel == null ? null : app.mgrTasks.where((t) => t.id == autoModel.id).firstOrNull)
        : app.mgrTasks.where((t) => t.from == 'Auto agent').firstOrNull;

    return ListView(
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 26),
      children: [
        const AnnouncementBanner(),
        const Kicker('Field operations', track: .24),
        const SizedBox(height: 9),
        Text(
            parcels.isEmpty
                ? 'No parcels assigned to you yet.'
                : '${parcels.length} parcel${parcels.length == 1 ? '' : 's'} under '
                    'your watch today.',
            style: AppText.serif(size: 31, height: 1.16)),
        const SizedBox(height: 16),
        Row(
          children: parcels
              .map((p) => Expanded(
                    child: Container(
                      margin: EdgeInsets.only(right: p == parcels.last ? 0 : 16),
                      padding: const EdgeInsets.only(top: 12),
                      decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.ink))),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(p.name, style: AppText.serif(size: 18, height: 1.1)),
                          const SizedBox(height: 5),
                          Kicker(p.crop ?? 'No crop recorded', size: 9, track: .14),
                        ],
                      ),
                    ),
                  ))
              .toList(),
        ),
        const _WeatherBanner(),
        const SizedBox(height: 24),
        _KpiGrid(app: app),
        // Signed in with nothing raised by an agent: no card, rather than the
        // sample's invented investigation on someone else's parcel.
        if (!live || autoTask != null) ...[
        const SizedBox(height: 24),
        Container(
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(color: AppColors.forest, borderRadius: context.corners.br),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                  live
                      ? 'AUTO-ASSIGNED · ${autoTask!.priority.label.toUpperCase()}'
                      : 'AUTO-ASSIGNED · HIGH',
                  style: AppText.kicker(color: AppColors.brass, size: 8.5, letterSpacing: .24)),
              const SizedBox(height: 12),
              Text(
                live
                    ? '${autoTask!.title} — ${autoTask.parcel}. Raised by the '
                        '${autoModel!.source} agent; file photo proof when it is done.'
                    : 'An investigation task was created for the Green Acres SE zone — likely water stress. Reach the GPS pin and file photo proof today.',
                style: AppText.serif(size: 19, height: 1.44, color: AppColors.cream, style: FontStyle.italic),
              ),
              if (autoTask != null) ...[
                const SizedBox(height: 18),
                InkWell(
                  onTap: () => Navigator.of(context)
                      .push(MaterialPageRoute(builder: (_) => ManagerTaskDetailScreen(task: autoTask))),
                  child: Container(
                    padding: const EdgeInsets.only(bottom: 5),
                    decoration: BoxDecoration(
                      border: Border(bottom: BorderSide(color: AppColors.brass.withOpacity(.5))),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('Open task',
                            style: AppText.kicker(color: AppColors.brass, size: 9.5, letterSpacing: .2)),
                        const SizedBox(width: 9),
                        const Icon(Icons.arrow_forward, size: 14, color: AppColors.brass),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        ],
        const SizedBox(height: 28),
        const Kicker('Field tools', track: .24),
        const SizedBox(height: 14),
        Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
              color: AppColors.line, border: Border.all(color: AppColors.line), borderRadius: context.corners.br),
          child: Row(
            children: [
              _tool(context, 'Scan crop', Icons.center_focus_weak,
                  () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CropScanScreen()))),
              _tool(context, 'Log expense', Icons.receipt_long_outlined,
                  () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AddExpenseScreen())),
                  last: false),
              _tool(context, 'Irrigation', Icons.water_drop_outlined,
                  () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const IrrigationScreen())),
                  last: true),
            ],
          ),
        ),
      ],
    );
  }

  Widget _tool(BuildContext context, String label, IconData icon, VoidCallback onTap, {bool last = false}) {
    return Expanded(
      child: Container(
        color: AppColors.card,
        margin: EdgeInsets.only(right: last ? 0 : 1),
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 8),
            child: Column(
              children: [
                Icon(icon, size: 20, color: AppColors.forest),
                const SizedBox(height: 11),
                Text(label.toUpperCase(),
                    textAlign: TextAlign.center,
                    style: AppText.kicker(color: AppColors.moss, size: 8.5, letterSpacing: .14)),
              ],
            ),
          ),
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

    final kpis = [
      tasks == null
          ? ('Open tasks', '${app.mgrTasks.length}', '2 overdue', Icons.fact_check_outlined)
          : ('Open tasks', '$openTasks', '$overdue overdue', Icons.fact_check_outlined),
      ('Workers present', '${app.mgrActiveWorkers}', 'of ${app.workers.length} rostered', Icons.groups_outlined),
      !app.isAuthenticated
          ? ('Field alerts', '2', '1 investigation', Icons.warning_amber_outlined)
          : ('Field alerts', '${openRisks.length}',
              '${openRisks.where((r) => r.taskId != null).length} with a task', Icons.warning_amber_outlined),
      summary == null
          ? (app.isAuthenticated
              ? ('Budget left', '—', 'No budget loaded', Icons.payments_outlined)
              : ('Budget left', '38%', 'of PKR 1.26M', Icons.payments_outlined))
          : summary.allocatedPkr <= 0
              ? ('Budget left', '—', 'No budget set', Icons.payments_outlined)
              : ('Budget left',
                  '${(summary.remainingPkr / summary.allocatedPkr * 100).round()}%',
                  'of ${_pkr(summary.allocatedPkr)}', Icons.payments_outlined),
    ];
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
          color: AppColors.line, border: Border.all(color: AppColors.line), borderRadius: context.corners.br),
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
                    SizedBox(
                      width: 76,
                      child: Text(k.$1.toUpperCase(),
                          style: AppText.sans(
                              size: 8.5,
                              color: AppColors.faint,
                              weight: FontWeight.w600,
                              height: 1.6,
                              letterSpacing: 8.5 * .16)),
                    ),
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
    final open = alerts
        .where((a) => !a.isAcknowledged && !app.dismissedWeatherBanners.contains(a.id))
        .toList()
      ..sort((a, b) {
        final bySeverity = (_rank[a.severity] ?? 3).compareTo(_rank[b.severity] ?? 3);
        return bySeverity != 0 ? bySeverity : a.forecastDate.compareTo(b.forecastDate);
      });
    if (open.isEmpty) return const SizedBox.shrink();
    final alert = open.first;

    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: InkWell(
        borderRadius: context.corners.br,
        onTap: () => Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => WeatherScreen(parcelId: alert.parcelId))),
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
          decoration: BoxDecoration(
            color: const Color(0xFFF6E9E4),
            border: Border.all(color: const Color(0xFFE4CFC8)),
            borderRadius: context.corners.br,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(top: 2),
                child: Icon(Icons.thunderstorm_outlined, size: 18, color: AppColors.clay),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      [
                        if (alert.parcelName != null) alert.parcelName!,
                        alert.forecastDate,
                        if (open.length > 1) '+${open.length - 1} more',
                      ].join(' · ').toUpperCase(),
                      style: AppText.kicker(color: AppColors.clay, size: 9, letterSpacing: .14),
                    ),
                    const SizedBox(height: 4),
                    Text(alert.headline,
                        style: AppText.sans(
                            size: 13,
                            color: const Color(0xFF7A4A40),
                            weight: FontWeight.w600,
                            height: 1.35)),
                    if (alert.recommendations.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(alert.recommendations.first,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.sans(
                              size: 11.5,
                              color: const Color(0xFF7A4A40),
                              weight: FontWeight.w400,
                              height: 1.4)),
                    ],
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Hide for now',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.close, size: 16, color: AppColors.clay),
                onPressed: () => app.dismissWeatherBanner(alert.id),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
