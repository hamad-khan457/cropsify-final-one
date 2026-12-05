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
import '../data/models/scan_result_model.dart';
import '../data/models/scan_treatment_model.dart';
import '../data/sample_data.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import '../widgets/agent_panel.dart';
import '../widgets/common.dart' show showToast;
import '../widgets/manager_ui.dart';
import '../widgets/satellite_field_map.dart';
import '../widgets/user_avatar.dart';
import 'add_parcel_screen.dart';
import 'crop_plan_screen.dart';
import 'health_map_screen.dart';
import 'satellite_fullscreen_screen.dart';
import 'parcel_issues_screen.dart';
import 'scan_history_screen.dart';
import 'seasonal_calendar_screen.dart';
import 'task_report_screen.dart';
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
/// the Manager tab is who manages it (`GET /managers/assignments?parcelId=`),
/// photo and name, above the field's task report (`GET /tasks/reports?parcelId=`).
/// The Health tab draws the satellite NDVI / NDMI map in place, not a link to it.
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

  /// Who manages the parcel, for the photo and name above the Manager tab's report.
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
        app.plans(parcelId: widget.parcel.id),
        app.managersOnParcel(widget.parcel.id),
      ]);
      if (!mounted) return;
      setState(() {
        detail = results[0] as ParcelModel;
        _plans = results[1] as List<SeasonalPlan>;
        managers = results[2] as List<ManagerModel>;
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

  static const _tabs = [
    ('overview', 'Overview', Icons.dashboard_outlined),
    ('managers', 'Manager', Icons.badge_outlined),
    ('health', 'Health', Icons.satellite_alt_outlined),
    ('details', 'Details', Icons.tune_rounded),
  ];

  @override
  Widget build(BuildContext context) {
    final p = _parcel;
    return Scaffold(
      backgroundColor: MColors.page,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(MShape.gutter, 8, MShape.gutter, 8),
              child: Row(
                children: [
                  MIconButton(
                    icon: Icons.arrow_back_rounded,
                    tooltip: 'Back',
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: MText.pageTitle()),
                        MMeta(Icons.place_outlined, '${p.loc} · ${p.acres} acres'),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  const MIconBadge(Icons.layers_rounded, size: 40),
                ],
              ),
            ),
            // The four sections as chips; the strip scrolls on a narrow phone.
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(MShape.gutter, 4, MShape.gutter, 8),
              child: Row(
                children: [
                  for (final t in _tabs) ...[
                    MChoiceChip(
                      label: t.$2,
                      icon: t.$3,
                      selected: tab == t.$1,
                      onTap: () => setState(() => tab = t.$1),
                    ),
                    const SizedBox(width: 8),
                  ],
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: mPagePadding,
                children: [
                  if (tab == 'overview') ..._overview(p),
                  if (tab == 'managers') ..._managers(),
                  if (tab == 'health') ..._health(),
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
      label = 'Satellite NDVI · ${scene.acquiredOn}'
          '${age == null ? '' : age == 0 ? ' · today' : age == 1 ? ' · 1 day ago' : ' · $age days ago'}';
    } else {
      label = _satelliteTried ? 'Satellite — no map yet' : 'Satellite';
    }
    return Container(
      height: 190,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: satelliteBackdrop,
        borderRadius: MShape.r(MShape.card),
        boxShadow: MShape.navShadow,
      ),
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
          Positioned(
            left: 10,
            bottom: 10,
            right: 60,
            child: IgnorePointer(
              child: Align(
                alignment: Alignment.bottomLeft,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(color: const Color(0xB314241A), borderRadius: MShape.r(999)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.satellite_alt_rounded, size: 14, color: Colors.white),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MText.pill(color: Colors.white, weight: FontWeight.w500)),
                    ),
                  ]),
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
                  width: 34,
                  height: 34,
                  decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                  child: const Icon(Icons.open_in_full_rounded, size: 16, color: MColors.forest),
                ),
              ),
            ),
        ],
      ),
    );
  }

  List<Widget> _overview(Parcel p) {
    return [
      _satelliteBanner(),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _statBox(Icons.eco_rounded, 'Crop', p.crop),
        const SizedBox(width: 10),
        _statBox(Icons.grass_rounded, 'Soil', p.soil),
      ]),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _statBox(Icons.monitor_heart_outlined, 'NDVI', p.ndvi.toStringAsFixed(2)),
        const SizedBox(width: 10),
        _statBox(Icons.water_drop_outlined, 'Irrigation', ParcelModel.irrigationLabel(detail?.irrigation)),
      ]),
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        MPrimaryButton(label: 'Open crop-health map', icon: Icons.satellite_alt_rounded, onTap: _openHealth),
        const SizedBox(height: 10),
        // This parcel's weather, not whichever one the weather screen showed last.
        MSecondaryButton(
          label: 'Weather & spray windows',
          icon: Icons.wb_sunny_outlined,
          color: MColors.forest,
          onTap: () => Navigator.of(context)
              .push(MaterialPageRoute(builder: (_) => WeatherScreen(parcelId: widget.parcel.id))),
        ),
      ]),
      // The AI farm agent works for the landowner and the manager, never a worker.
      if (context.read<AppState>().isAuthenticated && context.read<AppState>().role != 'worker')
        AgentPanel(parcelId: widget.parcel.id, parcelName: p.name),
      // Signed in, "active" means an accepted plan on the server — not that the
      // crop's name happens to match one of the sample schedules.
      if (_plans != null
          ? _livePlan != null
          : !context.read<AppState>().isAuthenticated && SampleData.cropSchedules.containsKey(p.crop))
        _CropPlanActiveRow(
          crop: _livePlan?.cropName ?? p.crop,
          waiting: _livePlan?.status == 'awaiting_manager',
          onTap: () => Navigator.of(context)
              .push(MaterialPageRoute(builder: (_) => SeasonalCalendarScreen(crop: p.crop, parcel: p))),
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

  Widget _statBox(IconData icon, String label, String value) {
    return Expanded(
      child: MCard(
        radius: MShape.tile,
        padding: const EdgeInsets.all(14),
        child: Row(children: [
          MIconBadge(icon, size: 38),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
              Text(value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MText.body(weight: FontWeight.w700).copyWith(fontSize: 16)),
            ]),
          ),
        ]),
      ),
    );
  }

  /// The satellite NDVI / NDMI map and its report, right in the tab: the same
  /// view as the crop-health map screen, without its page around it.
  List<Widget> _health() {
    if (!context.read<AppState>().isAuthenticated) {
      return [_note("Sign in to see this parcel's satellite NDVI and NDMI.", Icons.lock_outline)];
    }
    return [HealthMapScreen(parcelId: widget.parcel.id, embedded: true)];
  }

  // ── Details: correct what was registered ────────────────────────────────────

  List<Widget> _details() {
    final app = context.read<AppState>();
    if (!app.isAuthenticated) {
      // Before sign-in there is nothing to fetch; the sample rows are the only
      // thing to show and they are labelled as such.
      return [
        _note("Sample history - sign in to see and correct this parcel's own record.", Icons.info_outline),
        _card(Icons.history_rounded, 'Cultivation history', [
          ...SampleData.parcelHistory.map((h) => _historyRow(h.t, h.d)),
        ]),
      ];
    }
    if (_loadError != null) return [MBanner(_loadError!, kind: MBannerKind.error)];
    final d = detail;
    if (d == null) return [_note("Loading this parcel's details...", Icons.hourglass_empty)];

    String orDash(String? v) => v == null || v.trim().isEmpty ? '—' : v.trim();
    String fmt(double? v) => v == null ? '—' : (v == v.roundToDouble() ? v.toStringAsFixed(0) : '$v');
    final npk = d.nitrogen == null || d.phosphorus == null || d.potassium == null
        ? '—'
        : [d.nitrogen, d.phosphorus, d.potassium].map(fmt).join('-');
    final acres = d.areaAcres;

    return [
      _card(Icons.polyline_rounded, 'Boundary', [
        if (d.coordinates.length >= 3) ...[
          ClipRRect(
            borderRadius: MShape.r(MShape.field),
            child: _BoundaryPreview(boundary: d.coordinates, onTap: () => _edit(ParcelEditSection.boundary)),
          ),
          const SizedBox(height: 6),
        ],
        _detailRow('Measured area', acres == null ? 'Not drawn' : '${acres.toStringAsFixed(acres < 10 ? 2 : 1)} acres'),
        _detailRow('Boundary', d.coordinates.isEmpty ? 'Not drawn' : '${d.coordinates.length} GPS points', last: true),
        const SizedBox(height: 12),
        MSecondaryButton(
          label: d.coordinates.isEmpty ? 'Draw boundary' : 'Edit boundary',
          icon: Icons.edit_location_alt_outlined,
          color: MColors.forest,
          onTap: () => _edit(ParcelEditSection.boundary),
        ),
        if (_livePlan != null) ...[
          const SizedBox(height: 8),
          _hint('The area is measured again from the new boundary. The current crop plan '
              'keeps the acreage it was made for.'),
        ],
      ]),
      _card(Icons.grass_rounded, 'Land & soil', [
        _detailRow('Name', d.name),
        _detailRow('Location', orDash(d.location)),
        _detailRow('Soil', ParcelModel.soilLabel(d.soilType)),
        _detailRow('Soil pH', fmt(d.phLevel)),
        _detailRow('NPK kg/ac', npk),
        _detailRow('Irrigation', ParcelModel.irrigationLabel(d.irrigation), last: true),
        const SizedBox(height: 12),
        MSecondaryButton(
          label: 'Edit details',
          icon: Icons.edit_outlined,
          color: MColors.forest,
          onTap: () => _edit(ParcelEditSection.details),
        ),
      ]),
      _card(Icons.eco_rounded, 'Crop plan', _cropPlanSection()),
      _card(Icons.history_rounded, 'Cultivation history', _history(d)),
      MCard(child: _DiseaseRecordSection(parcelId: widget.parcel.id, parcelName: widget.parcel.name)),
    ];
  }

  /// A titled white card: an icon badge and the section name above its rows.
  Widget _card(IconData icon, String title, List<Widget> children) => MCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            MIconBadge(icon, size: 36),
            const SizedBox(width: 10),
            Expanded(child: Text(title, style: MText.body(weight: FontWeight.w600).copyWith(fontSize: 16))),
          ]),
          const SizedBox(height: 8),
          ...children,
        ]),
      );

  Future<void> _edit(ParcelEditSection section) async {
    final d = detail;
    if (d == null) return;
    final saved = await Navigator.of(context)
        .push<ParcelModel>(MaterialPageRoute(builder: (_) => AddParcelScreen(editing: d, section: section)));
    // The PATCH answer carries no crop history, so fetch the parcel in full.
    if (saved != null) await _load();
  }

  /// What can be done about the crop: choose one, or change the one chosen —
  /// only while nothing has been sown or irrigated.
  List<Widget> _cropPlanSection() {
    final plans = _plans;
    if (plans == null) return [_hint('Loading...')];
    final plan = _livePlan;
    if (plan == null) {
      return [
        _hint('No crop plan on this parcel. Get an AI recommendation made from its '
            'current soil, location and this season\'s prices.'),
        const SizedBox(height: 12),
        MPrimaryButton(label: 'Get AI crop plan', icon: Icons.auto_awesome, onTap: _openCropPlan),
      ];
    }
    return [
      _detailRow('Crop', plan.cropName),
      _detailRow('Status', plan.status == 'awaiting_manager' ? 'Waiting for a manager' : 'Active'),
      _detailRow('Sowing', plan.sowingDate),
      _detailRow('Harvest', plan.harvestDate, last: true),
      const SizedBox(height: 12),
      if (plan.seasonStarted)
        _hint('Sowing or irrigation has started, so the crop can no longer be changed. '
            'Close the season from its calendar when it is finished or given up.')
      else ...[
        MSecondaryButton(
          label: _replanning ? 'Withdrawing...' : 'Change crop plan',
          icon: Icons.autorenew_rounded,
          color: MColors.clay,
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

  Widget _detailRow(String label, String value, {bool last = false}) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 11),
      decoration: BoxDecoration(
        border: last ? null : const Border(bottom: BorderSide(color: MColors.skeleton)),
      ),
      child: Row(
        children: [
          Text(label, style: MText.secondary()),
          const SizedBox(width: 16),
          Expanded(
            child: Text(value,
                textAlign: TextAlign.right,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: MText.body(weight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }

  Widget _hint(String text) => Text(text, style: MText.secondary());

  List<Widget> _history(ParcelModel d) {
    final seasons = d.cropHistory;
    if (seasons.isEmpty) {
      return [
        _hint('No past seasons recorded for this parcel yet. Cultivation history '
            'is what the crop recommendation reads for rotation, so it is worth '
            'adding.'),
      ];
    }
    return [
      for (final h in seasons)
        _historyRow(
          '${h.cropName} - ${h.yieldLabel}',
          [h.label, if (h.notes != null && h.notes!.isNotEmpty) h.notes!].join(' - '),
        ),
    ];
  }

  Widget _note(String text, IconData icon) => MEmptyState(icon: icon, compact: true, message: text);

  Widget _historyRow(String title, String detailLine) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Container(
                width: 8, height: 8, decoration: const BoxDecoration(shape: BoxShape.circle, color: MColors.forest)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: MText.body(weight: FontWeight.w600).copyWith(fontSize: 14)),
                Text(detailLine, style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// The Manager tab is this field's report: how the work on it is going,
  /// every figure from `GET /tasks/reports?parcelId=`. Who manages the parcel,
  /// their pay and hiring live on the Managers tab.
  List<Widget> _managers() {
    if (!context.read<AppState>().isAuthenticated) {
      return [_note("Sign in to see this field's report.", Icons.lock_outline)];
    }
    final list = managers;
    return [
      // Who runs the field first: photo and name, then the report below.
      if (list == null && _loadError == null)
        _note('Loading...', Icons.hourglass_empty)
      else if (list == null || list.isEmpty)
        _note('No manager is assigned to this parcel yet.', Icons.person_off_outlined)
      else
        for (final mgr in list)
          MCard(
            child: Row(
              children: [
                UserAvatar(photoId: mgr.photoId, initials: mgr.initials, size: 54, initialsSize: 17),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const MPill('Manager', tone: MTone.leaf, icon: Icons.badge_outlined),
                      const SizedBox(height: 6),
                      Text(mgr.fullName, style: MText.cardTitle()),
                    ],
                  ),
                ),
              ],
            ),
          ),
      TaskReportScreen(parcelId: widget.parcel.id, embedded: true),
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
    return MCard(
      color: waiting ? MColors.amberWash : MColors.leafWash,
      onTap: onTap,
      child: Row(
        children: [
          MIconBadge(Icons.calendar_month_rounded,
              tone: MTone(MColors.card, waiting ? MColors.amber : MColors.forest)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(waiting ? 'Crop plan waiting for a manager' : 'Crop plan active',
                    style: MText.secondary(color: waiting ? MColors.amber : MColors.forest, weight: FontWeight.w600)),
                Text('View $crop calendar', style: MText.cardTitle()),
              ],
            ),
          ),
          const SizedBox(width: 8),
          const Icon(Icons.chevron_right_rounded, color: MColors.forest),
        ],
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
    final suggested = onReviewSuggestion != null;
    return MCard(
      color: MColors.hero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: MPill(suggested ? 'Next crop suggested' : 'No crop plan yet',
                tone: const MTone(Color(0x24FFFFFF), Colors.white), icon: Icons.auto_awesome),
          ),
          const SizedBox(height: 10),
          Text(
            !suggested
                ? "This parcel has no seasonal plan. Get an AI recommendation matched to its soil and this season's prices."
                : crops.isEmpty
                    ? 'The last season ended and Cropsify looked for the next crop, but none fits this '
                        "parcel's next sowing window. Open it to see why."
                    : 'The last season ended. Suggested next: ${crops.join(', ')} — ranked with the '
                        'rotation rules for what grew here and the day’s market prices. Nothing changes '
                        'until you accept one.',
            style: MText.secondary(color: MColors.heroText),
          ),
          const SizedBox(height: 14),
          FilledButton(
            onPressed: suggested ? onReviewSuggestion : onTap,
            style: FilledButton.styleFrom(
              backgroundColor: Colors.white,
              foregroundColor: MColors.hero,
              minimumSize: const Size(0, 48),
              shape: const StadiumBorder(),
            ),
            child: Text(suggested ? 'Review suggestion' : 'Get AI crop plan', style: MText.button(color: MColors.hero)),
          ),
          if (suggested)
            TextButton(
              onPressed: onTap,
              child: Text('Get a fresh recommendation instead',
                  style: MText.secondary(color: Colors.white, weight: FontWeight.w500)),
            ),
        ],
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
                initialCameraFit:
                    CameraFit.coordinates(coordinates: boundary, padding: const EdgeInsets.all(24), maxZoom: 18),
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
                    color: const Color(0xFF7DDC9C).withOpacity(.30),
                    borderColor: Colors.white,
                    borderStrokeWidth: 2,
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
                  style: MText.pill(color: const Color(0xCCFFFFFF), weight: FontWeight.w400).copyWith(fontSize: 9)),
            ),
          ),
        ],
      ),
    );
  }
}

/// The placeholder's two crossed hatches over the dark backdrop, when there is
/// no satellite map yet.
class _SatelliteTexture extends CustomPainter {
  const _SatelliteTexture();

  @override
  void paint(Canvas canvas, Size size) {
    _hatch(canvas, size, 50, 22, Colors.white.withOpacity(.06));
    _hatch(canvas, size, -40, 30, Colors.black.withOpacity(.06));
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

/// The parcel's disease record (FR6.5, M6 FE-5/6): a card for each scan the
/// manager took here (disease, when, confidence), opening the treatment
/// Cropsify suggests, then what keeps coming back and how to prevent it, from
/// `/scan/insights` and `/scan/prevention`. Loads on its own so a slow or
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

  /// The parcel's scans that found something, newest first. A healthy leaf is
  /// not a disease to record.
  List<ScanResultModel> _scans = const [];
  bool _showAll = false;
  bool _loaded = false;

  /// Cards shown before "Show all".
  static const _firstCards = 5;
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
        app.parcelScanHistory(widget.parcelId),
      ]);
      if (!mounted) return;
      setState(() {
        _insights = r[0] as List<ScanInsight>;
        _advice = r[1] as PreventionAdvice;
        _scans = (r[2] as List<ScanResultModel>).where((s) => s.status != ScanStatus.healthy).toList();
        _loaded = true;
      });
    } on AppException catch (e) {
      if (mounted) setState(() { _error = e.message; _loaded = true; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final recurring = _insights.where((i) => i.recurring).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(children: [
          const MIconBadge(Icons.coronavirus_outlined, size: 36, tone: MTone.clay),
          const SizedBox(width: 10),
          Expanded(child: Text('Disease record', style: MText.body(weight: FontWeight.w600).copyWith(fontSize: 16))),
          if (_scans.isNotEmpty) MPill('${_scans.length}', tone: MTone.clay),
        ]),
        const SizedBox(height: 10),
        if (!_loaded) Text('Loading...', style: MText.secondary()),
        if (_error != null) MBanner(_error!, kind: MBannerKind.error),
        if (_loaded && _error == null && _scans.isEmpty)
          Row(children: [
            const Icon(Icons.check_circle_outline_rounded, size: 18, color: MColors.forest),
            const SizedBox(width: 8),
            Expanded(child: Text('No disease scanned on this parcel yet.', style: MText.secondary())),
          ]),
        for (final s in _showAll ? _scans : _scans.take(_firstCards)) ScanIssueCard(scan: s),
        if (!_showAll && _scans.length > _firstCards)
          TextButton.icon(
            onPressed: () => setState(() => _showAll = true),
            icon: const Icon(Icons.expand_more_rounded, color: MColors.forest),
            label: Text('Show all ${_scans.length} scans',
                style: MText.secondary(color: MColors.forest, weight: FontWeight.w600)),
          ),
        for (final i in recurring)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: MBanner(i.summary, kind: MBannerKind.warning, icon: Icons.repeat_rounded),
          ),
        if (!_advice.isEmpty) ...[
          const SizedBox(height: 8),
          PreventionSection(advice: _advice),
        ],
      ],
    );
  }
}
