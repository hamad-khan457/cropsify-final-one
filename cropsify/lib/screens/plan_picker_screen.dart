import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/farm_models.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'crop_plan_screen.dart';

/// Parcels with no seasonal plan yet — the entry point into the crop
/// recommendation flow.
///
/// "Unplanned" used to mean "this parcel's crop is missing from a hardcoded map
/// of sample schedules", which had nothing to do with whether a plan existed. It
/// now means what it says: no **active** row in `seasonal_plans`, read from
/// `GET /plans?status=active` in one request rather than one per parcel.
class PlanPickerScreen extends StatefulWidget {
  const PlanPickerScreen({super.key});

  @override
  State<PlanPickerScreen> createState() => _PlanPickerScreenState();
}

class _PlanPickerScreenState extends State<PlanPickerScreen> {
  List<SeasonalPlan>? plans;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final app = context.read<AppState>();
    if (!app.isAuthenticated) return;
    try {
      final list = await app.plans(status: 'active');
      if (mounted) setState(() => plans = list);
    } on AppException catch (e) {
      // Without the plan list there is no way to tell planned from unplanned, so
      // listing every parcel as "no plan yet" would be a guess. Say so instead.
      if (mounted) setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final plannedParcelIds =
        (plans ?? const <SeasonalPlan>[]).map((p) => p.parcelId).toSet();
    final unplanned = app.parcels
        .where((p) => !plannedParcelIds.contains(p.id))
        .toList();
    final ready = plans != null || !app.isAuthenticated;

    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            const SubScreenHeader(title: 'AI crop plan'),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                children: [
                  Text('Parcels without a seasonal plan. Choose one to see AI crop recommendations.',
                      style: AppText.sans(size: 13, color: AppColors.body, weight: FontWeight.w400, height: 1.6)),
                  const SizedBox(height: 8),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 10),
                      child: Text(
                        'Could not check which parcels already have a plan. '
                        '$_error',
                        textAlign: TextAlign.center,
                        style: AppText.sans(
                            size: 12.5, color: AppColors.amber,
                            weight: FontWeight.w400, height: 1.6),
                      ),
                    )
                  else if (!ready)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 56),
                      child: Center(
                        child: Text('Checking your parcels...',
                            style: AppText.sans(
                                size: 12.5, color: AppColors.faint, weight: FontWeight.w400)),
                      ),
                    )
                  else if (unplanned.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 56, horizontal: 10),
                      child: Column(
                        children: [
                          Text('All parcels have a plan', style: AppText.serif(size: 22, color: AppColors.muted)),
                          const SizedBox(height: 6),
                          Text('Every parcel already has a seasonal crop plan.',
                              textAlign: TextAlign.center,
                              style: AppText.sans(size: 12, color: const Color(0xFFA7ADA2), weight: FontWeight.w400)),
                        ],
                      ),
                    ),
                  if (_error == null && ready)
                    ...unplanned.map((p) => _UnplannedParcelCard(parcel: p)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _UnplannedParcelCard extends StatelessWidget {
  final Parcel parcel;
  const _UnplannedParcelCard({required this.parcel});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => CropPlanScreen(parcel: parcel))),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 2),
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.ink))),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(parcel.name, style: AppText.serif(size: 23, height: 1.2)),
                      const SizedBox(height: 6),
                      Kicker('${parcel.loc} — ${parcel.soil}', size: 10.5, track: .14),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text('${parcel.acres}', style: AppText.serif(size: 24, color: AppColors.forest, height: 1)),
                    const SizedBox(height: 4),
                    Text('ACRES',
                        style: AppText.kicker(color: const Color(0xFFA7ADA2), size: 8, letterSpacing: .16)),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('NO PLAN YET', style: AppText.kicker(color: AppColors.amber, size: 8.5, letterSpacing: .16)),
                const SizedBox(width: 8),
                Container(width: 14, height: 1, color: AppColors.line2),
                const SizedBox(width: 8),
                Text('RECOMMEND CROPS ›',
                    style: AppText.kicker(color: AppColors.brass, size: 8.5, letterSpacing: .16)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
