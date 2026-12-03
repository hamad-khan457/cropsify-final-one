import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';
import '../data/api/app_exception.dart';
import '../data/models/farm_models.dart';
import '../data/models/manager_model.dart';
import '../data/models/parcel_model.dart';
import '../data/models/satellite_model.dart';
import '../data/models/scan_treatment_model.dart';
import '../data/sample_data.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/satellite_field_map.dart';
import '../widgets/user_avatar.dart';
import 'add_parcel_screen.dart';
import 'crop_plan_screen.dart';
import 'health_map_screen.dart';
import 'manager_performance_screen.dart';
import 'managers_screen.dart';
import 'parcel_manager_screen.dart';
import 'satellite_fullscreen_screen.dart';
import 'scan_history_screen.dart';
import 'seasonal_calendar_screen.dart';
import 'weather_screen.dart';

/// One parcel, in detail.
///
/// The overview and map came from the parcel row and were real. The other two
/// tabs were not: history rendered the same `SampleData.parcelHistory` for every
/// parcel, and the manager section looked the manager up in a sample map and fell
/// back to **`SampleData.managers.first`** when it found nothing — so a landowner
/// could be shown a stranger as the manager of their own land, and tap through to
/// that person's scorecard.
///
/// Both now come from the server: `GET /parcels/:id` carries `crop_history`, and
/// `GET /managers/assignments?parcelId=` is who is actually on it.
///
/// The Details tab is where a parcel registered wrongly is put right: the
/// boundary redrawn (the server measures the area again), the soil, pH, NPK and
/// irrigation corrected, and an accepted crop swapped for another — the last
/// only until sowing or irrigation starts, which the server decides.
class ParcelDetailScreen extends StatefulWidget {
  final Parcel parcel;
  const ParcelDetailScreen({super.key, required this.parcel});
  @override
  State<ParcelDetailScreen> createState() => _ParcelDetailScreenState();
}

class _ParcelDetailScreenState extends State<ParcelDetailScreen> {
  String tab = 'overview';

  /// The full row, fetched because the list row carries no crop history.
  ParcelModel? detail;
  List<ManagerModel>? managers;
  String? _loadError;

  /// This parcel's seasonal plans, newest first. Null until loaded — and for a
  /// sample parcel, whose "plan" is decided by the sample schedule instead.
  List<SeasonalPlan>? _plans;

  /// The plan holding the parcel: running, or waiting for a manager.
  SeasonalPlan? get _livePlan => _plans?.where((p) => p.isLive).firstOrNull;

  bool _replanning = false;

  /// The next-crop suggestion made when the last season ended (FR2.14), if the
  /// landowner has not answered it yet.
  ({String id, List<String> crops})? _suggestion;

  /// The parcel as last fetched, so a correction shows in the header and the
  /// overview as soon as it is saved.
  Parcel get _parcel => detail?.toParcel() ?? widget.parcel;

  /// The latest satellite pass, for the overview banner. Loaded on its own: a
  /// Free-plan parcel (satellite is Pro) or a failed call must not take the rest
  /// of the screen down — the banner then just says there is no map.
  SatelliteHealth? _satellite;
  bool _satelliteTried = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final app = context.read<AppState>();
    if (!app.isAuthenticated) return;
    _loadSatellite(app);
    _loadSuggestion(app);
    try {
      final results = await Future.wait([
        app.parcelDetail(widget.parcel.id),
        app.managersOnParcel(widget.parcel.id),
        app.plans(parcelId: widget.parcel.id),
      ]);
      if (!mounted) return;
      setState(() {
        detail = results[0] as ParcelModel;
        managers = results[1] as List<ManagerModel>;
        _plans = results[2] as List<SeasonalPlan>;
      });
    } on AppException catch (e) {
      if (mounted) setState(() => _loadError = e.message);
    }
  }

  Future<void> _loadSuggestion(AppState app) async {
    try {
      final s = await app.openCropSuggestion(widget.parcel.id);
      if (mounted) setState(() => _suggestion = s);
    } on AppException {
      // The card then offers a fresh recommendation, which is still right.
    }
  }

  Future<void> _loadSatellite(AppState app) async {
    try {
      final h = await app.satelliteHealth(widget.parcel.id);
      if (mounted) setState(() { _satellite = h; _satelliteTried = true; });
    } on AppException {
      if (mounted) setState(() => _satelliteTried = true);
    }
  }

  List<LatLng> get _boundary {
    final d = detail;
    if (d != null && d.coordinates.isNotEmpty) return d.coordinates;
    return context.read<AppState>().myParcels?.where((p) => p.id == widget.parcel.id).firstOrNull?.coordinates
        ?? const [];
  }

  void _openFullscreen(SatelliteHealth h, SatelliteScene scene) => Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => SatelliteFullscreenScreen(
            parcelName: widget.parcel.name,
            health: h,
            scene: scene,
            boundary: _boundary,
          ),
        ),
      );

  void _openHealth() => Navigator.of(context)
      .push(MaterialPageRoute(builder: (_) => HealthMapScreen(parcelId: widget.parcel.id)));

  @override
  Widget build(BuildContext context) {
    final p = _parcel;
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 4, 22, 14),
              child: Row(
                children: [
                  BackSquareButton(onTap: () => Navigator.of(context).maybePop()),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(p.name, style: AppText.serif(size: 23, height: 1.1)),
                        const SizedBox(height: 4),
                        Kicker('${p.loc} — ${p.acres} acres', track: .16),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            // The active tab's 1.5px rule sits *over* the strip's hairline
            // (`margin-bottom:-1px`), so the hairline is painted behind it. The
            // strip scrolls sideways, as `overflow-x:auto` in the mock.
            Stack(
              children: [
                const Positioned(bottom: 0, left: 0, right: 0, child: ThinDivider()),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 22),
                  child: Row(
                    children: [
                      _tab('overview', 'Overview'),
                      const SizedBox(width: 24),
                      _tab('managers', 'Manager'),
                      const SizedBox(width: 24),
                      _tab('health', 'Health'),
                      const SizedBox(width: 24),
                      _tab('details', 'Details'),
                    ],
                  ),
                ),
              ],
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(22),
                children: [
                  if (tab == 'overview') ..._overview(p),
                  if (tab == 'managers') ..._managers(),
                  if (tab == 'health') ..._health(p),
                  if (tab == 'details') ..._details(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The latest pass's NDVI over the satellite photo; a tap opens it full
  /// screen. Without a pass it keeps the hatched placeholder and says why, and a
  /// tap goes to the crop-health map, which explains in full.
  Widget _satelliteBanner() {
    final h = _satellite;
    final scene = h?.scene;
    final hasMap = h != null && scene != null && scene.pixels.isNotEmpty;
    final String label;
    if (scene != null) {
      final age = h!.ageDays;
      label = 'Satellite NDVI — ${scene.acquiredOn}'
          '${age == null ? '' : age == 0 ? ' · today' : age == 1 ? ' · 1 day ago' : ' · $age days ago'}';
    } else {
      label = _satelliteTried ? 'Satellite — no map yet' : 'Satellite';
    }
    return Container(
      height: 190,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: satelliteBackdrop, borderRadius: context.corners.br),
      child: Stack(
        children: [
          Positioned.fill(
            child: hasMap
                ? SatelliteFieldMap(
                    scene: scene,
                    zones: h.zones,
                    health: h,
                    boundary: _boundary,
                    onTap: () => _openFullscreen(h, scene),
                  )
                : GestureDetector(
                    onTap: _openHealth,
                    child: const CustomPaint(painter: _SatelliteTexture()),
                  ),
          ),
          IgnorePointer(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Align(
                alignment: Alignment.bottomLeft,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    borderRadius: context.corners.brSmall,
                    color: hasMap ? AppColors.forest.withOpacity(.78) : null,
                    border: Border.all(color: _band.withOpacity(.4)),
                  ),
                  child: Text(label.toUpperCase(),
                      style: AppText.kicker(color: _band, size: 8.5, letterSpacing: .16)),
                ),
              ),
            ),
          ),
          if (hasMap)
            Positioned(
              top: 10,
              right: 10,
              child: IgnorePointer(
                child: Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(color: AppColors.forest.withOpacity(.78), borderRadius: context.corners.brSmall),
                  child: const Icon(Icons.open_in_full, size: 14, color: _band),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _tab(String id, String label) {
    final on = tab == id;
    return InkWell(
      onTap: () => setState(() => tab = id),
      child: Container(
        padding: const EdgeInsets.only(bottom: 12),
        decoration: BoxDecoration(
            border: Border(
                bottom: BorderSide(color: on ? AppColors.ink : Colors.transparent, width: 1.5))),
        child: Text(label.toUpperCase(),
            style: AppText.kicker(
                color: on ? AppColors.ink : AppColors.faint, size: 9.5, letterSpacing: .16)),
      ),
    );
  }

  List<Widget> _overview(Parcel p) {
    return [
      _satelliteBanner(),
      const SizedBox(height: 18),
      Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(color: AppColors.line, borderRadius: context.corners.br),
        padding: const EdgeInsets.all(1),
        child: Column(
          children: [
            IntrinsicHeight(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Expanded(child: _statBox('Crop', p.crop)),
                const SizedBox(width: 1),
                Expanded(child: _statBox('Soil', p.soil)),
              ]),
            ),
            const SizedBox(height: 1),
            IntrinsicHeight(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Expanded(child: _statBox('NDVI', p.ndvi.toStringAsFixed(2), color: p.ndviColor)),
                const SizedBox(width: 1),
                Expanded(child: _statBox('Irrigation', ParcelModel.irrigationLabel(detail?.irrigation))),
              ]),
            ),
          ],
        ),
      ),
      const SizedBox(height: 18),
      PrimaryButton(
          label: 'Open crop-health map', height: 52, fontSize: 10, track: .22, onTap: _openHealth),
      const SizedBox(height: 10),
      // This parcel's weather, not whichever one the weather screen showed last.
      OutlineActionButton(
        label: 'Weather & spray windows',
        icon: Icons.wb_sunny_outlined,
        height: 48,
        fontSize: 10,
        color: AppColors.forest,
        borderColor: AppColors.hair,
        onTap: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => WeatherScreen(parcelId: widget.parcel.id))),
      ),
      // Signed in, "active" means an accepted plan on the server — not that the
      // crop's name happens to match one of the sample schedules.
      if (_plans != null ? _livePlan != null
          : !context.read<AppState>().isAuthenticated && SampleData.cropSchedules.containsKey(p.crop))
        _CropPlanActiveRow(
          crop: _livePlan?.cropName ?? p.crop,
          waiting: _livePlan?.status == 'awaiting_manager',
          onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => SeasonalCalendarScreen(crop: p.crop, parcel: p))),
        )
      else
        _NoCropPlanCard(
          onTap: _openCropPlan,
          suggestedCrops: _suggestion?.crops,
          onReviewSuggestion: _suggestion == null
              ? null
              : () => Navigator.of(context)
                  .push(MaterialPageRoute(
                      builder: (_) => CropPlanScreen(parcel: _parcel, recommendationId: _suggestion!.id)))
                  .then((_) => _load()),
        ),
    ];
  }

  void _openCropPlan() => Navigator.of(context)
      .push(MaterialPageRoute(builder: (_) => CropPlanScreen(parcel: _parcel)))
      .then((_) => _load());

  Widget _statBox(String label, String value, {Color color = AppColors.ink}) {
    return Container(
      color: AppColors.card,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Kicker(label, size: 8.5, track: .16),
          const SizedBox(height: 6),
          Text(value, style: AppText.serif(size: 22, color: color)),
        ],
      ),
    );
  }

  List<Widget> _health(Parcel p) {
    return [
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 30, horizontal: 10),
        child: Column(
          children: [
            const Icon(Icons.show_chart, size: 34, color: AppColors.brass),
            const SizedBox(height: 14),
            Text('Vegetation trend, 30 days', style: AppText.serif(size: 22)),
            const SizedBox(height: 8),
            Text(
                'Open the crop-health map for the full satellite overlay and flagged anomaly zones.',
                textAlign: TextAlign.center,
                style: AppText.sans(
                    size: 12, color: AppColors.muted, weight: FontWeight.w400, height: 1.55)),
            const SizedBox(height: 18),
            // `padding:13px 20px` on an intrinsic-width button — not a
            // full-width action bar.
            OutlinedButton(
              onPressed: _openHealth,
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: AppColors.hair),
                shape: context.corners.border,
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text('OPEN HEALTH MAP',
                  style: AppText.kicker(color: AppColors.forest, size: 9.5, letterSpacing: .2)),
            ),
          ],
        ),
      ),
    ];
  }

  // ── Details: correct what was registered ────────────────────────────────────

  List<Widget> _details() {
    final app = context.read<AppState>();
    if (!app.isAuthenticated) {
      // Before sign-in there is nothing to fetch; the sample rows are the only
      // thing to show and they are labelled as such.
      return [
        _note("Sample history - sign in to see and correct this parcel's own record."),
        ...SampleData.parcelHistory.map((h) => _historyRow(h.t, h.d)),
      ];
    }
    if (_loadError != null) return [_note(_loadError!)];
    final d = detail;
    if (d == null) return [_note("Loading this parcel's details...")];

    String orDash(String? v) => v == null || v.trim().isEmpty ? '—' : v.trim();
    String fmt(double? v) => v == null ? '—' : (v == v.roundToDouble() ? v.toStringAsFixed(0) : '$v');
    final npk = d.nitrogen == null || d.phosphorus == null || d.potassium == null
        ? '—'
        : [d.nitrogen, d.phosphorus, d.potassium].map(fmt).join('-');
    final acres = d.areaAcres;

    return [
      const SectionHeaderRow(title: 'Boundary', titleSize: 20),
      const SizedBox(height: 14),
      if (d.coordinates.length >= 3) ...[
        _BoundaryPreview(boundary: d.coordinates, onTap: () => _edit(ParcelEditSection.boundary)),
        const SizedBox(height: 6),
      ],
      _detailRow('Measured area',
          acres == null ? 'Not drawn' : '${acres.toStringAsFixed(acres < 10 ? 2 : 1)} acres'),
      _detailRow('Boundary', d.coordinates.isEmpty ? 'Not drawn' : '${d.coordinates.length} GPS points'),
      const SizedBox(height: 14),
      OutlineActionButton(
        label: d.coordinates.isEmpty ? 'Draw boundary' : 'Edit boundary',
        icon: Icons.edit_location_alt_outlined,
        height: 46,
        fontSize: 10,
        color: AppColors.forest,
        onTap: () => _edit(ParcelEditSection.boundary),
      ),
      if (_livePlan != null) ...[
        const SizedBox(height: 8),
        _hint('The area is measured again from the new boundary. The current crop plan '
            'keeps the acreage it was made for.'),
      ],
      const SizedBox(height: 30),
      const SectionHeaderRow(title: 'Land & soil', titleSize: 20),
      _detailRow('Name', d.name),
      _detailRow('Location', orDash(d.location)),
      _detailRow('Soil', ParcelModel.soilLabel(d.soilType)),
      _detailRow('Soil pH', fmt(d.phLevel)),
      _detailRow('NPK kg/ac', npk),
      _detailRow('Irrigation', ParcelModel.irrigationLabel(d.irrigation)),
      const SizedBox(height: 14),
      OutlineActionButton(
        label: 'Edit details',
        icon: Icons.edit_outlined,
        height: 46,
        fontSize: 10,
        color: AppColors.forest,
        onTap: () => _edit(ParcelEditSection.details),
      ),
      const SizedBox(height: 30),
      const SectionHeaderRow(title: 'Crop plan', titleSize: 20),
      const SizedBox(height: 4),
      ..._cropPlanSection(),
      const SizedBox(height: 30),
      const SectionHeaderRow(title: 'Cultivation history', titleSize: 20),
      ..._history(d),
      const SizedBox(height: 30),
      _DiseaseRecordSection(parcelId: widget.parcel.id, parcelName: widget.parcel.name),
    ];
  }

  Future<void> _edit(ParcelEditSection section) async {
    final d = detail;
    if (d == null) return;
    final saved = await Navigator.of(context).push<ParcelModel>(MaterialPageRoute(
        builder: (_) => AddParcelScreen(editing: d, section: section)));
    // The PATCH answer carries no crop history, so fetch the parcel in full.
    if (saved != null) await _load();
  }

  /// What can be done about the crop: choose one, or change the one chosen —
  /// only while nothing has been sown or irrigated.
  List<Widget> _cropPlanSection() {
    final plans = _plans;
    if (plans == null) return [_note('Loading...')];
    final plan = _livePlan;
    if (plan == null) {
      return [
        _note('No crop plan on this parcel. Get an AI recommendation made from its '
            'current soil, location and this season\'s prices.'),
        PrimaryButton(
            label: 'Get AI crop plan', height: 48, fontSize: 10, track: .22, onTap: _openCropPlan),
      ];
    }
    return [
      _detailRow('Crop', plan.cropName),
      _detailRow('Status', plan.status == 'awaiting_manager' ? 'Waiting for a manager' : 'Active'),
      _detailRow('Sowing', plan.sowingDate),
      _detailRow('Harvest', plan.harvestDate),
      const SizedBox(height: 14),
      if (plan.seasonStarted)
        _hint('Sowing or irrigation has started, so the crop can no longer be changed. '
            'Close the season from its calendar when it is finished or given up.')
      else ...[
        OutlineActionButton(
          label: _replanning ? 'Withdrawing...' : 'Change crop plan',
          icon: Icons.autorenew,
          height: 46,
          fontSize: 10,
          color: AppColors.clay,
          onTap: _replanning ? null : () => _changeCrop(plan),
        ),
        const SizedBox(height: 8),
        _hint('Nothing has been sown or irrigated yet, so you can still choose another '
            'crop. A new AI plan is made from the parcel as it is now.'),
      ],
    ];
  }

  Future<void> _changeCrop(SeasonalPlan plan) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Change the ${plan.cropName} plan?'),
        content: const Text('The plan is withdrawn and any tasks it gave your manager are '
            'cancelled — they are told. Then you choose a new crop from a fresh AI '
            'recommendation for this parcel.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep it')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Change crop')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _replanning = true);
    try {
      final cancelled = await context.read<AppState>().replanPlan(plan.id);
      if (!mounted) return;
      showToast(
          context,
          '${plan.cropName} plan withdrawn'
          '${cancelled > 0 ? ' — $cancelled task${cancelled == 1 ? '' : 's'} cancelled' : ''}');
      await _load();
      if (mounted) _openCropPlan();
    } on AppException catch (e) {
      // A 409 here means the manager started sowing since this screen loaded.
      if (!mounted) return;
      showToast(context, e.errorFor('plan') ?? e.message);
      await _load();
    } finally {
      if (mounted) setState(() => _replanning = false);
    }
  }

  Widget _detailRow(String label, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 13),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Kicker(label, size: 9.5, track: .16),
          const SizedBox(width: 16),
          Flexible(
            child: Text(value,
                textAlign: TextAlign.right,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: AppText.serif(size: 16)),
          ),
        ],
      ),
    );
  }

  Widget _hint(String text) => Text(text,
      style: AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400, height: 1.55));

  List<Widget> _history(ParcelModel d) {

    final seasons = d.cropHistory;
    if (seasons.isEmpty) {
      return [
        _note('No past seasons recorded for this parcel yet. Cultivation history '
            'is what the crop recommendation reads for rotation, so it is worth '
            'adding.'),
      ];
    }
    return seasons
        .map((h) => _historyRow(
              '${h.cropName} - ${h.yieldLabel}',
              [h.label, if (h.notes != null && h.notes!.isNotEmpty) h.notes!].join(' - '),
            ))
        .toList();
  }

  Widget _note(String text) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 22),
        child: Text(text,
            style: AppText.sans(
                size: 12.5, color: AppColors.muted, weight: FontWeight.w400, height: 1.6)),
      );

  Widget _historyRow(String title, String detailLine) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 15, horizontal: 2),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Container(
                width: 7,
                height: 7,
                decoration: const BoxDecoration(shape: BoxShape.circle, color: AppColors.brass)),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: AppText.sans(size: 13, weight: FontWeight.w600)),
                const SizedBox(height: 3),
                Kicker(detailLine, size: 10.5, track: .1),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _managers() {
    final app = context.watch<AppState>();

    // Recent work on this parcel, from the tasks the app already holds. Real, and
    // more use than a fixed list of sentences: it is what actually happened.
    final activity = app.tasks.where((t) => t.parcel == widget.parcel.name).take(6).toList();

    return [
      const Kicker('Managers on this parcel', size: 9, track: .2),
      const SizedBox(height: 10),
      if (!app.isAuthenticated)
        _note('Sign in to see who manages this parcel.')
      else if (_loadError != null)
        _note(_loadError!)
      else if (managers == null)
        _note('Loading...')
      else if (managers!.isEmpty) ...[
        _note('Nobody is assigned to this parcel yet - an absent landowner with no '
            'manager has nobody to act on a task.'),
        // The directory of every manager; a profile's Assign button hands this
        // parcel over. Reloaded on return, so a hire shows here at once.
        PrimaryButton(
          label: 'Hire a manager',
          height: 48,
          fontSize: 10,
          track: .22,
          onTap: () => Navigator.of(context)
              .push(MaterialPageRoute(builder: (_) => const ManagersScreen()))
              .then((_) => _load()),
        ),
      ] else
        for (final mgr in managers!)
          InkWell(
            // An assignment row: open the manager as they are on this parcel —
            // salary, payments, tasks, reviews, removal. The scorecard is one tap on.
            onTap: () => Navigator.of(context)
                .push(MaterialPageRoute(
                    builder: (_) => mgr.assignmentId == null
                        ? ManagerPerformanceScreen(manager: mgr)
                        : ParcelManagerScreen(
                            manager: mgr,
                            assignmentId: mgr.assignmentId!,
                            parcelId: widget.parcel.id,
                            parcelName: widget.parcel.name,
                          )))
                .then((_) => _load()),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 2),
              decoration:
                  const BoxDecoration(border: Border(top: BorderSide(color: AppColors.ink))),
              child: Row(
                children: [
                  UserAvatar(
                      photoId: mgr.photoId, initials: mgr.initials, size: 46, initialsSize: 14),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(mgr.fullName, style: AppText.serif(size: 19, height: 1.1)),
                        const SizedBox(height: 3),
                        Text(
                          [
                            // The one setting a landowner chooses; levels are not shown.
                            mgr.maxExpenseAmount == null
                                ? 'no spending limit'
                                : 'limit PKR ${mgr.maxExpenseAmount!.toStringAsFixed(0)}',
                            mgr.avgRating == null
                                ? 'unrated'
                                : 'rating ${mgr.avgRating!.toStringAsFixed(1)}',
                          ].join(' - ').toUpperCase(),
                          style: AppText.kicker(size: 9, letterSpacing: .12),
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right, size: 14, color: Color(0xFFC3CBC4)),
                ],
              ),
            ),
          ),
      const SizedBox(height: 22),
      const SectionHeaderRow(title: 'Recent tasks on this field', titleSize: 20),
      const SizedBox(height: 4),
      if (activity.isEmpty) _note('No tasks on this parcel yet.'),
      ...activity.map((a) => Container(
            padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 2),
            decoration:
                const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Container(
                    width: 7,
                    height: 7,
                    decoration: const BoxDecoration(shape: BoxShape.circle, color: AppColors.brass),
                  ),
                ),
                const SizedBox(width: 13),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(a.title, style: AppText.sans(size: 13, weight: FontWeight.w600)),
                      const SizedBox(height: 3),
                      Kicker(
                        [
                          a.status.label,
                          if (a.due.isNotEmpty) 'due ${a.due}',
                          if (a.mgr.isNotEmpty) a.mgr,
                        ].join(' - '),
                        size: 9,
                        track: .1,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          )),
    ];
  }
}

/// Overview affordance shown when the parcel's crop already has a seasonal
/// schedule — links straight to that crop's calendar.
class _CropPlanActiveRow extends StatelessWidget {
  final String crop;
  final VoidCallback onTap;

  /// Saved, but not started: nobody manages the parcel yet.
  final bool waiting;
  const _CropPlanActiveRow({required this.crop, required this.onTap, this.waiting = false});
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
          decoration: BoxDecoration(
              border: Border.all(color: AppColors.hair), borderRadius: context.corners.br),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Kicker(waiting ? 'Crop plan waiting for a manager' : 'Crop plan active',
                        color: waiting ? AppColors.amber : AppColors.brass, size: 8.5, track: .18),
                    const SizedBox(height: 3),
                    Text('View $crop calendar', style: AppText.serif(size: 18)),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              const Icon(Icons.chevron_right, size: 15, color: Color(0xFFC3CBC4)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Overview empty state for a parcel whose crop has no seasonal plan.
class _NoCropPlanCard extends StatelessWidget {
  final VoidCallback onTap;

  /// The crops suggested when the last season ended, with the way to review
  /// them. Without them the card offers a fresh recommendation only.
  final List<String>? suggestedCrops;
  final VoidCallback? onReviewSuggestion;
  const _NoCropPlanCard({required this.onTap, this.suggestedCrops, this.onReviewSuggestion});

  @override
  Widget build(BuildContext context) {
    final crops = suggestedCrops ?? const <String>[];
    if (onReviewSuggestion != null) {
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: DashedBox(
          background: AppColors.card,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Kicker('Next crop suggested', color: AppColors.moss, size: 8.5, track: .18),
              const SizedBox(height: 6),
              Text(
                crops.isEmpty
                    ? 'The last season ended and Cropsify looked for the next crop, but none fits this '
                        "parcel's next sowing window. Open it to see why."
                    : 'The last season ended. Suggested next: ${crops.join(', ')} — ranked with the '
                        'rotation rules for what grew here and the day’s market prices. Nothing changes '
                        'until you accept one.',
                style: AppText.sans(size: 12.5, color: AppColors.muted, weight: FontWeight.w400, height: 1.55),
              ),
              const SizedBox(height: 12),
              PrimaryButton(
                label: 'Review suggestion',
                height: 48,
                fontSize: 10,
                track: .22,
                onTap: onReviewSuggestion,
              ),
              const SizedBox(height: 6),
              Center(
                child: TextButton(
                  onPressed: onTap,
                  child: Text('Get a fresh recommendation instead',
                      style: AppText.sans(size: 11.5, color: AppColors.forest, weight: FontWeight.w500)),
                ),
              ),
            ],
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: DashedBox(
        background: AppColors.card,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Kicker('No crop plan yet', color: AppColors.amber, size: 8.5, track: .18),
            const SizedBox(height: 6),
            Text(
              "This parcel has no seasonal plan. Get an AI recommendation matched to its soil and this season's prices.",
              style: AppText.sans(
                  size: 12.5, color: AppColors.muted, weight: FontWeight.w400, height: 1.55),
            ),
            const SizedBox(height: 12),
            PrimaryButton(
              label: 'Get AI crop plan',
              height: 48,
              fontSize: 10,
              track: .22,
              onTap: onTap,
            ),
          ],
        ),
      ),
    );
  }
}

/// The stored boundary over satellite imagery, so a wrong one is plain to see.
/// Not interactive; a tap opens the boundary editor.
class _BoundaryPreview extends StatelessWidget {
  final List<LatLng> boundary;
  final VoidCallback onTap;
  const _BoundaryPreview({required this.boundary, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 170,
      child: Stack(
        children: [
          Positioned.fill(
            child: FlutterMap(
              options: MapOptions(
                initialCameraFit: CameraFit.coordinates(
                    coordinates: boundary, padding: const EdgeInsets.all(24), maxZoom: 18),
                backgroundColor: satelliteBackdrop,
                interactionOptions: const InteractionOptions(flags: InteractiveFlag.none),
                onTap: (_, __) => onTap(),
              ),
              children: [
                TileLayer(
                  urlTemplate: satelliteImageryUrl,
                  userAgentPackageName: satelliteUserAgent,
                  maxNativeZoom: 17,
                  maxZoom: 19,
                ),
                PolygonLayer(polygons: [
                  Polygon(
                    points: boundary,
                    color: AppColors.brass.withOpacity(.28),
                    borderColor: AppColors.cream,
                    borderStrokeWidth: 1.8,
                  ),
                ]),
              ],
            ),
          ),
          Positioned(
            bottom: 6,
            right: 8,
            child: IgnorePointer(
              child: Text('Imagery © Esri',
                  style: AppText.sans(size: 8, color: const Color(0xCCEDE7D6), weight: FontWeight.w500)),
            ),
          ),
        ],
      ),
    );
  }
}

/// `#EDE7D6` — the band colour used for the satellite banner's label and rule.
const _band = Color(0xFFEDE7D6);

/// The banner's two crossed hatches:
/// `repeating-linear-gradient(50deg, rgba(233,225,205,.14) 0 1px, transparent 1px 22px)`
/// and `(-40deg, rgba(0,0,0,.14) 0 1px, transparent 1px 30px)`, the pair at
/// `opacity:.4`.
class _SatelliteTexture extends CustomPainter {
  const _SatelliteTexture();

  @override
  void paint(Canvas canvas, Size size) {
    _hatch(canvas, size, 50, 22, const Color(0xFFE9E1CD).withOpacity(.14 * .4));
    _hatch(canvas, size, -40, 30, Colors.black.withOpacity(.14 * .4));
  }

  void _hatch(Canvas canvas, Size size, double degrees, double step, Color colour) {
    final paint = Paint()
      ..color = colour
      ..strokeWidth = 1;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.translate(size.width / 2, size.height / 2);
    canvas.rotate(degrees * math.pi / 180);
    final reach = size.width + size.height;
    for (var d = -reach; d < reach; d += step) {
      canvas.drawLine(Offset(-reach, d), Offset(reach, d), paint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SatelliteTexture oldDelegate) => false;
}

/// The parcel's disease record (FR6.5, M6 FE-5/6): what keeps coming back and
/// how to prevent it, from `/scan/insights` and `/scan/prevention`, with a way
/// into the full scan and treatment history. Loads on its own so a slow or
/// failed answer never holds up the rest of the parcel.
class _DiseaseRecordSection extends StatefulWidget {
  final String parcelId;
  final String parcelName;
  const _DiseaseRecordSection({required this.parcelId, required this.parcelName});

  @override
  State<_DiseaseRecordSection> createState() => _DiseaseRecordSectionState();
}

class _DiseaseRecordSectionState extends State<_DiseaseRecordSection> {
  List<ScanInsight> _insights = const [];
  PreventionAdvice _advice = const PreventionAdvice();
  bool _loaded = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final app = context.read<AppState>();
    if (!app.isAuthenticated) {
      setState(() => _loaded = true);
      return;
    }
    try {
      final r = await Future.wait([
        app.scanInsights(parcelId: widget.parcelId),
        app.scanPrevention(parcelId: widget.parcelId),
      ]);
      if (!mounted) return;
      setState(() {
        _insights = r[0] as List<ScanInsight>;
        _advice = r[1] as PreventionAdvice;
        _loaded = true;
      });
    } on AppException catch (e) {
      if (mounted) setState(() { _error = e.message; _loaded = true; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final recurring = _insights.where((i) => i.recurring).toList();
    final muted = AppText.sans(size: 12.5, color: AppColors.muted, weight: FontWeight.w400, height: 1.6);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeaderRow(title: 'Disease record', titleSize: 20),
        const SizedBox(height: 10),
        if (!_loaded) Text('Loading...', style: muted),
        if (_error != null) Text(_error!, style: muted.copyWith(color: AppColors.clay)),
        if (_loaded && _error == null && _insights.isEmpty)
          Text('No confirmed disease on this parcel yet.', style: muted),
        for (final i in recurring)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(i.summary,
                style: AppText.sans(size: 12.5, color: AppColors.amber, weight: FontWeight.w600, height: 1.5)),
          ),
        if (!_advice.isEmpty) ...[
          const SizedBox(height: 8),
          PreventionSection(advice: _advice),
        ],
        const SizedBox(height: 14),
        OutlineActionButton(
          label: 'Scans & treatments',
          icon: Icons.history,
          height: 46,
          fontSize: 10,
          color: AppColors.forest,
          onTap: () async {
            await Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => ScanHistoryScreen(parcelId: widget.parcelId, parcelName: widget.parcelName)));
            if (mounted) _load();
          },
        ),
      ],
    );
  }
}
