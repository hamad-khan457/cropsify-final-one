import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/farm_models.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import '../widgets/manager_ui.dart';


/// Past weather for one parcel (FR8.6), up to two years, and the parcel's
/// recorded seasons beside the weather they grew in (FE-3).
///
/// Two questions it answers:
///   * *this season vs normal* — "40% less rain than the last two Rabi seasons"
///     is when a landowner budgets for more tube-well irrigation;
///   * *was a poor harvest the weather or the field?* — a season's rain and heat
///     beside its yield, so a manager is not blamed for a drought.
///
/// Every figure is computed on the server; this screen only draws it. Days from
/// our own readings rather than the archive are thinner records, and a season
/// with too few recorded days says so instead of being compared.
class WeatherHistoryScreen extends StatefulWidget {
  final String parcelId;
  final String parcelName;

  const WeatherHistoryScreen({
    super.key,
    required this.parcelId,
    required this.parcelName,
  });

  @override
  State<WeatherHistoryScreen> createState() => _WeatherHistoryScreenState();
}

/// The periods offered, in days back from today. The server caps at two years.
const _periods = <(String, int)>[
  ('30 days', 30),
  ('3 months', 91),
  ('1 year', 365),
  ('2 years', 730),
];

class _WeatherHistoryScreenState extends State<WeatherHistoryScreen> {
  int periodDays = 365;
  WeatherHistory? history;
  bool loading = true;
  String? error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final days = periodDays;
    setState(() {
      loading = true;
      error = null;
    });
    final from = DateTime.now().subtract(Duration(days: days));
    try {
      final h = await context.read<AppState>().weatherHistory(
            widget.parcelId,
            from: _iso(from),
          );
      if (!mounted || days != periodDays) return;
      setState(() => history = h);
    } on AppException catch (e) {
      if (mounted && days == periodDays) setState(() => error = e.message);
    } finally {
      if (mounted && days == periodDays) setState(() => loading = false);
    }
  }

  void _pick(int days) {
    if (days == periodDays) return;
    setState(() => periodDays = days);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final h = history;
    return Scaffold(
      backgroundColor: MColors.page,
      body: SafeArea(
        child: Column(
          children: [
            MTopBar(
              title: 'Weather history',
              actions: [
                if (loading)
                  const SizedBox(
                      width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: MColors.forest)),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(MShape.gutter + 4, 0, MShape.gutter, 8),
              child: Row(children: [
                const Icon(Icons.place_outlined, size: 16, color: MColors.muted),
                const SizedBox(width: 6),
                Expanded(child: Text(widget.parcelName, style: MText.secondary())),
              ]),
            ),
            _periodChips(),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _load,
                color: MColors.forest,
                child: ListView(
                  padding: mPagePadding,
                  physics: const AlwaysScrollableScrollPhysics(),
                  children: [
                    if (error != null) MBanner(error!, kind: MBannerKind.error),
                    if (h != null && h.daysRecorded == 0)
                      const MEmptyState(
                        icon: Icons.cloud_off_rounded,
                        compact: true,
                        message: 'No weather on record for this period yet. History is filled from the weather '
                            'archive for parcels with a drawn boundary, a few times a day.',
                      ),
                    if (h != null && h.thisSeason != null) ...[
                      _thisSeason(h.thisSeason!),
                      mGap,
                    ],
                    if (h != null && h.daysRecorded > 0) ...[
                      _totals(h),
                      mGap,
                      MSectionLabel(periodDays <= 31 ? 'Daily rain' : 'Monthly rain', strong: true),
                      const SizedBox(height: 8),
                      MCard(child: periodDays <= 31 ? _dailyBars(h.days) : _monthlyBars(h.months)),
                    ],
                    if (h != null) ...[
                      mGap,
                      const MSectionLabel('Seasons and yield', strong: true),
                      const SizedBox(height: 8),
                      if (h.seasons.isEmpty)
                        const MEmptyState(
                          icon: Icons.agriculture_outlined,
                          compact: true,
                          message: "No past seasons recorded for this parcel. Add them under the parcel's "
                              'cultivation history to compare each harvest with the weather it grew in.',
                        )
                      else
                        MCard(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                          child: Column(children: [
                            for (var i = 0; i < h.seasons.length; i++)
                              _seasonRow(h.seasons[i], last: i == h.seasons.length - 1),
                          ]),
                        ),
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

  // ── Period ───────────────────────────────────────────────────────────────

  Widget _periodChips() => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(MShape.gutter, 0, MShape.gutter, 8),
        child: Row(children: [
          for (final (label, days) in _periods) ...[
            MChoiceChip(label: label, selected: days == periodDays, onTap: () => _pick(days)),
            const SizedBox(width: 8),
          ],
        ]),
      );

  // ── This season against normal ───────────────────────────────────────────

  Widget _thisSeason(ThisSeason s) {
    final diff = s.rainDiffPct;
    final headline = diff == null
        ? '${s.rainMm.round()} mm of rain so far'
        : diff == 0
            ? 'Rain on par with the last ${s.comparedSeasons.length} seasons'
            : '${diff.abs()}% ${diff < 0 ? 'less' : 'more'} rain than normal';
    final dry = diff != null && diff <= -25;
    return MCard(
      color: MColors.hero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MPill('This ${_cap(s.season)} so far',
              tone: const MTone(Color(0x24FFFFFF), Colors.white), icon: Icons.water_drop_outlined),
          const SizedBox(height: 10),
          Text(headline, style: MText.pageTitle(color: Colors.white)),
          const SizedBox(height: 6),
          Text(
            diff == null
                ? 'Not enough recorded weather from earlier seasons to compare yet.'
                : '${s.rainMm.round()} mm since ${_short(s.from)}, against '
                    '${s.normalRainMm?.round() ?? '—'} mm on the same dates in '
                    '${s.comparedSeasons.join(' and ')}${_tempNote(s.tempDiffC)}.',
            style: MText.secondary(color: MColors.heroText),
          ),
          if (dry) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: const Color(0x24FFFFFF), borderRadius: MShape.r(MShape.field)),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Icon(Icons.warning_amber_rounded, size: 18, color: Colors.white),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('A dry season — budget for extra tube-well irrigation before the crop shows stress.',
                      style: MText.secondary(color: Colors.white, weight: FontWeight.w600)),
                ),
              ]),
            ),
          ],
        ],
      ),
    );
  }

  // ── Totals ───────────────────────────────────────────────────────────────

  Widget _totals(WeatherHistory h) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _stat(Icons.water_drop_rounded, '${h.rainMm.round()} mm', 'Rain'),
          const SizedBox(width: 8),
          _stat(Icons.umbrella_rounded, '${h.rainyDays}', 'Rainy days'),
          const SizedBox(width: 8),
          _stat(Icons.thermostat_rounded, h.meanTempC == null ? '—' : '${h.meanTempC!.round()}°', 'Mean'),
          const SizedBox(width: 8),
          _stat(
              Icons.swap_vert_rounded,
              h.maxTempC == null || h.minTempC == null ? '—' : '${h.minTempC!.round()}–${h.maxTempC!.round()}°',
              'Range'),
        ],
      );

  Widget _stat(IconData icon, String value, String label) => Expanded(
        child: MCard(
          radius: MShape.tile,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
          child: Column(
            children: [
              Icon(icon, size: 18, color: MColors.forest),
              const SizedBox(height: 4),
              FittedBox(fit: BoxFit.scaleDown, child: Text(value, style: MText.body(weight: FontWeight.w700))),
              Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MText.pill(color: MColors.muted, weight: FontWeight.w400).copyWith(fontSize: 11)),
            ],
          ),
        ),
      );

  // ── Bars ─────────────────────────────────────────────────────────────────

  Widget _monthlyBars(List<HistoryMonth> months) {
    if (months.isEmpty) return const SizedBox.shrink();
    final top = months.map((m) => m.rainMm).fold<double>(0, math.max);
    return SizedBox(
      height: 168,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        reverse: true, // open on the most recent months
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: months
              .map((m) => _bar(
                    value: m.rainMm,
                    top: top,
                    label: _monthLabel(m.month),
                    sub: m.meanTempC == null ? '' : '${m.meanTempC!.round()}°',
                    width: 30,
                  ))
              .toList(),
        ),
      ),
    );
  }

  Widget _dailyBars(List<HistoryDay> days) {
    if (days.isEmpty) return const SizedBox.shrink();
    final oldestFirst = days.reversed.toList();
    final top = oldestFirst.map((d) => d.rainMm).fold<double>(0, math.max);
    return SizedBox(
      height: 168,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        reverse: true,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: oldestFirst
              .map((d) => _bar(
                    value: d.rainMm,
                    top: top,
                    label: d.day.length >= 10 ? d.day.substring(8, 10) : d.day,
                    sub: d.maxTempC == null ? '' : '${d.maxTempC!.round()}°',
                    width: 20,
                  ))
              .toList(),
        ),
      ),
    );
  }

  /// One rain bar: its height is its share of the period's wettest bar; the
  /// figure sits above it and the temperature under the label.
  Widget _bar({
    required double value,
    required double top,
    required String label,
    required String sub,
    required double width,
  }) {
    const maxH = 100.0;
    final h = top <= 0 ? 0.0 : (value / top) * maxH;
    return SizedBox(
      width: width + 8,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Text(value >= 1 ? '${value.round()}' : '',
              style: MText.pill(color: MColors.slate, weight: FontWeight.w600).copyWith(fontSize: 10)),
          const SizedBox(height: 2),
          Container(
            width: width,
            height: math.max(h, value > 0 ? 3 : 0),
            decoration: const BoxDecoration(
              color: Color(0xFF4A8FB0),
              borderRadius: BorderRadius.vertical(top: Radius.circular(6)),
            ),
          ),
          Container(width: width + 8, height: 1, color: MColors.line),
          const SizedBox(height: 4),
          Text(label, style: MText.pill(color: MColors.body).copyWith(fontSize: 10)),
          Text(sub, style: MText.pill(color: MColors.muted, weight: FontWeight.w400).copyWith(fontSize: 10)),
        ],
      ),
    );
  }

  // ── Seasons and yield ────────────────────────────────────────────────────

  Widget _seasonRow(HistorySeason s, {required bool last}) => Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          border: last ? null : const Border(bottom: BorderSide(color: MColors.skeleton)),
        ),
        child: Row(
          children: [
            const MIconBadge(Icons.agriculture_rounded, size: 36),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${s.cropName} · ${_cap(s.season)} ${s.year}',
                      style: MText.body(weight: FontWeight.w600).copyWith(fontSize: 14)),
                  const SizedBox(height: 2),
                  Text(
                    s.daysRecorded == 0
                        ? 'No weather on record for this season'
                        : [
                            '${s.rainMm?.round() ?? 0} mm rain',
                            if (s.meanTempC != null) 'mean ${s.meanTempC!.round()} °C',
                            if (!s.complete) 'only ${s.daysRecorded} days on record',
                          ].join(' · '),
                    style: MText.pill(color: s.complete ? MColors.forest : MColors.muted, weight: FontWeight.w400),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(s.yieldMds == null ? '—' : s.yieldMds!.toStringAsFixed(0),
                    style: MText.figure(size: 20, color: MColors.forest)),
                Text('mds / acre', style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
              ],
            ),
          ],
        ),
      );

  // ── Small parts ──────────────────────────────────────────────────────────

  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  /// '2026-03' -> 'MAR 26'.
  String _monthLabel(String ym) {
    final parts = ym.split('-');
    if (parts.length != 2) return ym;
    final m = int.tryParse(parts[1]) ?? 1;
    return '${_months[m - 1].toUpperCase()} ${parts[0].substring(2)}';
  }

  /// '2025-11-01' -> '1 Nov'.
  String _short(String iso) {
    final d = DateTime.tryParse(iso);
    return d == null ? iso : '${d.day} ${_months[d.month - 1]}';
  }

  String _iso(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  /// ' · 1.4 °C warmer' / ' · 0.8 °C cooler' / '' when no different.
  String _tempNote(double? diff) {
    if (diff == null || diff == 0) return '';
    return ' · ${diff.abs()} °C ${diff > 0 ? 'warmer' : 'cooler'}';
  }
}
