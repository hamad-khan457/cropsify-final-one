import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/farm_models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'health_map_screen.dart' show SectionHeaderRowLite;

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
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 4, 22, 12),
              child: Row(children: [
                BackSquareButton(onTap: () => Navigator.of(context).maybePop()),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Weather history', style: AppText.serif(size: 22)),
                      Text(widget.parcelName.toUpperCase(),
                          style: AppText.kicker(
                              color: AppColors.brass,
                              size: 9,
                              letterSpacing: .16)),
                    ],
                  ),
                ),
                if (loading)
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: AppColors.forest),
                  ),
              ]),
            ),
            _periodChips(),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _load,
                color: AppColors.forest,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(22, 12, 22, 26),
                  physics: const AlwaysScrollableScrollPhysics(),
                  children: [
                    if (error != null) _note(error!, error: true),
                    if (h != null && h.daysRecorded == 0)
                      _note('No weather on record for this period yet. History '
                          'is filled from the weather archive for parcels with a '
                          'drawn boundary, a few times a day.'),
                    if (h != null && h.thisSeason != null)
                      _thisSeason(h.thisSeason!),
                    if (h != null && h.daysRecorded > 0) ...[
                      const SizedBox(height: 18),
                      _totals(h),
                      const SizedBox(height: 22),
                      SectionHeaderRowLite(
                          title: periodDays <= 31 ? 'Daily rain' : 'Monthly rain'),
                      const SizedBox(height: 12),
                      periodDays <= 31 ? _dailyBars(h.days) : _monthlyBars(h.months),
                    ],
                    if (h != null) ...[
                      const SizedBox(height: 22),
                      const SectionHeaderRowLite(title: 'Seasons and yield'),
                      if (h.seasons.isEmpty)
                        _note('No past seasons recorded for this parcel. Add them '
                            'under the parcel\'s cultivation history to compare '
                            'each harvest with the weather it grew in.')
                      else
                        ...h.seasons.map(_seasonRow),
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

  Widget _periodChips() => SizedBox(
        height: 38,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 22),
          itemCount: _periods.length,
          separatorBuilder: (_, __) => const SizedBox(width: 8),
          itemBuilder: (_, i) {
            final (label, days) = _periods[i];
            final on = days == periodDays;
            return InkWell(
              onTap: () => _pick(days),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: on ? AppColors.forest : Colors.transparent,
                  border: Border.all(color: on ? AppColors.forest : AppColors.line),
                  borderRadius: context.corners.br,
                ),
                child: Text(label,
                    style: AppText.sans(
                        size: 12,
                        color: on ? AppColors.cream : AppColors.ink,
                        weight: FontWeight.w600)),
              ),
            );
          },
        ),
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
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: AppColors.forest, borderRadius: context.corners.br),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('THIS ${s.season.toUpperCase()} SO FAR',
              style: AppText.kicker(
                  color: AppColors.brass, size: 9, letterSpacing: .16)),
          const SizedBox(height: 8),
          Text(headline,
              style: AppText.serif(size: 22, color: AppColors.cream, height: 1.2)),
          const SizedBox(height: 8),
          Text(
            diff == null
                ? 'Not enough recorded weather from earlier seasons to compare yet.'
                : '${s.rainMm.round()} mm since ${_short(s.from)}, against '
                    '${s.normalRainMm?.round() ?? '—'} mm on the same dates in '
                    '${s.comparedSeasons.join(' and ')}${_tempNote(s.tempDiffC)}.',
            style: AppText.sans(
                size: 12,
                color: const Color(0xFFC7CFC3),
                weight: FontWeight.w400,
                height: 1.45),
          ),
          if (dry) ...[
            const SizedBox(height: 10),
            Text(
              'A dry season — budget for extra tube-well irrigation before the '
              'crop shows stress.',
              style: AppText.sans(
                  size: 12,
                  color: AppColors.brass,
                  weight: FontWeight.w600,
                  height: 1.45),
            ),
          ],
        ],
      ),
    );
  }

  // ── Totals ───────────────────────────────────────────────────────────────

  Widget _totals(WeatherHistory h) => Row(
        children: [
          _stat('${h.rainMm.round()} mm', 'Rain'),
          _stat('${h.rainyDays}', 'Rainy days'),
          _stat(h.meanTempC == null ? '—' : '${h.meanTempC!.round()}°', 'Mean'),
          _stat(
              h.maxTempC == null || h.minTempC == null
                  ? '—'
                  : '${h.minTempC!.round()}–${h.maxTempC!.round()}°',
              'Range'),
        ],
      );

  Widget _stat(String value, String label) => Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(value, style: AppText.serif(size: 20)),
            const SizedBox(height: 2),
            Text(label.toUpperCase(),
                style: AppText.kicker(size: 8.5, letterSpacing: .14)),
          ],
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
                    width: 34,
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
                    width: 24,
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
    const maxH = 104.0;
    final h = top <= 0 ? 0.0 : (value / top) * maxH;
    return SizedBox(
      width: width + 6,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Text(value >= 1 ? '${value.round()}' : '',
              style: AppText.sans(
                  size: 9, color: AppColors.slate, weight: FontWeight.w600)),
          const SizedBox(height: 2),
          Container(
            width: width,
            height: math.max(h, value > 0 ? 2 : 0),
            color: AppColors.slate,
          ),
          Container(width: width, height: 1, color: AppColors.ink),
          const SizedBox(height: 4),
          Text(label, style: AppText.kicker(size: 8, letterSpacing: .08)),
          Text(sub,
              style: AppText.sans(
                  size: 9, color: AppColors.faint, weight: FontWeight.w400)),
        ],
      ),
    );
  }

  // ── Seasons and yield ────────────────────────────────────────────────────

  Widget _seasonRow(HistorySeason s) => Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: AppColors.line))),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${s.cropName} · ${_cap(s.season)} ${s.year}',
                      style: AppText.sans(
                          size: 13, color: AppColors.ink, weight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  Text(
                    s.daysRecorded == 0
                        ? 'No weather on record for this season'
                        : [
                            '${s.rainMm?.round() ?? 0} mm rain',
                            if (s.meanTempC != null) 'mean ${s.meanTempC!.round()} °C',
                            if (!s.complete) 'only ${s.daysRecorded} days on record',
                          ].join(' · '),
                    style: AppText.sans(
                        size: 11.5,
                        color: s.complete ? AppColors.moss : AppColors.faint,
                        weight: FontWeight.w400),
                  ),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(s.yieldMds == null ? '—' : s.yieldMds!.toStringAsFixed(0),
                    style: AppText.serif(size: 20)),
                Text('MDS / ACRE', style: AppText.kicker(size: 8, letterSpacing: .12)),
              ],
            ),
          ],
        ),
      );

  // ── Small parts ──────────────────────────────────────────────────────────

  Widget _note(String text, {bool error = false}) => Container(
        padding: const EdgeInsets.all(14),
        margin: const EdgeInsets.only(top: 12),
        decoration: BoxDecoration(
            borderRadius: context.corners.br,
            border: Border.all(
                color: error ? const Color(0xFFE4CFC8) : AppColors.line)),
        child: Text(text,
            style: AppText.sans(
                size: 12,
                color: error ? AppColors.clay : AppColors.moss,
                weight: FontWeight.w400,
                height: 1.5)),
      );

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
