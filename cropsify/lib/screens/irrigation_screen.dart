import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/irrigation_model.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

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

    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            SubScreenHeader(
              title: 'Irrigation plan',
              trailing: loading
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.forest),
                    )
                  : null,
            ),
            if (choices.length > 1) _switcher(choices),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _load,
                color: AppColors.forest,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                  physics: const AlwaysScrollableScrollPhysics(),
                  children: [
                    if (parcelId == null)
                      _note('No parcel to plan for yet. Irrigation planning needs a parcel with a '
                          'running crop season.'),
                    if (error != null) _note(error!, tone: AppColors.clay),
                    if (p != null && !p.ok) _note(p.message ?? 'No irrigation plan for this parcel yet.'),
                    if (p != null && p.ok) ...[
                      _summary(p),
                      if (p.satellite != null) _satellite(p.satellite!),
                      const SizedBox(height: 22),
                      const SectionHeaderRow(title: 'This week'),
                      ...p.days.map(_dayRow),
                      if (p.calendar.isNotEmpty) ...[
                        const SizedBox(height: 22),
                        const SectionHeaderRow(title: 'On the calendar'),
                        ...p.calendar.map(_calendarRow),
                      ],
                      if (p.limitations.isNotEmpty) ...[
                        const SizedBox(height: 18),
                        ...p.limitations.map((l) => _small('• $l')),
                      ],
                      if (p.basis != null) ...[
                        const SizedBox(height: 10),
                        _small(p.basis!),
                      ],
                      if (p.next != null) ...[
                        const SizedBox(height: 18),
                        PrimaryButton(
                          label: 'Add to calendar & assign · ${p.next!.label}',
                          height: 54,
                          loading: scheduling,
                          onTap: scheduling ? null : () => _schedule(p.next!),
                        ),
                      ],
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Pieces ───────────────────────────────────────────────────────────────

  Widget _switcher(List<ParcelChoice> choices) => SizedBox(
        height: 44,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 22),
          itemCount: choices.length,
          separatorBuilder: (_, __) => const SizedBox(width: 8),
          itemBuilder: (_, i) {
            final c = choices[i];
            final on = c.id == parcelId;
            return InkWell(
              onTap: () => _select(c.id),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: on ? AppColors.forest : Colors.transparent,
                  border: Border.all(color: on ? AppColors.forest : AppColors.line),
                  borderRadius: BorderRadius.circular(3),
                ),
                child: Text(c.name,
                    style: AppText.sans(
                        size: 12, color: on ? AppColors.cream : AppColors.ink, weight: FontWeight.w600)),
              ),
            );
          },
        ),
      );

  Widget _summary(IrrigationPlan p) {
    final next = p.next;
    final hold = p.days.where((d) => d.action == 'hold_for_rain').firstOrNull;
    final short = p.days.where((d) => d.action == 'short').firstOrNull;
    final String headline;
    if (next != null) {
      final w = next.water;
      headline = 'Irrigate ${next.label} — about ${_mm(w?.grossMm)} mm '
          '(${w?.grossInches?.toStringAsFixed(1) ?? '—'} in)'
          '${w?.volumeM3 != null ? ', ${w!.volumeM3!.round()} m³ over the parcel' : ''}. ${next.reason}';
    } else if (short != null) {
      headline = 'Short of water from ${short.label}. ${short.reason}';
    } else if (hold != null) {
      headline = 'Hold irrigation — ${hold.reason}';
    } else {
      headline = 'No irrigation needed in the next ${p.days.length} days.';
    }
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(color: AppColors.card, border: Border.all(color: AppColors.line)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Kicker(['Recommendation', _parcelName, p.crop].whereType<String>().join(' · '), size: 8.5),
          const SizedBox(height: 10),
          Text(headline,
              style: AppText.sans(size: 13, color: AppColors.moss, weight: FontWeight.w400, height: 1.6)),
          if (p.depletionMm != null && p.readilyAvailableMm != null) ...[
            const SizedBox(height: 10),
            Text(
                'Root zone today: ${_mm(p.depletionMm)} of ${_mm(p.readilyAvailableMm)} mm of easily '
                'available water used.',
                style: AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400)),
          ],
        ],
      ),
    );
  }

  Widget _satellite(SatelliteMoisture s) => Container(
        margin: const EdgeInsets.only(top: 12),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
            border: Border.all(color: s.agrees == false ? const Color(0xFFE4CFC8) : AppColors.line)),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.satellite_alt_outlined,
                size: 16, color: s.agrees == false ? AppColors.clay : AppColors.slate),
            const SizedBox(width: 10),
            Expanded(
              child: Text(s.note,
                  style: AppText.sans(
                      size: 12,
                      color: s.agrees == false ? AppColors.clay : AppColors.moss,
                      weight: FontWeight.w400,
                      height: 1.5)),
            ),
          ],
        ),
      );

  static const _actionText = {
    'irrigate': 'Irrigate',
    'watch': 'Watch — getting dry',
    'hold_for_rain': 'Hold — rain expected',
    'short': 'Short of water',
    'none': 'No irrigation',
  };

  Color _dot(String action) => switch (action) {
        'irrigate' => AppColors.moss,
        'watch' => AppColors.amber,
        'hold_for_rain' => AppColors.slate,
        'short' => AppColors.clay,
        _ => AppColors.stone,
      };

  Widget _dayRow(IrrigationDay d) {
    final String note;
    if (d.water != null) {
      note = '${_mm(d.water!.grossMm)} mm';
    } else if ((d.rainMm ?? 0) > 0) {
      note = '${d.rainMm!.toStringAsFixed(d.rainMm! < 10 ? 1 : 0)} mm rain';
    } else {
      note = '—';
    }
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 2),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 74,
            child: Text(_capitalise(d.label), style: AppText.serif(size: 13, color: AppColors.brass)),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(shape: BoxShape.circle, color: _dot(d.action)),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_actionText[d.action] ?? d.action,
                    style: AppText.sans(size: 13, weight: FontWeight.w600)),
                if (d.action != 'none') ...[
                  const SizedBox(height: 3),
                  Text(d.reason,
                      style: AppText.sans(
                          size: 11, color: AppColors.muted, weight: FontWeight.w400, height: 1.4)),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          Text(note, style: AppText.sans(size: 10.5, color: AppColors.muted, weight: FontWeight.w400)),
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
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 2),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Expanded(
              child: Text('${c.title} · ${c.scheduledDate}',
                  style: AppText.sans(size: 12.5, weight: FontWeight.w600)),
            ),
            Text(verdict.toUpperCase(),
                style: AppText.kicker(
                    color: c.verdict == 'keep' ? AppColors.moss : AppColors.amber,
                    size: 8.5,
                    letterSpacing: .14)),
          ]),
          const SizedBox(height: 3),
          Text(c.reason,
              style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400, height: 1.4)),
        ],
      ),
    );
  }

  Widget _note(String text, {Color tone = AppColors.moss}) => Container(
        padding: const EdgeInsets.all(14),
        margin: const EdgeInsets.only(top: 16),
        decoration: BoxDecoration(
            border: Border.all(color: tone == AppColors.clay ? const Color(0xFFE4CFC8) : AppColors.line)),
        child: Text(text,
            style: AppText.sans(size: 12, color: tone, weight: FontWeight.w400, height: 1.5)),
      );

  Widget _small(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(text,
            style: AppText.sans(size: 10.5, color: AppColors.faint, weight: FontWeight.w400, height: 1.5)),
      );

  static String _mm(double? v) => v == null ? '—' : v.round().toString();

  static String _capitalise(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
}
