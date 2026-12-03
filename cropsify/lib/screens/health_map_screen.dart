import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/satellite_model.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/maps_link.dart';
import '../widgets/satellite_field_map.dart';
import 'satellite_fullscreen_screen.dart';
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
  const HealthMapScreen({super.key, this.parcelId});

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
          lines: [error!, 'Pull down to try again.'],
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

    final limits = _Notice(
      tone: h.limitations.length > 1 ? AppColors.clay : AppColors.muted,
      wash: h.limitations.length > 1 ? AppColors.clayWash : AppColors.linen,
      title: h.hasData ? 'What this map can and cannot show' : 'No satellite map yet',
      lines: h.limitations,
    );
    if (!h.hasData || scene == null) {
      return [limits, if (history.isNotEmpty) ...[const SizedBox(height: 24), _History(scenes: history)]];
    }

    return [
      Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(border: Border.all(color: AppColors.line), borderRadius: context.corners.br),
        child: Row(
          children: [
            Expanded(child: _layerBtn('Vegetation · NDVI', 'ndvi')),
            const SizedBox(width: 6),
            Expanded(child: _layerBtn('Moisture · NDMI', 'ndmi')),
          ],
        ),
      ),
      const SizedBox(height: 14),
      _fieldMap(h, scene),
      const SizedBox(height: 12),
      _Legend(layer: layer, health: h),
      const SizedBox(height: 18),
      Row(
        children: [
          Expanded(child: _stat('Mean NDVI', scene.ndviMean?.toStringAsFixed(2) ?? '—')),
          const SizedBox(width: 10),
          Expanded(child: _stat('Below ${h.stressedBelow.toStringAsFixed(2)}',
              scene.stressedPct == null ? '—' : '${scene.stressedPct!.round()}%')),
          const SizedBox(width: 10),
          Expanded(child: _stat('Cloud', scene.cloudPct == null ? '—' : '${scene.cloudPct!.round()}%')),
        ],
      ),
      const SizedBox(height: 18),
      limits,
      const SizedBox(height: 24),
      const SectionHeaderRowLite(title: 'Stressed zones'),
      if (h.zones.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Text(
            'No stressed patch large enough to act on in this pass.',
            style: AppText.sans(size: 12.5, color: AppColors.muted, weight: FontWeight.w400),
          ),
        ),
      ...h.zones.map((z) => _ZoneTile(zone: z)),
      if (history.isNotEmpty) ...[const SizedBox(height: 24), _History(scenes: history)],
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

  Widget _stat(String label, String value) => Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
        decoration: BoxDecoration(color: AppColors.card, border: Border.all(color: AppColors.line), borderRadius: context.corners.br),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label.toUpperCase(), style: AppText.kicker(size: 8, letterSpacing: .12)),
            const SizedBox(height: 6),
            Text(value, style: AppText.serif(size: 20)),
          ],
        ),
      );

  Widget _layerBtn(String label, String id) {
    final on = layer == id;
    return InkWell(
      onTap: () => setState(() => layer = id),
      child: Container(
        height: 38,
        decoration: BoxDecoration(color: on ? AppColors.forest : Colors.transparent, borderRadius: context.corners.brSmall),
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

class _ZoneTile extends StatelessWidget {
  final SatelliteZone zone;
  const _ZoneTile({required this.zone});

  @override
  Widget build(BuildContext context) {
    final z = zone;
    final muted = AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 2),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Zone ${z.zoneNo}', style: AppText.serif(size: 18)),
              Text(z.severity.toUpperCase(),
                  style: AppText.kicker(color: z.severityColor, size: 8.5, letterSpacing: .18)),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 14,
            runSpacing: 4,
            children: [
              Text(z.areaLabel, style: muted),
              Text.rich(TextSpan(style: muted, children: [
                const TextSpan(text: 'NDVI '),
                TextSpan(text: z.meanNdvi.toStringAsFixed(2),
                    style: TextStyle(color: z.severityColor, fontWeight: FontWeight.w600)),
                if (z.restMeanNdvi != null) TextSpan(text: ' vs ${z.restMeanNdvi!.toStringAsFixed(2)} around it'),
              ])),
              if (z.ndviDropPct != null && z.ndviDropPct! > 0)
                Text('down ${z.ndviDropPct!.round()}% since ${z.prevAcquiredOn}', style: muted),
            ],
          ),
          const SizedBox(height: 6),
          Text(z.causeLabel, style: AppText.sans(size: 12.5, color: AppColors.ink, weight: FontWeight.w500)),
          const SizedBox(height: 4),
          Text(z.confirmation, style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400, height: 1.4)),
          const SizedBox(height: 10),
          Row(
            children: [
              Icon(z.investigationTask ? Icons.check_circle_outline : Icons.visibility_outlined,
                  size: 12, color: z.investigationTask ? AppColors.moss : AppColors.brassDeep),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  _action(z).toUpperCase(),
                  style: AppText.kicker(
                      color: z.investigationTask ? AppColors.moss : AppColors.brassDeep,
                      size: 8.5, letterSpacing: .14),
                ),
              ),
              if (z.mapsUrl.isNotEmpty)
                InkWell(
                  onTap: () => openMapsLink(context, z.mapsUrl),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                    child: Text('OPEN IN MAPS',
                        style: AppText.kicker(color: AppColors.brass, size: 8.5, letterSpacing: .14)),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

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

class _History extends StatelessWidget {
  final List<SatelliteScene> scenes;
  const _History({required this.scenes});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeaderRowLite(title: 'Every pass'),
        ...scenes.take(12).map((s) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 7),
              child: Row(
                children: [
                  SizedBox(
                    width: 86,
                    child: Text(s.acquiredOn,
                        style: AppText.sans(size: 11.5, color: AppColors.ink, weight: FontWeight.w500)),
                  ),
                  Expanded(
                    child: s.isCloudy || s.ndviMean == null
                        ? Text('${s.cloudPct?.round() ?? '?'}% cloud — field not visible',
                            style: AppText.sans(size: 11, color: AppColors.faint, weight: FontWeight.w400))
                        : ProgressLine(
                            pct: s.ndviMean!.clamp(0.0, 1.0),
                            color: s.ndviMean! < 0.4 ? ndviLow : ndviFair,
                            track: const Color(0xFFE7E1D3),
                            thickness: 3,
                          ),
                  ),
                  const SizedBox(width: 10),
                  SizedBox(
                    width: 34,
                    child: Text(s.isCloudy || s.ndviMean == null ? '—' : s.ndviMean!.toStringAsFixed(2),
                        textAlign: TextAlign.right,
                        style: AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w500)),
                  ),
                ],
              ),
            )),
      ],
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
