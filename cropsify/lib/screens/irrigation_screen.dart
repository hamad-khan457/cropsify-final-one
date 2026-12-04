import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/irrigation_model.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import '../widgets/common.dart' show showToast;
import '../widgets/manager_ui.dart';

/// The irrigation plan (M1 FE-9): the parcel's water balance carried through the
/// seven-day forecast — the day the crop will be short, how much to put on, and
/// how the season's calendar waterings compare.
///
/// Everything shown is the server's (`GET /weather/parcels/:id/irrigation`).
/// "Add to calendar" sends only the chosen day; the server recomputes the
/// amount and assigns the watering to the parcel's manager.
class IrrigationScreen extends StatefulWidget {
  final String? parcelId;
  const IrrigationScreen({super.key, this.parcelId});

  @override
  State<IrrigationScreen> createState() => _IrrigationScreenState();
}

class _IrrigationScreenState extends State<IrrigationScreen> {
  String? parcelId;
  IrrigationPlan? plan;
  bool loading = false;
  bool scheduling = false;
  String? error;

  @override
  void initState() {
    super.initState();
    final choices = context.read<AppState>().parcelChoices;
    parcelId = widget.parcelId ?? (choices.isNotEmpty ? choices.first.id : null);
    if (parcelId != null) WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final id = parcelId;
    if (id == null) return;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final p = await context.read<AppState>().irrigationPlan(id);
      // A slow answer for a parcel the user has already switched away from.
      if (mounted && id == parcelId) setState(() => plan = p);
    } on AppException catch (e) {
      if (mounted && id == parcelId) setState(() => error = e.message);
    } finally {
      if (mounted && id == parcelId) setState(() => loading = false);
    }
  }

  void _select(String id) {
    if (id == parcelId) return;
    setState(() {
      parcelId = id;
      plan = null;
    });
    _load();
  }

  Future<void> _schedule(IrrigationDay day) async {
    final id = parcelId;
    if (id == null) return;
    setState(() => scheduling = true);
    try {
      final r = await context.read<AppState>().scheduleIrrigation(id, date: day.date);
      if (!mounted) return;
      showToast(
          context,
          r.created
              ? 'Irrigation for ${day.label} added and assigned to the parcel manager'
              : 'The calendar watering and its task moved to ${day.label}');
      await _load();
    } on AppException catch (e) {
      if (mounted) showToast(context, e.errorFor('date') ?? e.errorFor('parcelId') ?? e.message);
    } finally {
      if (mounted) setState(() => scheduling = false);
    }
  }

  String? get _parcelName {
    for (final c in context.read<AppState>().parcelChoices) {
      if (c.id == parcelId) return c.name;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final choices = context.watch<AppState>().parcelChoices;
    final p = plan;

    return MPage(
      title: 'Irrigation plan',
      onRefresh: _load,
      actions: [
        if (loading)
          const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: MColors.forest)),
      ],
      bottom: p != null && p.ok && p.next != null
          ? MPrimaryButton(
              label: 'Add to calendar & assign · ${p.next!.label}',
              icon: Icons.event_available_outlined,
              loading: scheduling,
              onTap: scheduling ? null : () => _schedule(p.next!),
            )
          : null,
      children: [
        if (choices.length > 1) _switcher(choices),
        if (parcelId == null)
          const MEmptyState(
            icon: Icons.water_drop_outlined,
            tone: MTone.slate,
            message: 'No parcel to plan for yet. Irrigation planning needs a parcel with a running crop season.',
          ),
        if (error != null) MBanner(error!, kind: MBannerKind.error, actionLabel: 'Retry', onAction: _load),
        if (p != null && !p.ok) MBanner(p.message ?? 'No irrigation plan for this parcel yet.'),
        if (p != null && p.ok) ...[
          _stats(p),
          _summary(p),
          if (p.satellite != null) _satellite(p.satellite!),
          const MSectionLabel('This week'),
          _listCard([for (final d in p.days) _dayRow(d)]),
          if (p.calendar.isNotEmpty) ...[
            const MSectionLabel('On the calendar'),
            _listCard([for (final c in p.calendar) _calendarRow(c)]),
          ],
          if (p.limitations.isNotEmpty || p.basis != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final l in p.limitations) _small('• $l'),
                  if (p.basis != null) _small(p.basis!),
                ],
              ),
            ),
        ],
      ],
    );
  }

  // ── Pieces ───────────────────────────────────────────────────────────────

  Widget _switcher(List<ParcelChoice> choices) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none,
        child: Row(
          children: [
            for (final c in choices) ...[
              MChoiceChip(label: c.name, selected: c.id == parcelId, onTap: () => _select(c.id)),
              const SizedBox(width: 8),
            ],
          ],
        ),
      );

  /// Two small tiles: how much of the root zone's easy water is used, and the
  /// rain forecast over the plan's days.
  Widget _stats(IrrigationPlan p) {
    final rain = p.days.fold<double>(0, (sum, d) => sum + (d.rainMm ?? 0));
    final used = p.depletionMm != null && p.readilyAvailableMm != null && p.readilyAvailableMm! > 0
        ? (p.depletionMm! / p.readilyAvailableMm! * 100).round()
        : null;
    Widget tile(String label, String value) => Expanded(
          child: MCard(
            radius: MShape.tile,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
                Text(value, style: MText.figure(size: 20).copyWith(height: 1.4)),
              ],
            ),
          ),
        );
    return Row(children: [
      tile('Root-zone water used', used == null ? '—' : '$used%'),
      const SizedBox(width: 10),
      tile('Rain, next ${p.days.length} days', '${rain.round()} mm'),
    ]);
  }

  Widget _summary(IrrigationPlan p) {
    final next = p.next;
    final hold = p.days.where((d) => d.action == 'hold_for_rain').firstOrNull;
    final short = p.days.where((d) => d.action == 'short').firstOrNull;
    final String headline;
    final String detail;
    final MTone tone;
    if (next != null) {
      final w = next.water;
      headline = 'Irrigate ${next.label}';
      detail = 'About ${_mm(w?.grossMm)} mm (${w?.grossInches?.toStringAsFixed(1) ?? '—'} in)'
          '${w?.volumeM3 != null ? ', ${w!.volumeM3!.round()} m³ over the parcel' : ''}. ${next.reason}';
      tone = MTone.slate;
    } else if (short != null) {
      headline = 'Short of water from ${short.label}';
      detail = short.reason;
      tone = MTone.clay;
    } else if (hold != null) {
      headline = 'Hold irrigation';
      detail = hold.reason;
      tone = MTone.amber;
    } else {
      headline = 'No irrigation needed';
      detail = 'Nothing to do in the next ${p.days.length} days.';
      tone = MTone.leaf;
    }
    return MCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MIconBadge(Icons.water_drop_outlined, tone: tone),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text([_parcelName, p.crop].whereType<String>().join(' · '), style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
                Text(headline, style: MText.cardTitle()),
                const SizedBox(height: 2),
                Text(detail, style: MText.secondary(color: MColors.body)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _satellite(SatelliteMoisture s) => MBanner(
        s.note,
        kind: s.agrees == false ? MBannerKind.warning : MBannerKind.info,
        icon: Icons.satellite_alt_outlined,
      );

  Widget _listCard(List<Widget> rows) => MCard(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
        child: Column(
          children: [
            for (var i = 0; i < rows.length; i++)
              Container(
                decoration: i == 0
                    ? null
                    : const BoxDecoration(border: Border(top: BorderSide(color: MColors.skeleton))),
                child: rows[i],
              ),
          ],
        ),
      );

  static const _actionText = {
    'irrigate': 'Water',
    'watch': 'Watch',
    'hold_for_rain': 'Hold for rain',
    'short': 'Short',
    'none': 'Skip',
  };

  MTone _tone(String action) => switch (action) {
        'irrigate' => MTone.slate,
        'watch' => MTone.amber,
        'hold_for_rain' => MTone.slate,
        'short' => MTone.clay,
        _ => MTone.neutral,
      };

  Widget _dayRow(IrrigationDay d) {
    final String title;
    if (d.water != null) {
      title = 'Water · ${_mm(d.water!.grossMm)} mm';
    } else if ((d.rainMm ?? 0) > 0) {
      title = '${_actionText[d.action] ?? d.action} · ${d.rainMm!.toStringAsFixed(d.rainMm! < 10 ? 1 : 0)} mm rain';
    } else {
      title = _actionText[d.action] ?? d.action;
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        children: [
          SizedBox(
            width: 64,
            child: Text(_capitalise(d.label), style: MText.secondary(color: MColors.ink, weight: FontWeight.w600)),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: MText.body(weight: FontWeight.w500).copyWith(fontSize: 14)),
                if (d.action != 'none') Text(d.reason, style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          MPill(_actionText[d.action] ?? d.action, tone: _tone(d.action)),
        ],
      ),
    );
  }

  Widget _calendarRow(CalendarIrrigation c) {
    final verdict = switch (c.verdict) {
      'keep' => 'Keep',
      'move' => 'Move to ${c.suggestedDate}',
      'later' => 'Can wait',
      'confirm' => 'Did it happen?',
      _ => c.verdict,
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        children: [
          const MIconBadge(Icons.calendar_month_outlined, tone: MTone.slate),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${c.title} · ${c.scheduledDate}', style: MText.body(weight: FontWeight.w500).copyWith(fontSize: 14)),
                Text(c.reason, style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          MPill(verdict, tone: c.verdict == 'keep' ? MTone.leaf : MTone.amber),
        ],
      ),
    );
  }

  Widget _small(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Text(text, style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
      );

  static String _mm(double? v) => v == null ? '—' : v.round().toString();

  static String _capitalise(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
}
