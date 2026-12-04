import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/satellite_model.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/satellite_field_map.dart';
import 'satellite_fullscreen_screen.dart';
import 'satellite_report.dart';
import 'settings_detail_screen.dart';

/// Satellite crop-health map (SRS Module 3, FR3.1–FR3.4).
///
/// Draws what the backend's satellite agent measured from a real Sentinel-2
/// pass: one square per 10 m pixel, coloured by NDVI or NDMI, laid over a
/// satellite photo of the ground (`SatelliteFieldMap`), with the stressed zones
/// the agent clustered outlined on top and listed below with the task it raised.
/// A tap opens it full screen. Nothing on this screen is computed on the phone.
///
/// There is no sample-data fallback, unlike most screens. A plausible fake NDVI
/// map is the single most misleading thing this app could show a landowner —
/// acting on it means spending money on a field nobody looked at — so before
/// sign-in, or before the first pass, the screen says so instead.
///
/// The server's `limitations` are always shown: how old the pass is, whether a
/// newer one was lost to cloud, whether the last run failed, and the 10 m limit.
class HealthMapScreen extends StatefulWidget {
  /// Defaults to the user's first parcel when not given — the landowner's own,
  /// or the first one assigned to a manager.
  final String? parcelId;

  /// Drawn inside another screen's list (the parcel's Health tab): no page,
  /// header or parcel chips, just the NDVI / NDMI map and its report.
  final bool embedded;
  const HealthMapScreen({super.key, this.parcelId, this.embedded = false});

  @override
  State<HealthMapScreen> createState() => _HealthMapScreenState();
}

class _HealthMapScreenState extends State<HealthMapScreen> {
  String layer = 'ndvi';
  String? parcelId;
  SatelliteHealth? health;
  List<SatelliteScene> history = const [];
  bool loading = true;
  String? error;

  /// The parcel's owner is on Free — satellite monitoring is a Pro feature.
  bool proOnly = false;

  @override
  void initState() {
    super.initState();
    parcelId = widget.parcelId;
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final app = context.read<AppState>();
    final parcels = app.parcelChoices;
    final id = parcelId ?? (parcels.isNotEmpty ? parcels.first.id : null);
    if (id == null) {
      if (mounted) setState(() => loading = false);
      return;
    }

    if (mounted) setState(() { loading = true; parcelId = id; });
    try {
      final results = await Future.wait([app.satelliteHealth(id), app.satelliteHistory(id)]);
      if (!mounted) return;
      setState(() {
        health = results[0] as SatelliteHealth;
        history = results[1] as List<SatelliteScene>;
        error = null;
        proOnly = false;
      });
    } on AppException catch (e) {
      if (mounted) setState(() { error = e.message; proOnly = e.isPlanLimit; });
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  void _select(String id) {
    if (id == parcelId) return;
    setState(() { parcelId = id; health = null; history = const []; });
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final parcels = context.watch<AppState>().parcelChoices;
    final parcelName = parcels.where((p) => p.id == parcelId).map((p) => p.name).firstOrNull;
    final h = health;
    final scene = h?.scene;

    if (widget.embedded) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (loading && h == null && error == null)
            const Padding(
              padding: EdgeInsets.only(top: 40),
              child: Center(
                child: SizedBox(width: 26, height: 26,
                    child: CircularProgressIndicator(strokeWidth: 1.8, color: AppColors.forest)),
              ),
            ),
          ..._body(h, scene),
        ],
      );
    }

    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 4, 22, 12),
              child: Row(
                children: [
                  BackSquareButton(onTap: () => Navigator.of(context).maybePop()),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Crop-health map', style: AppText.serif(size: 22)),
                        const SizedBox(height: 3),
                        Kicker(
                          scene == null
                              ? (parcelName ?? 'Sentinel-2 satellite')
                              : '${parcelName ?? 'Parcel'} · Sentinel-2 · ${scene.acquiredOn}',
                          size: 9,
                          track: .16,
                          color: h?.stale == true ? AppColors.clay : AppColors.faint,
                        ),
                      ],
                    ),
                  ),
                  if (loading)
                    const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.forest),
                    ),
                ],
              ),
            ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _load,
                color: AppColors.forest,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                  physics: const AlwaysScrollableScrollPhysics(),
                  children: [
                    if (parcels.length > 1) ...[
                      _ParcelChips(parcels: [for (final p in parcels) (id: p.id, name: p.name)],
                          selected: parcelId, onSelect: _select),
                      const SizedBox(height: 16),
                    ],
                    ..._body(h, scene),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _body(SatelliteHealth? h, SatelliteScene? scene) {
    if (error != null && proOnly) {
      final isOwner = context.read<AppState>().role == 'landowner';
      return [
        _Notice(
          tone: AppColors.brass,
          wash: AppColors.brassWash,
          title: 'Satellite monitoring is part of Cropsify Pro',
          lines: [
            isOwner
                ? 'Upgrade to see crop health from Sentinel-2 imagery for every parcel, with automatic alerts.'
                : 'The landowner’s plan does not include satellite monitoring.',
          ],
        ),
        if (isOwner) ...[
          const SizedBox(height: 14),
          PrimaryButton(
            label: 'See plans',
            height: 50,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const SettingsDetailScreen(title: 'Billing & plan')),
            ),
          ),
        ],
      ];
    }
    if (error != null) {
      return [
        _Notice(
          tone: AppColors.clay,
          wash: AppColors.clayWash,
          title: 'Could not load satellite data',
          lines: [error!, if (!widget.embedded) 'Pull down to try again.'],
        ),
      ];
    }
    if (parcelId == null && !loading) {
      return [
        const _Notice(
          tone: AppColors.muted,
          wash: AppColors.linen,
          title: 'No parcel to show',
          lines: ['Add a parcel and draw its boundary — satellite monitoring starts '
              'on the next scheduled run.'],
        ),
      ];
    }
    if (h == null) return const [];

    if (!h.hasData || scene == null) {
      return [
        _Notice(
          tone: h.limitations.length > 1 ? AppColors.clay : AppColors.muted,
          wash: h.limitations.length > 1 ? AppColors.clayWash : AppColors.linen,
          title: 'No satellite map yet',
          lines: h.limitations,
        ),
      ];
    }

    final report = SatelliteReport.from(h, history);
    final boundary = parcelId == null ? const <LatLng>[] : context.read<AppState>().boundaryFor(parcelId!);

    return [
      // The article: headline, lede, then the map as its figure.
      Text(report.headline, style: AppText.serif(size: 27, height: 1.2)),
      const SizedBox(height: 10),
      Text(report.lede,
          style: AppText.sans(size: 13.5, color: AppColors.moss, weight: FontWeight.w400, height: 1.6)),
      if (h.stale) ...[
        const SizedBox(height: 12),
        _Notice(
          tone: AppColors.clay,
          wash: AppColors.clayWash,
          title: 'This map is ${h.ageDays ?? 'several'} days old',
          lines: const ['Newer passes were cloudy or missing — the field may have changed since.'],
        ),
      ],
      const SizedBox(height: 22),
      Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(border: Border.all(color: AppColors.line), borderRadius: _r),
        child: Row(
          children: [
            Expanded(child: _layerBtn('Vegetation · NDVI', 'ndvi')),
            const SizedBox(width: 6),
            Expanded(child: _layerBtn('Moisture · NDMI', 'ndmi')),
          ],
        ),
      ),
      const SizedBox(height: 10),
      ClipRRect(borderRadius: _r, child: _fieldMap(h, scene)),
      const SizedBox(height: 8),
      Text(
        'Sentinel-2 · ${shortDate(scene.acquiredOn)}'
        '${scene.cloudPct == null ? '' : ' · ${scene.cloudPct!.round()}% cloud'} · tap the map to enlarge',
        style: AppText.sans(size: 11, color: AppColors.faint, weight: FontWeight.w400)
            .copyWith(fontStyle: FontStyle.italic),
      ),
      const SizedBox(height: 12),
      _Legend(layer: layer, health: h),
      const SizedBox(height: 30),
      const SectionHeaderRowLite(title: 'What changed'),
      const SizedBox(height: 6),
      ...report.changes.map((c) => _ChangeLine(change: c)),
      const SizedBox(height: 28),
      const SectionHeaderRowLite(title: 'What to do'),
      const SizedBox(height: 6),
      for (var i = 0; i < report.actions.length; i++) _ActionLine(no: i + 1, text: report.actions[i]),
      if (report.recent.isNotEmpty) ...[
        const SizedBox(height: 28),
        SectionHeaderRowLite(
            title: report.recent.length == 1 ? 'Latest pass' : 'Last ${report.recent.length} passes'),
        const SizedBox(height: 14),
        _Trend(report: report, health: h),
      ],
      const SizedBox(height: 28),
      const SectionHeaderRowLite(title: 'Stressed zones'),
      const SizedBox(height: 12),
      if (h.zones.isEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text(
            'No stressed patch large enough to act on in this pass.',
            style: AppText.sans(size: 12.5, color: AppColors.muted, weight: FontWeight.w400),
          ),
        ),
      for (final z in h.zones)
        _ZoneCard(zone: z, where: whereInField(z.lat, z.lng, boundary)),
      const SizedBox(height: 18),
      _AboutMap(lines: h.limitations),
    ];
  }

  /// The pass over the real satellite photo; a tap opens it full screen.
  Widget _fieldMap(SatelliteHealth h, SatelliteScene scene) {
    if (scene.pixels.isEmpty) {
      return const _Notice(
        tone: AppColors.muted,
        wash: AppColors.linen,
        title: 'Pixels not available',
        lines: ['The figures below are from the pass; the per-pixel map was not sent.'],
      );
    }
    final app = context.read<AppState>();
    final parcel = app.parcelChoices.where((p) => p.id == parcelId).firstOrNull;
    final List<LatLng> boundary = parcelId == null ? const [] : app.boundaryFor(parcelId!);
    void open() => Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => SatelliteFullscreenScreen(
            parcelName: parcel?.name ?? 'Parcel',
            health: h,
            scene: scene,
            boundary: boundary,
            initialLayer: layer,
          ),
        ));
    return SizedBox(
      height: 300,
      child: Stack(
        children: [
          Positioned.fill(
            child: SatelliteFieldMap(
              scene: scene,
              zones: h.zones,
              health: h,
              layer: layer,
              boundary: boundary,
              onTap: open,
            ),
          ),
          const Positioned(top: 8, right: 8, child: IgnorePointer(child: _ExpandHint())),
        ],
      ),
    );
  }

  Widget _layerBtn(String label, String id) {
    final on = layer == id;
    return InkWell(
      onTap: () => setState(() => layer = id),
      borderRadius: BorderRadius.circular(7),
      child: Container(
        height: 38,
        decoration: BoxDecoration(color: on ? AppColors.forest : Colors.transparent, borderRadius: BorderRadius.circular(7)),
        alignment: Alignment.center,
        child: Text(label.toUpperCase(),
            style: AppText.kicker(color: on ? AppColors.cream : AppColors.muted, size: 9, letterSpacing: .12)),
      ),
    );
  }
}

class _ExpandHint extends StatelessWidget {
  const _ExpandHint();

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(color: AppColors.forest.withOpacity(.82), borderRadius: context.corners.brSmall),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.open_in_full, size: 12, color: AppColors.cream),
          const SizedBox(width: 6),
          Text('FULL SCREEN', style: AppText.kicker(color: AppColors.cream, size: 8, letterSpacing: .14)),
        ]),
      );
}

class _Legend extends StatelessWidget {
  final String layer;
  final SatelliteHealth health;
  const _Legend({required this.layer, required this.health});

  @override
  Widget build(BuildContext context) {
    final items = layer == 'ndmi'
        ? const [('Dry', ndviDeep), ('', ndviLow), ('', ndviMid), ('', ndmiWet), ('Moist', ndmiWetter)]
        : [
            ('< 0.2', ndviDeep),
            ('< ${health.stressedBelow.toStringAsFixed(1)}', ndviLow),
            ('< ${health.healthyFrom.toStringAsFixed(1)}', ndviMid),
            ('', ndviFair),
            ('Healthy', ndviGood),
          ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            for (final (label, color) in items)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Row(children: [
                  Container(width: 12, height: 8, color: color),
                  if (label.isNotEmpty) ...[
                    const SizedBox(width: 5),
                    Text(label.toUpperCase(), style: AppText.kicker(size: 8, letterSpacing: .08)),
                  ],
                ]),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          layer == 'ndmi'
              ? 'Canopy moisture. Below zero with low NDVI is the water-stress signature.'
              : 'Low NDVI is bare soil as well as stressed crop — a zone is only acted on '
                  'when it stands out from the rest of the field or fell since the last pass.',
          style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400, height: 1.45),
        ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Zones, history, notices
// ═══════════════════════════════════════════════════════════════════════════

/// The screen's boxes: a little rounded, whatever the role's theme.
final BorderRadius _r = BorderRadius.circular(10);

Color _toneColor(ChangeTone t) => switch (t) {
      ChangeTone.better => AppColors.moss,
      ChangeTone.worse => AppColors.clay,
      ChangeTone.same => AppColors.muted,
    };

IconData _toneIcon(ChangeTone t) => switch (t) {
      ChangeTone.better => Icons.arrow_upward,
      ChangeTone.worse => Icons.arrow_downward,
      ChangeTone.same => Icons.remove,
    };

/// One "What changed" line: a coloured arrow and a single sentence.
class _ChangeLine extends StatelessWidget {
  final ReportChange change;
  const _ChangeLine({required this.change});

  @override
  Widget build(BuildContext context) {
    final c = _toneColor(change.tone);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 22,
            height: 22,
            decoration: BoxDecoration(color: c.withOpacity(.12), shape: BoxShape.circle),
            child: Icon(_toneIcon(change.tone), size: 13, color: c),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(change.text,
                  style: AppText.sans(size: 13, color: AppColors.ink, weight: FontWeight.w400, height: 1.45)),
            ),
          ),
        ],
      ),
    );
  }
}

/// One numbered "What to do" line.
class _ActionLine extends StatelessWidget {
  final int no;
  final String text;
  const _ActionLine({required this.no, required this.text});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 22, child: Text('$no.', style: AppText.serif(size: 16, color: AppColors.brass))),
            const SizedBox(width: 12),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Text(text,
                    style: AppText.sans(size: 13, color: AppColors.ink, weight: FontWeight.w500, height: 1.45)),
              ),
            ),
          ],
        ),
      );
}

/// Average greenness over the last five clear passes, oldest on the left.
class _Trend extends StatelessWidget {
  final SatelliteReport report;
  final SatelliteHealth health;
  const _Trend({required this.report, required this.health});

  @override
  Widget build(BuildContext context) {
    const barMax = 90.0;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 16, 14, 12),
      decoration: BoxDecoration(color: AppColors.card, border: Border.all(color: AppColors.line), borderRadius: _r),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (final s in report.recent)
                Expanded(
                  child: Column(
                    children: [
                      Text(s.ndviMean!.toStringAsFixed(2),
                          style: AppText.sans(size: 11, color: AppColors.ink, weight: FontWeight.w600)),
                      const SizedBox(height: 5),
                      Container(
                        width: 22,
                        height: 6 + (barMax - 6) * s.ndviMean!.clamp(0.0, 1.0),
                        decoration: BoxDecoration(
                          color: ndviColor(s.ndviMean!, health),
                          borderRadius: BorderRadius.circular(5),
                        ),
                      ),
                      const SizedBox(height: 7),
                      Text(shortDate(s.acquiredOn),
                          style: AppText.sans(size: 10, color: AppColors.muted, weight: FontWeight.w500)),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            'Average greenness (NDVI) of each clear pass'
            '${report.cloudySkipped == 0 ? '' : ' · ${report.cloudySkipped} cloudy '
                '${report.cloudySkipped == 1 ? 'pass' : 'passes'} skipped'}.',
            style: AppText.sans(size: 10.5, color: AppColors.faint, weight: FontWeight.w400),
          ),
        ],
      ),
    );
  }
}

/// A stressed zone in three lines — how it moved, why, what to do — with the
/// measurement detail one tap away.
class _ZoneCard extends StatefulWidget {
  final SatelliteZone zone;

  /// 'North-east', 'Centre'… null when the parcel has no boundary on the phone.
  final String? where;
  const _ZoneCard({required this.zone, this.where});

  @override
  State<_ZoneCard> createState() => _ZoneCardState();
}

class _ZoneCardState extends State<_ZoneCard> {
  bool open = false;

  @override
  Widget build(BuildContext context) {
    final z = widget.zone;
    final drop = z.ndviDropPct;
    final (ChangeTone tone, String moved) = drop == null || z.prevAcquiredOn == null
        ? (ChangeTone.same, 'No earlier pass to compare with')
        : drop >= 1
            ? (ChangeTone.worse, 'Greenness down ${drop.round()}% since ${shortDate(z.prevAcquiredOn!)}')
            : drop <= -1
                ? (ChangeTone.better, 'Greenness up ${(-drop).round()}% since ${shortDate(z.prevAcquiredOn!)}')
                : (ChangeTone.same, 'Unchanged since ${shortDate(z.prevAcquiredOn!)}');
    final todo = switch (z.likelyCause) {
      'water_stress' => 'Check that irrigation reaches this patch',
      'rapid_decline' => 'Look for pest or disease damage',
      _ => 'Check fertiliser and germination',
    };
    final taskColor = z.investigationTask ? AppColors.moss : AppColors.brassDeep;
    final small = AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400, height: 1.45);

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(color: AppColors.card, border: Border.all(color: AppColors.line), borderRadius: _r),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: _r,
          onTap: () => setState(() => open = !open),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text('Zone ${z.zoneNo}', style: AppText.serif(size: 18)),
                    if (widget.where != null)
                      Text(' · ${widget.where}', style: AppText.serif(size: 18, color: AppColors.muted)),
                    const Spacer(),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: z.severityColor.withOpacity(.12),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(z.severity.toUpperCase(),
                          style: AppText.kicker(color: z.severityColor, size: 8.5, letterSpacing: .16)),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(z.areaLabel, style: small),
                const SizedBox(height: 10),
                _zoneLine(_toneIcon(tone), _toneColor(tone), moved),
                _zoneLine(Icons.info_outline, AppColors.ink, z.causeLabel),
                _zoneLine(Icons.arrow_forward, AppColors.brassDeep, todo, bold: true),
                if (open) ...[
                  const SizedBox(height: 6),
                  Text.rich(TextSpan(style: small, children: [
                    TextSpan(text: 'NDVI ${z.meanNdvi.toStringAsFixed(2)}'),
                    if (z.restMeanNdvi != null)
                      TextSpan(text: ' against ${z.restMeanNdvi!.toStringAsFixed(2)} in the rest of the field'),
                    if (z.meanNdmi != null) TextSpan(text: ' · moisture ${z.meanNdmi!.toStringAsFixed(2)}'),
                    const TextSpan(text: '.'),
                  ])),
                  if (z.confirmation.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(z.confirmation, style: small),
                  ],
                ],
                const SizedBox(height: 10),
                Container(height: 1, color: AppColors.line),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Icon(z.investigationTask ? Icons.check_circle_outline : Icons.visibility_outlined,
                        size: 12, color: taskColor),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(_action(z).toUpperCase(),
                          style: AppText.kicker(color: taskColor, size: 8.5, letterSpacing: .14)),
                    ),
                    Text(open ? 'LESS' : 'DETAILS',
                        style: AppText.kicker(color: AppColors.brass, size: 8.5, letterSpacing: .14)),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _zoneLine(IconData icon, Color color, String text, {bool bold = false}) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(padding: const EdgeInsets.only(top: 2), child: Icon(icon, size: 13, color: color)),
            const SizedBox(width: 9),
            Expanded(
              child: Text(text,
                  style: AppText.sans(
                      size: 12.5,
                      color: AppColors.ink,
                      weight: bold ? FontWeight.w600 : FontWeight.w400,
                      height: 1.4)),
            ),
          ],
        ),
      );

  /// FR3.4's badge, saying only what is true.
  static String _action(SatelliteZone z) {
    if (z.investigationTask) {
      final who = z.assignedToName == null ? 'no manager yet' : z.assignedToName!;
      return 'Investigation task · ${z.taskStatus ?? 'open'} · $who';
    }
    if (z.confirmed) return z.actionTaken ?? 'Logged — no task raised';
    return 'Shown on the map only — no task raised';
  }
}

/// The server's limitations, folded away at the end of the article.
class _AboutMap extends StatefulWidget {
  final List<String> lines;
  const _AboutMap({required this.lines});

  @override
  State<_AboutMap> createState() => _AboutMapState();
}

class _AboutMapState extends State<_AboutMap> {
  bool open = false;

  @override
  Widget build(BuildContext context) {
    if (widget.lines.isEmpty) return const SizedBox.shrink();
    return Container(
      decoration: BoxDecoration(color: AppColors.linen, border: Border.all(color: AppColors.line), borderRadius: _r),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: _r,
          onTap: () => setState(() => open = !open),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.info_outline, size: 14, color: AppColors.muted),
                    const SizedBox(width: 8),
                    Expanded(child: Text('About this map', style: AppText.sans(size: 12.5, color: AppColors.moss, weight: FontWeight.w600))),
                    Icon(open ? Icons.expand_less : Icons.expand_more, size: 18, color: AppColors.muted),
                  ],
                ),
                if (open)
                  for (final l in widget.lines)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(l, style: AppText.sans(size: 12, color: AppColors.muted, weight: FontWeight.w400, height: 1.5)),
                    ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  final Color tone;
  final Color wash;
  final String title;
  final List<String> lines;
  const _Notice({required this.tone, required this.wash, required this.title, required this.lines});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      decoration: BoxDecoration(
        color: wash,
        border: Border.all(color: tone.withOpacity(.35)),
        borderRadius: context.corners.br,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title.toUpperCase(), style: AppText.kicker(color: tone, size: 8.5, letterSpacing: .18)),
          const SizedBox(height: 6),
          for (final l in lines)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(l, style: AppText.sans(size: 12, color: tone, weight: FontWeight.w500, height: 1.5)),
            ),
        ],
      ),
    );
  }
}

class _ParcelChips extends StatelessWidget {
  final List<({String id, String name})> parcels;
  final String? selected;
  final ValueChanged<String> onSelect;
  const _ParcelChips({required this.parcels, required this.selected, required this.onSelect});

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final p in parcels)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: InkWell(
                onTap: () => onSelect(p.id),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    borderRadius: context.corners.brSmall,
                    color: p.id == selected ? AppColors.forest : Colors.transparent,
                    border: Border.all(color: p.id == selected ? AppColors.forest : AppColors.line),
                  ),
                  child: Text(p.name.toUpperCase(),
                      style: AppText.kicker(
                          color: p.id == selected ? AppColors.cream : AppColors.muted,
                          size: 8.5, letterSpacing: .12)),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class SectionHeaderRowLite extends StatelessWidget {
  final String title;
  const SectionHeaderRowLite({super.key, required this.title});
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.only(bottom: 12),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.ink))),
      child: Text(title, style: AppText.serif(size: 22)),
    );
  }
}
