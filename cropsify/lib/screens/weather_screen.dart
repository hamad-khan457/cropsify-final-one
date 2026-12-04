import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/farm_models.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import '../widgets/common.dart' show showToast;
import '../widgets/manager_ui.dart';
import 'weather_history_screen.dart';

/// Weather for one parcel at a time, with a row of every parcel above it to
/// switch between (landowner and manager alike — the server decides which
/// parcels each can see).
///
/// Served from the cache the backend polls every thirty minutes; the server
/// fetches afresh when the stored reading is older than that. Opens on the parcel
/// it was given, else the one last viewed, else the first.
///
/// Three things it must be honest about, because the server is:
///   * a reading older than the staleness window is labelled, not passed off as
///     current (LI-7 concedes forecasts are approximate; presenting an old one
///     as "now" would turn that into a lie);
///   * a parcel that has no weather says so, rather than drawing sample data or
///     an empty chart that reads as calm weather;
///   * a spray window carries its reasons — a manager told "Unsafe" with no
///     explanation sprays anyway.
class WeatherScreen extends StatefulWidget {
  /// The parcel to open on. Without it: the last one viewed, then the first.
  final String? parcelId;
  const WeatherScreen({super.key, this.parcelId});

  @override
  State<WeatherScreen> createState() => _WeatherScreenState();
}

class _WeatherScreenState extends State<WeatherScreen> {
  /// Every parcel the user can see, with its latest reading. Empty until loaded.
  List<ParcelWeatherSummary> parcels = const [];
  String? parcelId;

  ParcelWeather? weather;
  List<SprayWindow> windows = const [];

  /// Advice for the parcel's crop and stage (FR8.4 / FR8.9). Loaded beside the
  /// weather, not with it: advice that fails to load must not blank the forecast.
  WeatherAdvisory? advisory;
  bool loading = true;
  bool parcelsLoaded = false;
  String? error;

  @override
  void initState() {
    super.initState();
    final app = context.read<AppState>();
    final choices = app.parcelChoices;
    // Before the list arrives, the parcels the app already knows are enough to
    // start loading the right one.
    parcelId = widget.parcelId ??
        app.lastWeatherParcelId ??
        (choices.isNotEmpty ? choices.first.id : null);
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
  }

  /// The switcher row and the selected parcel, together.
  Future<void> _refresh() async {
    await Future.wait([_loadParcels(), if (parcelId != null) _loadWeather()]);
  }

  Future<void> _loadParcels() async {
    try {
      final list = await context.read<AppState>().weatherSummaries();
      if (!mounted) return;
      setState(() {
        parcels = list;
        parcelsLoaded = true;
      });
      // Nothing chosen yet (the app had not loaded parcels): take the first.
      if (parcelId == null && list.isNotEmpty) _select(list.first.parcelId);
    } on AppException catch (e) {
      if (mounted) {
        setState(() {
          parcelsLoaded = true;
          error ??= e.message;
        });
      }
    } finally {
      if (mounted && parcelId == null) setState(() => loading = false);
    }
  }

  void _select(String id) {
    if (id == parcelId && weather != null) return;
    context.read<AppState>().lastWeatherParcelId = id;
    setState(() {
      parcelId = id;
      weather = null;
      windows = const [];
      advisory = null;
    });
    _loadWeather();
  }

  Future<void> _loadWeather() async {
    final id = parcelId;
    if (id == null) return;
    final app = context.read<AppState>();
    app.lastWeatherParcelId = id;

    if (mounted) setState(() => loading = true);
    _loadAdvisory(id);
    try {
      final results = await Future.wait([
        app.weatherFor(id),
        app.sprayWindows(id),
      ]);
      // A slow answer for a parcel the user has already switched away from.
      if (!mounted || id != parcelId) return;
      setState(() {
        weather = results[0] as ParcelWeather;
        windows = results[1] as List<SprayWindow>;
        error = null;
      });
    } on AppException catch (e) {
      if (mounted && id == parcelId) setState(() => error = e.message);
    } finally {
      if (mounted && id == parcelId) setState(() => loading = false);
    }
  }

  Future<void> _loadAdvisory(String id) async {
    try {
      final a = await context.read<AppState>().weatherAdvisory(id);
      if (mounted && id == parcelId) setState(() => advisory = a);
    } on AppException {
      // The weather above still stands; the advice section simply stays away.
      if (mounted && id == parcelId) setState(() => advisory = null);
    }
  }

  ParcelWeatherSummary? get _selected {
    for (final p in parcels) {
      if (p.parcelId == parcelId) return p;
    }
    return null;
  }

  /// The name to show before the switcher list has loaded.
  String? _nameFromApp() {
    for (final c in context.read<AppState>().parcelChoices) {
      if (c.id == parcelId) return c.name;
    }
    return null;
  }

  Future<void> _acknowledge(WeatherAlert alert) async {
    try {
      // FR8.8: the card stays up until somebody says they have seen it, and the
      // acknowledgement is stored server-side so it survives the app closing.
      await context.read<AppState>().acknowledgeWeatherAlert(alert.id);
      await _refresh();
      if (mounted) showToast(context, 'Alert acknowledged');
    } on AppException catch (e) {
      if (mounted) showToast(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final w = weather;
    final current = w?.current;

    return MPage(
      title: 'Weather & advisory',
      onRefresh: _refresh,
      actions: [
        if (loading)
          const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: MColors.forest)),
      ],
      children: [
        if (parcels.length > 1) _switcher(),
        if (parcelId == null && parcelsLoaded)
          const MEmptyState(
            icon: Icons.cloud_outlined,
            tone: MTone.slate,
            message: 'Add a parcel and draw its boundary to see its weather.',
          )
        else
          _currentCard(current, w?.forecast ?? const []),

        // A parcel nobody has polled yet. Said plainly rather than shown as a
        // forecast of nothing.
        if (w != null && !w.hasData)
          const MBanner('No weather for this parcel yet. Weather is fetched for the middle of the parcel, so its '
              'boundary has to be drawn first.'),
        if (error != null) MBanner(error!, kind: MBannerKind.error, actionLabel: 'Retry', onAction: _refresh),

        // Outstanding alerts, newest first, each with the field actions the
        // server attached (FR8.9).
        if (w != null && w.alerts.isNotEmpty) ...[
          MSectionLabel('Alerts · ${w.alerts.length}'),
          ...w.alerts.map(_alertCard),
        ],

        // What to do about it, for this crop at this stage.
        if (advisory != null && advisory!.hasData && advisory!.advisories.isNotEmpty) ...[
          _advisoryHeader(advisory!),
          ...advisory!.advisories.map(_advisoryCard),
          if (advisory!.waterBalance != null) _waterBalance(advisory!.waterBalance!),
        ],
        if (advisory != null && advisory!.calendarChanges.isNotEmpty) _calendarChanges(advisory!.calendarChanges),

        if (windows.isNotEmpty) ...[
          const MSectionLabel('Spray windows'),
          MCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              children: [
                for (var i = 0; i < windows.length; i++) ...[
                  if (i > 0) const SizedBox(height: 8),
                  _sprayRow(windows[i]),
                ],
              ],
            ),
          ),
        ],

        if (parcelId != null) _historyLink(),
      ],
    );
  }

  // ── Current conditions ───────────────────────────────────────────────────

  static const _onSlate = MTone(Color(0x26FFFFFF), Colors.white);
  static const _slateText = Color(0xFFD3E0E6);

  Widget _currentCard(WeatherReading? current, List<DailyForecast> forecast) {
    final place = [
      _selected?.name ?? _nameFromApp() ?? 'Parcel',
      if ((_selected?.location ?? '').trim().isNotEmpty) _selected!.location!.trim(),
    ].join(' · ');
    return MCard(
      color: MColors.slate,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Now · $place', style: MText.secondary(color: _slateText)),
                    const SizedBox(height: 2),
                    Text(current?.tempC == null ? '—' : '${current!.tempC!.round()}°',
                        style: MText.figure(size: 48, color: Colors.white)),
                    const SizedBox(height: 4),
                    Text(
                      current == null
                          ? (loading ? 'Loading…' : 'No reading yet')
                          : [
                              if (current.condition != null) _capitalise(current.condition!),
                              if (current.feelsLikeC != null) 'feels like ${current.feelsLikeC!.round()}°',
                            ].join(' · '),
                      style: MText.body(color: Colors.white).copyWith(fontSize: 14),
                    ),
                    if (current != null && !current.stale)
                      Text(
                        current.ageMinutes < 1 ? 'Updated just now' : 'Updated ${_ageWords(current.ageMinutes)} ago',
                        style: MText.pill(color: _slateText, weight: FontWeight.w400),
                      ),
                  ],
                ),
              ),
              Icon(_iconFor(current?.condition), size: 64, color: Colors.white),
            ],
          ),
          // The staleness label. Shown, never suppressed: a four-hour-old
          // reading presented as "now" is worse than no reading.
          if (current != null && current.stale) ...[
            const SizedBox(height: 10),
            MPill('Last reading ${_ageWords(current.ageMinutes)} ago',
                tone: const MTone(Color(0xFFFBF3E2), MColors.warnBannerInk), icon: Icons.schedule),
          ],
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            MPill(current?.humidityPct == null ? 'Humidity —' : 'Humidity ${current!.humidityPct}%', tone: _onSlate),
            MPill(current?.windKmh == null ? 'Wind —' : 'Wind ${current!.windKmh!.round()} km/h', tone: _onSlate),
            MPill(current?.uvIndex == null ? 'UV —' : 'UV ${current!.uvIndex!.round()}', tone: _onSlate),
          ]),
          if (forecast.isNotEmpty) ...[
            const SizedBox(height: 14),
            _forecastStrip(forecast),
          ],
        ],
      ),
    );
  }

  // ── Alerts ───────────────────────────────────────────────────────────────

  Widget _alertCard(WeatherAlert alert) {
    final strong = alert.isSevere || alert.severity == 'warning';
    return MCard(
      highlight: strong ? const Color(0xFFEBC3B9) : null,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              MPill(alert.isSevere ? 'Extreme' : _capitalise(alert.severity), tone: severityTone(alert.severity)),
              const Spacer(),
              Text(alert.forecastDate, style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
            ],
          ),
          const SizedBox(height: 10),
          Text(alert.headline, style: MText.cardTitle()),
          // What to actually do about it. An alert without field actions is
          // alarm, not advice.
          for (final r in alert.recommendations)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(r, style: MText.body(color: MColors.body).copyWith(fontSize: 14)),
            ),
          if (!alert.isAcknowledged) ...[
            const SizedBox(height: 12),
            MSecondaryButton(label: 'I have seen this', icon: Icons.check, compact: true, onTap: () => _acknowledge(alert)),
          ],
        ],
      ),
    );
  }

  // ── Parcel switcher ──────────────────────────────────────────────────────

  /// One chip per parcel: its name, its temperature now, and a red dot when an
  /// alert on it is still unseen — so the parcel that needs attention stands out
  /// whichever one the screen opened on.
  Widget _switcher() {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      clipBehavior: Clip.none,
      child: Row(
        children: [
          for (final p in parcels) ...[
            Stack(
              clipBehavior: Clip.none,
              children: [
                MChoiceChip(
                  label: '${p.name}  ${p.tempC == null ? '—' : '${p.tempC!.round()}°'}',
                  selected: p.parcelId == parcelId,
                  onTap: () => _select(p.parcelId),
                ),
                if (p.openAlerts > 0)
                  Positioned(
                    top: -2,
                    right: -2,
                    child: Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        color: MColors.badge,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 2),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(width: 8),
          ],
        ],
      ),
    );
  }

  // ── Forecast and spray windows ───────────────────────────────────────────

  Widget _forecastStrip(List<DailyForecast> days) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
      decoration: BoxDecoration(color: const Color(0x1AFFFFFF), borderRadius: MShape.r(16)),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (var i = 0; i < days.length; i++)
              SizedBox(
                width: 62,
                child: Column(
                  children: [
                    Text(i == 0 ? 'Today' : _dayLabel(days[i].forecastDate),
                        style: MText.pill(color: Colors.white, weight: FontWeight.w400)),
                    const SizedBox(height: 4),
                    Icon(_iconFor(days[i].condition), size: 18, color: Colors.white),
                    const SizedBox(height: 4),
                    Text(days[i].maxC == null ? '—' : '${days[i].maxC!.round()}°',
                        style: MText.body(color: Colors.white, weight: FontWeight.w600)),
                    // Chance of rain, the number a farmer plans a day around.
                    Text('${days[i].rainProbabilityPct}% rain', style: MText.pill(color: _slateText, weight: FontWeight.w400).copyWith(fontSize: 11)),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _sprayRow(SprayWindow w) {
    final good = w.hasBestWindow;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: good ? MColors.leafWash : const Color(0xFFF1F1EE),
        borderRadius: MShape.r(MShape.field),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(good ? Icons.check : Icons.close, size: 18, color: good ? MColors.forest : MColors.neutral),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(_dayLabel(w.date), style: MText.body(color: good ? MColors.forest : MColors.neutral, weight: FontWeight.w600).copyWith(fontSize: 14)),
                    const SizedBox(width: 8),
                    MPill(w.label, tone: MTone(w.color.withOpacity(.14), w.color)),
                    const Spacer(),
                    if (good)
                      Text('${w.bestFrom} – ${w.bestTo}', style: MText.secondary(color: MColors.forest, weight: FontWeight.w500)),
                  ],
                ),
                // The reasons, always. A rating with no explanation gets ignored.
                if (w.reasons.isNotEmpty)
                  Text(w.reasons.join(' · '), style: MText.pill(color: MColors.body, weight: FontWeight.w400)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── Crop advisory ────────────────────────────────────────────────────────

  Widget _advisoryHeader(WeatherAdvisory a) {
    final sub = a.general
        ? 'General advice'
        : [if (a.cropName != null) a.cropName!, if (a.stageLabel != null) a.stageLabel!].join(' · ');
    return MSectionLabel('Crop advisory', trailing: MPill(sub, tone: MTone.brass));
  }

  /// One piece of advice: what to do, then — smaller — the figures it rests on,
  /// so a landowner can check it rather than take it on trust.
  Widget _advisoryCard(AdvisoryItem item) => MCard(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            MIconBadge(item.icon, tone: MTone(item.color.withOpacity(.14), item.color), size: 40),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(item.title, style: MText.body(weight: FontWeight.w600)),
                  if (item.detail.isNotEmpty)
                    Text(item.detail, style: MText.secondary(color: MColors.body)),
                  if (item.basis.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(item.basis, style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
                  ],
                ],
              ),
            ),
          ],
        ),
      );

  /// The root zone as a bar: how much of the water the crop can use without
  /// stress is already gone.
  Widget _waterBalance(WaterBalance wb) {
    final colour = switch (wb.decision) {
      'irrigate' => MColors.barOver,
      'soon' => MColors.barWarn,
      _ => MColors.barGood,
    };
    return MCard(
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          const MIconBadge(Icons.water_drop_outlined, tone: MTone.slate),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Root-zone water used', style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
                Text('${wb.depletionMm.round()} of ${wb.readilyAvailableMm.round()} mm',
                    style: MText.cardTitle()),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: MShape.r(99),
                  child: LinearProgressIndicator(
                    value: wb.used,
                    minHeight: 8,
                    backgroundColor: MColors.track,
                    color: colour,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Since ${_shortDate(wb.since)} · crop used ${wb.cropUseMm.round()} mm, '
                  'rain gave ${wb.effectiveRainMm.round()} mm',
                  style: MText.pill(color: MColors.muted, weight: FontWeight.w400),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// FR8.5: what the weather job moved, and why — so a changed date is never a
  /// surprise.
  Widget _calendarChanges(List<CalendarChange> changes) => MBanner(
        [
          'Crop calendar — ${changes.length} change${changes.length == 1 ? '' : 's'}',
          for (final c in changes)
            '${c.title}: ${_shortDate(c.originalDate)} → ${_shortDate(c.scheduledDate)}'
                '${c.reason == null ? '' : ' · ${c.reason}'}',
        ].join('\n'),
        kind: MBannerKind.success,
        icon: Icons.event_repeat,
      );

  Widget _historyLink() => MCard(
        onTap: () => Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => WeatherHistoryScreen(
            parcelId: parcelId!,
            parcelName: _selected?.name ?? _nameFromApp() ?? 'Parcel',
          ),
        )),
        child: Row(children: [
          const MIconBadge(Icons.history, tone: MTone.slate),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Weather history', style: MText.body(weight: FontWeight.w600)),
                Text("Two years of rain and temperature, beside each season's yield",
                    style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
              ],
            ),
          ),
          const Icon(Icons.chevron_right, color: MColors.ink),
        ]),
      );

  /// '2026-10-14' -> '14 Oct'.
  String _shortDate(String iso) {
    final d = DateTime.tryParse(iso);
    if (d == null) return iso;
    const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${d.day} ${m[d.month - 1]}';
  }

  /// '2026-04-02' -> 'Thu'. Falls back to whatever was given when it is already
  /// a label, which is how the sample strip's 'Mon' survives this path.
  String _dayLabel(String iso) {
    final d = DateTime.tryParse(iso);
    if (d == null) return iso;
    const names = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return names[d.weekday - 1];
  }

  String _ageWords(int minutes) => minutes < 60 ? '$minutes min' : '${(minutes / 60).floor()} h';

  String _capitalise(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  IconData _iconFor(String? condition) {
    final c = (condition ?? '').toLowerCase();
    // Thunder first: "thunderstorm with rain" is a storm, not a shower.
    if (c.contains('storm') || c.contains('thunder')) return Icons.thunderstorm_outlined;
    if (c.contains('rain') || c.contains('drizzle')) return Icons.water_drop_outlined;
    if (c.contains('cloud') || c.contains('overcast')) return Icons.cloud_outlined;
    if (c.contains('fog')) return Icons.foggy;
    if (c.contains('snow')) return Icons.ac_unit_outlined;
    return Icons.wb_sunny_outlined;
  }
}
