import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../data/api/app_exception.dart';
import '../../data/models/satellite_model.dart';
import '../../manager_theme.dart';
import '../../state/app_state.dart';
import '../../widgets/manager_ui.dart';
import '../../widgets/satellite_field_map.dart';
import '../crop_scan_screen.dart';
import '../health_map_screen.dart';
import '../irrigation_screen.dart';
import '../market_prices_screen.dart';
import '../satellite_fullscreen_screen.dart';
import '../weather_screen.dart';

/// The manager's monitoring tab: the latest Sentinel-2 pass over an assigned
/// parcel, then the field tools.
///
/// Every figure is what the backend's satellite agent measured
/// (`GET /satellite/parcels/:id`, which a manager may read for a parcel they
/// hold). The card leads with a plain verdict ("Crop looks healthy") worked out
/// from those figures and the server's own thresholds; the numbers follow. A
/// dash, never an invented number: an NDVI is a number a manager would spend
/// money on. Without a usable pass the card shows the server's reason — no
/// boundary, not run yet, only cloud — or that the plan has no satellite.
class ManagerFieldTab extends StatefulWidget {
  const ManagerFieldTab({super.key});

  @override
  State<ManagerFieldTab> createState() => _ManagerFieldTabState();
}

class _ManagerFieldTabState extends State<ManagerFieldTab> {
  /// The chip the manager picked; null follows the first assigned parcel.
  String? _picked;

  /// The parcel the current [_health] / [_error] belong to, or are loading for.
  String? _requested;
  SatelliteHealth? _health;
  String? _error;
  bool _planLimit = false;
  bool _loading = false;

  Future<void> _load(String parcelId) async {
    setState(() {
      _requested = parcelId;
      _health = null;
      _error = null;
      _planLimit = false;
      _loading = true;
    });
    try {
      final h = await context.read<AppState>().satelliteHealth(parcelId);
      if (mounted && _requested == parcelId) setState(() => _health = h);
    } on AppException catch (e) {
      if (mounted && _requested == parcelId) {
        setState(() {
          _error = e.message;
          _planLimit = e.isPlanLimit;
        });
      }
    } finally {
      if (mounted && _requested == parcelId) setState(() => _loading = false);
    }
  }

  void _open(Widget page) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final choices = app.parcelChoices;
    final selected = choices.where((c) => c.id == _picked).firstOrNull ?? choices.firstOrNull;
    // Assigned parcels arrive after the shell's first frame, so the load is
    // started from here rather than initState.
    if (selected != null && selected.id != _requested) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && selected.id != _requested) _load(selected.id);
      });
    }

    return ListView(
      padding: mTabPadding(context),
      children: [
        const MScreenHeading(kicker: 'Monitoring', title: 'Field tools'),
        mGap,
        if (choices.length > 1) ...[
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            child: Row(
              children: [
                for (final c in choices) ...[
                  MChoiceChip(
                    label: c.name,
                    selected: c.id == selected?.id,
                    onTap: () => setState(() => _picked = c.id),
                  ),
                  const SizedBox(width: 8),
                ],
              ],
            ),
          ),
          mGap,
        ],
        _healthCard(app, selected?.id, selected?.name),
        mGap,
        const MSectionLabel('Tools'),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: selected != null
                  ? _tool(Icons.layers_outlined, MTone.leaf, 'Crop-health map',
                      'NDVI & moisture layers, stressed zones', () => _open(HealthMapScreen(parcelId: selected.id)))
                  : _tool(Icons.water_drop_outlined, MTone.slate, 'Plan irrigation', 'By soil moisture & weather',
                      () => _open(const IrrigationScreen())),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _tool(Icons.center_focus_weak, MTone.clay, 'Scan crop for disease', 'Diagnosis from a photo',
                  () => _open(const CropScanScreen())),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (selected != null) ...[
              Expanded(
                child: _tool(Icons.water_drop_outlined, MTone.slate, 'Plan irrigation', 'By soil moisture & weather',
                    () => _open(IrrigationScreen(parcelId: selected.id))),
              ),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: _tool(Icons.cloud_outlined, MTone.brass, 'Weather & spray window', 'Alerts for your parcels',
                  () => _open(const WeatherScreen())),
            ),
            if (selected == null) const Spacer(),
          ],
        ),
        const SizedBox(height: 12),
        MCard(
          radius: MShape.empty,
          padding: const EdgeInsets.all(16),
          onTap: () => _open(const MarketPricesScreen()),
          child: Row(
            children: [
              const MIconBadge(Icons.show_chart, tone: MTone.neutral, size: 48),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Mandi prices', style: MText.body(weight: FontWeight.w600)),
                    Text("Today's Punjab market rates",
                        style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, color: MColors.ink),
            ],
          ),
        ),
      ],
    );
  }

  /// One tool card. Every card reserves exactly two lines for its title and two
  /// for its description (scaled with the phone's text size), so all the cards
  /// in the grid come out the same height whatever their wording.
  Widget _tool(IconData icon, MTone tone, String title, String desc, VoidCallback onTap) {
    final scale = MediaQuery.textScalerOf(context);
    final titleStyle = MText.body(weight: FontWeight.w600).copyWith(height: 1.25);
    final descStyle = MText.pill(color: MColors.muted, weight: FontWeight.w400);
    double twoLines(TextStyle s) => scale.scale(s.fontSize!) * s.height! * 2 + 2;
    return MCard(
      radius: MShape.empty,
      padding: const EdgeInsets.all(16),
      onTap: onTap,
      child: SizedBox(
        width: double.infinity,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            MIconBadge(icon, tone: tone, size: 48),
            const SizedBox(height: 10),
            SizedBox(
              height: twoLines(titleStyle),
              child: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: titleStyle),
            ),
            const SizedBox(height: 4),
            SizedBox(
              height: twoLines(descStyle),
              child: Text(desc, maxLines: 2, overflow: TextOverflow.ellipsis, style: descStyle),
            ),
          ],
        ),
      ),
    );
  }

  // ── The health card ──────────────────────────────────────────────────────

  Widget _healthCard(AppState app, String? parcelId, String? parcelName) {
    if (parcelId == null) {
      return const MBanner('No parcel is assigned to you yet. The tools below work now.');
    }
    if (_planLimit) {
      return const MEmptyState(
        icon: Icons.satellite_alt_outlined,
        tone: MTone.brass,
        message: 'The landowner’s plan does not include satellite monitoring. The tools below work now.',
      );
    }
    if (_error != null) {
      return MBanner('Could not load the satellite data. Check your signal and try again.',
          kind: MBannerKind.error, actionLabel: 'Retry', onAction: () => _load(parcelId));
    }
    final h = _health;
    if (h == null || _loading) return _skeleton();

    final scene = h.scene;
    final hasMap = scene != null && scene.pixels.isNotEmpty;
    final boundary = app.boundaryFor(parcelId);
    final name = parcelName ?? 'Your parcel';

    // No usable pass: say why, in the server's words.
    if (!h.hasData || scene == null) {
      return MCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _passPill(name, null),
            const SizedBox(height: 14),
            _verdictRow(Icons.hourglass_empty, MTone.neutral, 'No satellite map yet',
                h.limitations.isEmpty ? 'The next pass will show here.' : h.limitations.first),
            const SizedBox(height: 16),
            // Dashes, never a guessed figure.
            Row(
              children: [
                Expanded(child: _reading('Vegetation · NDVI', null, null, const Color(0xFFF2F7F1))),
                const SizedBox(width: 10),
                Expanded(child: _reading('Moisture · NDMI', null, null, const Color(0xFFF2F5F6))),
              ],
            ),
          ],
        ),
      );
    }

    final ndvi = scene.ndviMean;
    final ndmi = scene.ndmiMean;
    final confirmed = h.confirmedZones.length;
    final (IconData icon, MTone tone, String verdict) = confirmed > 0
        ? (Icons.warning_amber_rounded, MTone.overdue,
            '$confirmed ${confirmed == 1 ? 'patch needs' : 'patches need'} a look')
        : ndvi != null && ndvi < h.stressedBelow
            ? (Icons.warning_amber_rounded, const MTone(MColors.barWarn, Colors.white), 'Crop looks stressed')
            : ndvi != null && ndvi < h.healthyFrom
                ? (Icons.eco_outlined, const MTone(MColors.barWarn, Colors.white), 'Crop looks fair')
                : (Icons.check, MTone.goodSolid, 'Crop looks healthy');
    final detail = confirmed == 0
        ? 'No stressed patch large enough to act on in this pass.'
        : 'Open the crop-health map to see where.';
    // A stale or cloud-lost map says so.
    final caveat = h.limitations.length > 1 ? h.limitations.first : null;

    final age = h.ageDays;
    final when = '${scene.acquiredOn}'
        '${age == null ? '' : age == 0 ? ' · today' : age == 1 ? ' · 1 day ago' : ' · $age days ago'}';

    return MCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _passPill(name, when),
          const SizedBox(height: 16),
          _verdictRow(icon, tone, verdict, detail),
          if (ndvi != null) ...[
            const SizedBox(height: 16),
            _scale(ndvi),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: _reading('Vegetation · NDVI', ndvi, _ndviWord(ndvi, h), const Color(0xFFF2F7F1)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _reading('Moisture · NDMI', ndmi, _ndmiWord(ndmi), const Color(0xFFF2F5F6)),
              ),
            ],
          ),
          if (caveat != null) ...[
            const SizedBox(height: 12),
            MBanner(caveat, kind: MBannerKind.warning),
          ],
          if (hasMap) ...[
            const SizedBox(height: 14),
            ClipRRect(
              borderRadius: MShape.r(16),
              child: SizedBox(
                height: 140,
                child: SatelliteFieldMap(
                  scene: scene,
                  zones: h.zones,
                  health: h,
                  boundary: boundary,
                  onTap: () => _open(SatelliteFullscreenScreen(
                    parcelName: name,
                    health: h,
                    scene: scene,
                    boundary: boundary,
                  )),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _passPill(String parcel, String? when) => Row(
        children: [
          const MPill('Satellite pass', tone: MTone.slate, icon: Icons.satellite_alt_outlined),
          const SizedBox(width: 8),
          Expanded(
            child: Text(when == null ? parcel : '$parcel · $when',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
          ),
        ],
      );

  Widget _verdictRow(IconData icon, MTone tone, String title, String detail) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(color: tone.bg, shape: BoxShape.circle),
            child: Icon(icon, size: 24, color: tone.fg),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: MText.figure(size: 22).copyWith(height: 1.2)),
                const SizedBox(height: 2),
                Text(detail, style: MText.secondary()),
              ],
            ),
          ),
        ],
      );

  /// Stressed → fair → healthy, with a marker at this pass's mean NDVI.
  Widget _scale(double ndvi) {
    // 0.9 NDVI is as green as a field gets; place the marker on that span.
    final pos = (ndvi / .9).clamp(0.0, 1.0);
    return Column(
      children: [
        LayoutBuilder(
          builder: (context, c) => SizedBox(
            height: 20,
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.centerLeft,
              children: [
                Container(
                  height: 12,
                  decoration: BoxDecoration(
                    borderRadius: MShape.r(99),
                    gradient: const LinearGradient(
                      colors: [MColors.badge, Color(0xFFD9A43A), MColors.barGood],
                      stops: [0, .45, 1],
                    ),
                  ),
                ),
                Positioned(
                  left: (c.maxWidth - 20) * pos,
                  child: Container(
                    width: 20,
                    height: 20,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      shape: BoxShape.circle,
                      border: Border.all(color: MColors.ink, width: 3),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (final w in ['Stressed', 'Fair', 'Healthy'])
              Text(w, style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
          ],
        ),
      ],
    );
  }

  Widget _reading(String label, double? value, (String, Color)? word, Color bg) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(color: bg, borderRadius: MShape.r(16)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
            Text(value == null ? '—' : value.toStringAsFixed(2), style: MText.figure(size: 24).copyWith(height: 1.3)),
            if (word != null) Text(word.$1, style: MText.pill(color: word.$2, weight: FontWeight.w400)),
          ],
        ),
      );

  static (String, Color)? _ndviWord(double? v, SatelliteHealth h) {
    if (v == null) return null;
    if (v < h.stressedBelow) return ('Stressed', MColors.clay);
    if (v < h.healthyFrom) return ('Fair', MColors.amber);
    return ('Good', MColors.forest);
  }

  static (String, Color)? _ndmiWord(double? v) {
    if (v == null) return null;
    if (v < 0) return ('Dry', MColors.clay);
    if (v < .2) return ('A little dry', MColors.amber);
    return ('Good', MColors.forest);
  }

  Widget _skeleton() {
    Widget bar(double h, {double? w}) => Container(
        height: h, width: w, decoration: BoxDecoration(color: MColors.skeleton, borderRadius: MShape.r(10)));
    return MCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          bar(14, w: 180),
          const SizedBox(height: 12),
          bar(40),
          const SizedBox(height: 12),
          bar(12, w: 240),
          const SizedBox(height: 12),
          Text('Loading the latest satellite pass…', style: MText.secondary()),
        ],
      ),
    );
  }
}
