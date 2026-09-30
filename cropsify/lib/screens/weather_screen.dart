import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/farm_models.dart';
import '../data/sample_data.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'health_map_screen.dart' show SectionHeaderRowLite;

/// Weather for one parcel, served from the cache the backend polls every thirty
/// minutes — this screen never waits on a third party.
///
/// Three things it must be honest about, because the server is:
///   * a reading older than the staleness window is labelled, not passed off as
///     current (LI-7 concedes forecasts are approximate; presenting an old one
///     as "now" would turn that into a lie);
///   * a parcel that has never been polled says so, rather than drawing an empty
///     chart that reads as calm weather;
///   * a spray window carries its reasons — a manager told "Unsafe" with no
///     explanation sprays anyway.
class WeatherScreen extends StatefulWidget {
  /// Defaults to the landowner's first parcel when not given.
  final String? parcelId;
  const WeatherScreen({super.key, this.parcelId});

  @override
  State<WeatherScreen> createState() => _WeatherScreenState();
}

class _WeatherScreenState extends State<WeatherScreen> {
  ParcelWeather? weather;
  List<SprayWindow> windows = const [];
  String? parcelName;
  bool loading = true;
  String? error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final app = context.read<AppState>();

    final parcels = app.myParcels;
    final id = widget.parcelId ?? (parcels != null && parcels.isNotEmpty ? parcels.first.id : null);
    if (id == null) {
      // Signed out, or no parcels yet. The sample view stands in rather than an
      // error the user cannot act on.
      if (mounted) setState(() => loading = false);
      return;
    }

    if (mounted) setState(() => loading = true);
    try {
      final results = await Future.wait([
        app.weatherFor(id),
        app.sprayWindows(id),
      ]);
      if (!mounted) return;
      setState(() {
        weather = results[0] as ParcelWeather;
        windows = results[1] as List<SprayWindow>;
        parcelName = parcels?.firstWhere((p) => p.id == id, orElse: () => parcels.first).name;
        error = null;
      });
    } on AppException catch (e) {
      if (mounted) setState(() => error = e.message);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> _acknowledge(WeatherAlert alert) async {
    try {
      // FR8.8: the card stays up until somebody says they have seen it, and the
      // acknowledgement is stored server-side so it survives the app closing.
      await context.read<AppState>().acknowledgeWeatherAlert(alert.id);
      await _load();
      if (mounted) showToast(context, 'Alert acknowledged');
    } on AppException catch (e) {
      if (mounted) showToast(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final w = weather;
    final current = w?.current;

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
                Text('Weather & advisory', style: AppText.serif(size: 22)),
                const Spacer(),
                if (loading)
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.forest),
                  ),
              ]),
            ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _load,
                color: AppColors.forest,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                  physics: const AlwaysScrollableScrollPhysics(),
                  children: [
                    _currentCard(current),

                    // A parcel nobody has polled yet. Said plainly rather than
                    // shown as a forecast of nothing.
                    if (w != null && !w.hasData) _noDataNote(),
                    if (error != null) _errorNote(error!),

                    // Outstanding alerts, newest first, each with the field
                    // actions the server attached (FR8.9).
                    ...?w?.alerts.map(_alertCard),

                    const SizedBox(height: 22),
                    const SectionHeaderRowLite(title: 'Seven days'),
                    const SizedBox(height: 4),
                    _forecastStrip(w),

                    if (windows.isNotEmpty) ...[
                      const SizedBox(height: 18),
                      const SectionHeaderRowLite(title: 'Spray windows'),
                      const SizedBox(height: 4),
                      ...windows.map(_sprayRow),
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

  // ── Current conditions ───────────────────────────────────────────────────

  Widget _currentCard(WeatherReading? current) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 24),
      // `radial-gradient(circle at 84% 12%, rgba(169,140,75,.26),
      // transparent 54%)` at .5 opacity over the forest ground.
      decoration: BoxDecoration(
        color: AppColors.forest,
        gradient: RadialGradient(
          center: const Alignment(.68, -.76),
          radius: .9,
          colors: [AppColors.brass.withOpacity(.26 * .5), AppColors.forest],
          stops: const [0, 1],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text((parcelName ?? 'MULTAN').toUpperCase(),
                      style: AppText.kicker(
                          color: AppColors.brass, size: 9, letterSpacing: .2)),
                  const SizedBox(height: 6),
                  Text(
                    current?.tempC == null ? '—' : '${current!.tempC!.round()}°',
                    style: AppText.serif(size: 56, color: AppColors.cream, height: 1),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    current?.condition ?? 'No reading yet',
                    style: AppText.sans(
                        size: 13, color: const Color(0xFFC7CFC3), weight: FontWeight.w400),
                  ),

                  // The staleness label. Shown, never suppressed: a four-hour-old
                  // reading presented as "now" is worse than no reading.
                  if (current != null && current.stale) ...[
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        border: Border.all(color: AppColors.brass.withOpacity(.55)),
                      ),
                      child: Text(
                        'LAST READING ${_age(current.ageMinutes)} AGO',
                        style: AppText.kicker(
                            color: AppColors.brass, size: 8.5, letterSpacing: .16),
                      ),
                    ),
                  ],
                ],
              ),
              Icon(
                _iconFor(current?.condition),
                size: 42,
                color: AppColors.brass,
              ),
            ],
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              _stat(current?.humidityPct == null
                  ? 'Humidity —'
                  : 'Humidity ${current!.humidityPct}%'),
              const SizedBox(width: 22),
              _stat(current?.windKmh == null
                  ? 'Wind —'
                  : 'Wind ${current!.windKmh!.round()} km/h'),
              const SizedBox(width: 22),
              _stat(current?.uvIndex == null ? 'UV —' : 'UV ${current!.uvIndex!.round()}'),
            ],
          ),
        ],
      ),
    );
  }

  // ── Alerts ───────────────────────────────────────────────────────────────

  Widget _alertCard(WeatherAlert alert) {
    return Container(
      padding: const EdgeInsets.all(14),
      margin: const EdgeInsets.only(top: 16),
      decoration: BoxDecoration(
        color: const Color(0xFFF6E9E4),
        border: Border.all(color: const Color(0xFFE4CFC8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.warning_amber_outlined, size: 16, color: AppColors.clay),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      alert.isSevere
                          ? 'EXTREME WEATHER ALERT'
                          : '${alert.severity.toUpperCase()} — ${alert.forecastDate}',
                      style: AppText.kicker(
                          color: AppColors.clay, size: 9.5, letterSpacing: .16),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      alert.headline,
                      style: AppText.sans(
                          size: 12,
                          color: const Color(0xFF7A4A40),
                          weight: FontWeight.w600,
                          height: 1.5),
                    ),

                    // What to actually do about it. An alert without field
                    // actions is alarm, not advice.
                    ...alert.recommendations.map((r) => Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            '— $r',
                            style: AppText.sans(
                                size: 11.5,
                                color: const Color(0xFF7A4A40),
                                weight: FontWeight.w400,
                                height: 1.45),
                          ),
                        )),
                  ],
                ),
              ),
            ],
          ),
          if (!alert.isAcknowledged) ...[
            const SizedBox(height: 12),
            InkWell(
              onTap: () => _acknowledge(alert),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 9),
                alignment: Alignment.center,
                decoration: BoxDecoration(border: Border.all(color: AppColors.clay)),
                child: Text('I HAVE SEEN THIS',
                    style: AppText.kicker(
                        color: AppColors.clay, size: 9.5, letterSpacing: .18)),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _noDataNote() => Container(
        padding: const EdgeInsets.all(14),
        margin: const EdgeInsets.only(top: 16),
        decoration: BoxDecoration(border: Border.all(color: AppColors.line)),
        child: Text(
          'No weather has been recorded for this parcel yet. It is collected '
          'automatically once the parcel boundary is drawn.',
          style: AppText.sans(
              size: 12, color: AppColors.moss, weight: FontWeight.w400, height: 1.5),
        ),
      );

  Widget _errorNote(String message) => Container(
        padding: const EdgeInsets.all(14),
        margin: const EdgeInsets.only(top: 16),
        decoration: BoxDecoration(border: Border.all(color: const Color(0xFFE4CFC8))),
        child: Text(message,
            style: AppText.sans(
                size: 12, color: AppColors.clay, weight: FontWeight.w400, height: 1.5)),
      );

  // ── Forecast and spray windows ───────────────────────────────────────────

  Widget _forecastStrip(ParcelWeather? w) {
    // Before the first load, the sample strip keeps the screen looking like
    // itself rather than collapsing to an empty row.
    final days = w == null || w.forecast.isEmpty
        ? SampleData.forecast
            .map((f) => DailyForecast(
                  forecastDate: f.d,
                  maxC: f.t.toDouble(),
                  rainMm: f.rain ? 5 : 0,
                ))
            .toList()
        : w.forecast;

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Row(
        children: days.map((f) {
          final wet = f.rainMm > 0 || f.rainProbabilityPct >= 50;
          return Container(
            width: 58,
            margin: const EdgeInsets.only(right: 6),
            padding: const EdgeInsets.symmetric(vertical: 12),
            decoration: BoxDecoration(border: Border.all(color: AppColors.line)),
            child: Column(
              children: [
                Text(_dayLabel(f.forecastDate),
                    style: AppText.kicker(size: 9, letterSpacing: .1)),
                const SizedBox(height: 9),
                Container(
                  width: 5,
                  height: 5,
                  decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: wet ? AppColors.slate : Colors.transparent),
                ),
                const SizedBox(height: 9),
                Text(f.maxC == null ? '—' : '${f.maxC!.round()}°',
                    style: AppText.serif(
                        size: 18, color: wet ? AppColors.slate : AppColors.ink)),
              ],
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _sprayRow(SprayWindow w) => Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: AppColors.line))),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              margin: const EdgeInsets.only(top: 3, right: 11),
              width: 7,
              height: 7,
              decoration: BoxDecoration(shape: BoxShape.circle, color: w.color),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(_dayLabel(w.date),
                          style: AppText.kicker(size: 9.5, letterSpacing: .14)),
                      const SizedBox(width: 10),
                      Text(w.label.toUpperCase(),
                          style: AppText.kicker(
                              color: w.color, size: 9.5, letterSpacing: .14)),
                    ],
                  ),
                  const SizedBox(height: 5),
                  // The reasons, always. A rating with no explanation gets ignored.
                  Text(
                    w.reasons.join(' · '),
                    style: AppText.sans(
                        size: 11.5,
                        color: AppColors.moss,
                        weight: FontWeight.w400,
                        height: 1.45),
                  ),
                ],
              ),
            ),
          ],
        ),
      );

  Widget _stat(String text) => Text(text,
      style: AppText.sans(
          size: 11, color: const Color(0xFFC7CFC3), weight: FontWeight.w400));

  /// '2026-04-02' -> 'THU'. Falls back to whatever was given when it is already
  /// a label, which is how the sample strip's 'Mon' survives this path.
  String _dayLabel(String iso) {
    final d = DateTime.tryParse(iso);
    if (d == null) return iso.toUpperCase();
    const names = ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];
    return names[d.weekday - 1];
  }

  String _age(int minutes) =>
      minutes < 60 ? '${minutes}M' : '${(minutes / 60).floor()}H';

  IconData _iconFor(String? condition) {
    final c = (condition ?? '').toLowerCase();
    if (c.contains('rain') || c.contains('drizzle')) return Icons.water_drop_outlined;
    if (c.contains('storm') || c.contains('thunder')) return Icons.thunderstorm_outlined;
    if (c.contains('cloud')) return Icons.cloud_outlined;
    if (c.contains('snow')) return Icons.ac_unit_outlined;
    return Icons.wb_sunny_outlined;
  }
}
