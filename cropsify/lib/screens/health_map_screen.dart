import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/satellite_model.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import '../widgets/manager_ui.dart';
import '../widgets/maps_link.dart';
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
                child: SizedBox(
                    width: 26, height: 26, child: CircularProgressIndicator(strokeWidth: 1.8, color: MColors.forest)),
              ),
            ),
          for (final w in _body(h, scene)) Padding(padding: const EdgeInsets.only(bottom: 12), child: w),
        ],
      );
    }

    return MPage(
      title: 'Crop-health map',
      onRefresh: _load,
      actions: [
        if (loading)
          const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: MColors.forest)),
      ],
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            scene == null
                ? (parcelName ?? 'Sentinel-2 satellite')
                : '${parcelName ?? 'Parcel'} · pass of ${scene.acquiredOn}${h?.stale == true ? ' · out of date' : ''}',
            style: MText.secondary(color: h?.stale == true ? MColors.clay : MColors.muted),
          ),
        ),
        if (parcels.length > 1)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            child: Row(
              children: [
                for (final p in parcels) ...[
                  MChoiceChip(label: p.name, selected: p.id == parcelId, onTap: () => _select(p.id)),
                  const SizedBox(width: 8),
                ],
              ],
            ),
          ),
        ..._body(h, scene),
      ],
    );
  }

  List<Widget> _body(SatelliteHealth? h, SatelliteScene? scene) {
    if (error != null && proOnly) {
      final isOwner = context.read<AppState>().role == 'landowner';
      return [
        MEmptyState(
          icon: Icons.satellite_alt_outlined,
          tone: MTone.brass,
          message: isOwner
              ? 'Satellite monitoring is part of Cropsify Pro. Upgrade to see crop health for every parcel, '
                  'with automatic alerts.'
              : 'The landowner’s plan does not include satellite monitoring.',
          actions: [
            if (isOwner)
              MSecondaryButton(
                label: 'See plans',
                compact: true,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const SettingsDetailScreen(title: 'Billing & plan')),
                ),
              ),
          ],
        ),
      ];
    }
    if (error != null) {
      return [
        // The server's own reason, not a guess: "Parcel not found" is a
        // different fix from a dropped connection.
        MBanner('Could not load the satellite data.\n${error!}',
            kind: MBannerKind.error, actionLabel: 'Retry', onAction: _load),
      ];
    }
    if (parcelId == null && !loading) {
      return [
        const MEmptyState(
          icon: Icons.layers_outlined,
          message: 'No parcel to show. Add a parcel and draw its boundary — monitoring starts on the next run.',
        ),
      ];
    }
    if (h == null) return const [];

    final limits = h.limitations.isEmpty
        ? null
        : _Notice(
            warn: h.limitations.length > 1,
            title: h.hasData ? 'What this map can and cannot show' : 'No satellite map yet',
            lines: h.limitations,
          );
    if (!h.hasData || scene == null) {
      return [
        limits ?? const MBanner('No satellite map yet.'),
        if (history.isNotEmpty) _History(scenes: history),
      ];
    }

    return [
      MSegmented<String>(
        options: const ['ndvi', 'ndmi'],
        value: layer,
        label: (l) => l == 'ndvi' ? 'Vegetation (NDVI)' : 'Moisture (NDMI)',
        onChanged: (l) => setState(() => layer = l),
      ),
      _fieldMap(h, scene),
      _Legend(layer: layer, health: h),
      Row(
        children: [
          Expanded(child: _stat('Mean NDVI', scene.ndviMean?.toStringAsFixed(2) ?? '—')),
          const SizedBox(width: 10),
          Expanded(
            child: _stat('Below ${h.stressedBelow.toStringAsFixed(2)}',
                scene.stressedPct == null ? '—' : '${scene.stressedPct!.round()}%'),
          ),
          const SizedBox(width: 10),
          Expanded(child: _stat('Cloud', scene.cloudPct == null ? '—' : '${scene.cloudPct!.round()}%')),
        ],
      ),
      _report(SatelliteReport.from(h, history)),
      MSectionLabel('Stressed zones · ${h.zones.length}'),
      if (h.zones.isEmpty)
        const MEmptyState(icon: Icons.check, message: 'No stressed patch large enough to act on in this pass.'),
      for (final z in h.zones) _ZoneTile(zone: z),
      if (limits != null) limits,
      if (history.isNotEmpty) _History(scenes: history),
    ];
  }

  /// What changed since the last clear pass and what to do about it, worded
  /// from the server's figures by [SatelliteReport].
  Widget _report(SatelliteReport r) {
    Color toneColor(ChangeTone t) => switch (t) {
          ChangeTone.better => MColors.forest,
          ChangeTone.worse => MColors.clay,
          ChangeTone.same => MColors.muted,
        };
    IconData toneIcon(ChangeTone t) => switch (t) {
          ChangeTone.better => Icons.trending_up,
          ChangeTone.worse => Icons.trending_down,
          ChangeTone.same => Icons.trending_flat,
        };
    return MCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(r.headline, style: MText.cardTitle()),
          const SizedBox(height: 6),
          Text(r.lede, style: MText.secondary()),
          if (r.changes.isNotEmpty) ...[
            const SizedBox(height: 12),
            for (final c in r.changes)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(toneIcon(c.tone), size: 18, color: toneColor(c.tone)),
                    const SizedBox(width: 8),
                    Expanded(child: Text(c.text, style: MText.body())),
                  ],
                ),
              ),
          ],
          const SizedBox(height: 12),
          Text('What to do', style: MText.label()),
          for (var i = 0; i < r.actions.length; i++)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  MPill('${i + 1}', tone: MTone.leaf),
                  const SizedBox(width: 8),
                  Expanded(child: Text(r.actions[i], style: MText.body())),
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// The pass over the real satellite photo; a tap opens it full screen.
  Widget _fieldMap(SatelliteHealth h, SatelliteScene scene) {
    if (scene.pixels.isEmpty) {
      return const MBanner('The per-pixel map was not sent; the figures below are from the pass.');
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
    return ClipRRect(
      borderRadius: MShape.r(28),
      child: SizedBox(
        height: 340,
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
            Positioned(
              top: 14,
              right: 14,
              child: Material(
                color: Colors.white,
                shape: const StadiumBorder(),
                elevation: 3,
                child: InkWell(
                  customBorder: const StadiumBorder(),
                  onTap: open,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.open_in_full, size: 16, color: MColors.ink),
                      const SizedBox(width: 6),
                      Text('Full screen', style: MText.button(color: MColors.ink, size: 14)),
                    ]),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _stat(String label, String value) => MCard(
        radius: MShape.tile,
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
            Text(value, style: MText.figure(size: 20).copyWith(height: 1.4)),
          ],
        ),
      );
}

class _Legend extends StatelessWidget {
  final String layer;
  final SatelliteHealth health;
  const _Legend({required this.layer, required this.health});

  @override
  Widget build(BuildContext context) {
    final colors = layer == 'ndmi'
        ? const [ndviDeep, ndviLow, ndviMid, ndmiWet, ndmiWetter]
        : const [ndviDeep, ndviLow, ndviMid, ndviFair, ndviGood];
    return MCard(
      radius: MShape.tile,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Container(
                  height: 10,
                  decoration: BoxDecoration(
                    borderRadius: MShape.r(99),
                    gradient: LinearGradient(colors: colors),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Text(layer == 'ndmi' ? 'Dry → Moist' : 'Stressed → Healthy',
                  style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            layer == 'ndmi'
                ? 'Canopy moisture. Below zero with low NDVI is the water-stress signature.'
                : 'Low NDVI is bare soil as well as stressed crop — a zone is only acted on when it stands '
                    'out from the rest of the field or fell since the last pass '
                    '(stressed below ${health.stressedBelow.toStringAsFixed(1)}, healthy from '
                    '${health.healthyFrom.toStringAsFixed(1)}).',
            style: MText.pill(color: MColors.muted, weight: FontWeight.w400),
          ),
        ],
      ),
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
    final tone = MTone(z.severityColor.withOpacity(.14), z.severityColor);
    return MCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: tone.bg, borderRadius: MShape.r(14)),
                child: Text('${z.zoneNo}', style: MText.body(color: tone.fg, weight: FontWeight.w600)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Zone ${z.zoneNo}', style: MText.body(weight: FontWeight.w600)),
                    Text(z.areaLabel, style: MText.secondary()),
                  ],
                ),
              ),
              MPill(_capitalise(z.severity), tone: tone),
            ],
          ),
          const SizedBox(height: 10),
          Text.rich(TextSpan(style: MText.secondary(), children: [
            const TextSpan(text: 'NDVI '),
            TextSpan(
                text: z.meanNdvi.toStringAsFixed(2),
                style: TextStyle(color: z.severityColor, fontWeight: FontWeight.w600)),
            if (z.restMeanNdvi != null) TextSpan(text: ' vs ${z.restMeanNdvi!.toStringAsFixed(2)} around it'),
            if (z.ndviDropPct != null && z.ndviDropPct! > 0)
              TextSpan(text: ' · down ${z.ndviDropPct!.round()}% since ${z.prevAcquiredOn}'),
          ])),
          const SizedBox(height: 6),
          Text(z.causeLabel, style: MText.body(weight: FontWeight.w500).copyWith(fontSize: 14)),
          Text(z.confirmation, style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
          const SizedBox(height: 10),
          MMeta(
            z.investigationTask ? Icons.check_circle_outline : Icons.visibility_outlined,
            _action(z),
            color: z.investigationTask ? MColors.forest : MColors.brassDeep,
          ),
          if (z.mapsUrl.isNotEmpty) ...[
            const SizedBox(height: 10),
            MSecondaryButton(
              label: 'Open in Maps',
              icon: Icons.place_outlined,
              compact: true,
              onTap: () => openMapsLink(context, z.mapsUrl),
            ),
          ],
        ],
      ),
    );
  }

  static String _capitalise(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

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
    return MCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Every pass', style: MText.body(weight: FontWeight.w600).copyWith(fontSize: 16)),
          const SizedBox(height: 8),
          ...scenes.take(12).map((s) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    SizedBox(width: 92, child: Text(s.acquiredOn, style: MText.secondary(color: MColors.ink))),
                    Expanded(
                      child: s.isCloudy || s.ndviMean == null
                          ? Text('${s.cloudPct?.round() ?? '?'}% cloud — field not visible',
                              style: MText.pill(color: MColors.muted, weight: FontWeight.w400))
                          : ClipRRect(
                              borderRadius: MShape.r(99),
                              child: LinearProgressIndicator(
                                value: s.ndviMean!.clamp(0.0, 1.0),
                                minHeight: 6,
                                backgroundColor: MColors.track,
                                color: s.ndviMean! < 0.4 ? ndviLow : ndviFair,
                              ),
                            ),
                    ),
                    const SizedBox(width: 10),
                    SizedBox(
                      width: 36,
                      child: Text(s.isCloudy || s.ndviMean == null ? '—' : s.ndviMean!.toStringAsFixed(2),
                          textAlign: TextAlign.right, style: MText.secondary()),
                    ),
                  ],
                ),
              )),
        ],
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  final bool warn;
  final String title;
  final List<String> lines;
  const _Notice({required this.warn, required this.title, required this.lines});

  @override
  Widget build(BuildContext context) {
    return MBanner(
      [title, ...lines].join('\n'),
      kind: warn ? MBannerKind.warning : MBannerKind.info,
    );
  }
}

/// A heading for a group on the weather and satellite screens.
class SectionHeaderRowLite extends StatelessWidget {
  final String title;
  const SectionHeaderRowLite({super.key, required this.title});
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 6, 4, 8),
      child: Text(title, style: MText.label()),
    );
  }
}
