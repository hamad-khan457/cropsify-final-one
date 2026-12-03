import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/farm_models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'health_map_screen.dart' show SectionHeaderRowLite;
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
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: AppColors.forest),
                  ),
              ]),
            ),
            if (parcels.length > 1) _switcher(),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _refresh,
                color: AppColors.forest,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                  physics: const AlwaysScrollableScrollPhysics(),
                  children: [
                    if (parcelId == null && parcelsLoaded)
                      _note(
                          'Add a parcel and draw its boundary to see its weather.')
                    else
                      _currentCard(current),

                    // A parcel nobody has polled yet. Said plainly rather than
                    // shown as a forecast of nothing.
                    if (w != null && !w.hasData) _noDataNote(),
                    if (error != null) _errorNote(error!),

                    // Outstanding alerts, newest first, each with the field
                    // actions the server attached (FR8.9).
                    ...?w?.alerts.map(_alertCard),

                    // What to do about it, for this crop at this stage.
                    if (advisory != null &&
                        advisory!.hasData &&
                        advisory!.advisories.isNotEmpty) ...[
                      const SizedBox(height: 22),
                      _advisoryHeader(advisory!),
                      ...advisory!.advisories.map(_advisoryCard),
                      if (advisory!.waterBalance != null)
                        _waterBalance(advisory!.waterBalance!),
                    ],
                    if (advisory != null &&
                        advisory!.calendarChanges.isNotEmpty) ...[
                      const SizedBox(height: 18),
                      _calendarChanges(advisory!.calendarChanges),
                    ],

                    if (w != null && w.forecast.isNotEmpty) ...[
                      const SizedBox(height: 22),
                      const SectionHeaderRowLite(title: 'Seven days'),
                      const SizedBox(height: 4),
                      _forecastStrip(w.forecast),
                    ],

                    if (windows.isNotEmpty) ...[
                      const SizedBox(height: 18),
                      const SectionHeaderRowLite(title: 'Spray windows'),
                      const SizedBox(height: 4),
                      ...windows.map(_sprayRow),
                    ],

                    if (parcelId != null) ...[
                      const SizedBox(height: 18),
                      _historyLink(),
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
        borderRadius: context.corners.br,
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
                  Text(
                      [
                        _selected?.name ?? _nameFromApp() ?? 'Parcel',
                        if ((_selected?.location ?? '').trim().isNotEmpty)
                          _selected!.location!.trim(),
                      ].join(' · ').toUpperCase(),
                      style: AppText.kicker(
                          color: AppColors.brass, size: 9, letterSpacing: .2)),
                  const SizedBox(height: 6),
                  Text(
                    current?.tempC == null
                        ? '—'
                        : '${current!.tempC!.round()}°',
                    style: AppText.serif(
                        size: 56, color: AppColors.cream, height: 1),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    current == null
                        ? (loading ? 'Loading…' : 'No reading yet')
                        : [
                            if (current.condition != null)
                              _capitalise(current.condition!),
                            if (current.feelsLikeC != null)
                              'feels like ${current.feelsLikeC!.round()}°',
                          ].join(' · '),
                    style: AppText.sans(
                        size: 13,
                        color: const Color(0xFFC7CFC3),
                        weight: FontWeight.w400),
                  ),
                  if (current != null && !current.stale) ...[
                    const SizedBox(height: 6),
                    Text(
                      current.ageMinutes < 1
                          ? 'Updated just now'
                          : 'Updated ${_ageWords(current.ageMinutes)} ago',
                      style: AppText.sans(
                          size: 11,
                          color: const Color(0xFF9DAA9F),
                          weight: FontWeight.w400),
                    ),
                  ],

                  // The staleness label. Shown, never suppressed: a four-hour-old
                  // reading presented as "now" is worse than no reading.
                  if (current != null && current.stale) ...[
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        borderRadius: context.corners.brSmall,
                        border:
                            Border.all(color: AppColors.brass.withOpacity(.55)),
                      ),
                      child: Text(
                        'LAST READING ${_age(current.ageMinutes)} AGO',
                        style: AppText.kicker(
                            color: AppColors.brass,
                            size: 8.5,
                            letterSpacing: .16),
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
              _stat(current?.uvIndex == null
                  ? 'UV —'
                  : 'UV ${current!.uvIndex!.round()}'),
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
        borderRadius: context.corners.br,
        color: const Color(0xFFF6E9E4),
        border: Border.all(color: const Color(0xFFE4CFC8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.warning_amber_outlined,
                  size: 16, color: AppColors.clay),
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
                decoration:
                    BoxDecoration(border: Border.all(color: AppColors.clay), borderRadius: context.corners.brSmall),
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

  Widget _noDataNote() => _note(
      'No weather for this parcel yet. Weather is fetched for the middle of the '
      'parcel, so its boundary has to be drawn first.');

  Widget _note(String text) => Container(
        padding: const EdgeInsets.all(14),
        margin: const EdgeInsets.only(top: 16),
        decoration: BoxDecoration(border: Border.all(color: AppColors.line), borderRadius: context.corners.br),
        child: Text(
          text,
          style: AppText.sans(
              size: 12,
              color: AppColors.moss,
              weight: FontWeight.w400,
              height: 1.5),
        ),
      );

  // ── Parcel switcher ──────────────────────────────────────────────────────

  /// One chip per parcel: its name, its temperature now, and a clay dot when an
  /// alert on it is still unseen — so the parcel that needs attention stands out
  /// whichever one the screen opened on.
  Widget _switcher() {
    return SizedBox(
      height: 44,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 22),
        itemCount: parcels.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (_, i) {
          final p = parcels[i];
          final on = p.parcelId == parcelId;
          return InkWell(
            onTap: () => _select(p.parcelId),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: on ? AppColors.forest : Colors.transparent,
                border:
                    Border.all(color: on ? AppColors.forest : AppColors.line),
                borderRadius: context.corners.br,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(p.name,
                      style: AppText.sans(
                          size: 12,
                          color: on ? AppColors.cream : AppColors.ink,
                          weight: FontWeight.w600)),
                  const SizedBox(width: 8),
                  Text(p.tempC == null ? '—' : '${p.tempC!.round()}°',
                      style: AppText.serif(
                          size: 15,
                          color: on ? AppColors.brass : AppColors.muted)),
                  if (p.openAlerts > 0) ...[
                    const SizedBox(width: 6),
                    Container(
                      width: 7,
                      height: 7,
                      decoration: const BoxDecoration(
                          shape: BoxShape.circle, color: AppColors.clay),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _errorNote(String message) => Container(
        padding: const EdgeInsets.all(14),
        margin: const EdgeInsets.only(top: 16),
        decoration:
            BoxDecoration(border: Border.all(color: const Color(0xFFE4CFC8)), borderRadius: context.corners.br),
        child: Text(message,
            style: AppText.sans(
                size: 12,
                color: AppColors.clay,
                weight: FontWeight.w400,
                height: 1.5)),
      );

  // ── Forecast and spray windows ───────────────────────────────────────────

  Widget _forecastStrip(List<DailyForecast> days) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Row(
        children: days.asMap().entries.map((e) {
          final f = e.value;
          final wet = f.rainMm > 0 || f.rainProbabilityPct >= 50;
          return Container(
            width: 62,
            margin: const EdgeInsets.only(right: 6),
            padding: const EdgeInsets.symmetric(vertical: 12),
            decoration:
                BoxDecoration(border: Border.all(color: AppColors.line), borderRadius: context.corners.br),
            child: Column(
              children: [
                Text(e.key == 0 ? 'TODAY' : _dayLabel(f.forecastDate),
                    style: AppText.kicker(size: 9, letterSpacing: .1)),
                const SizedBox(height: 8),
                Icon(_iconFor(f.condition),
                    size: 16, color: wet ? AppColors.slate : AppColors.brass),
                const SizedBox(height: 8),
                Text(f.maxC == null ? '—' : '${f.maxC!.round()}°',
                    style: AppText.serif(
                        size: 18,
                        color: wet ? AppColors.slate : AppColors.ink)),
                Text(f.minC == null ? '' : '${f.minC!.round()}°',
                    style: AppText.sans(
                        size: 11,
                        color: AppColors.faint,
                        weight: FontWeight.w400)),
                const SizedBox(height: 6),
                // Chance of rain, the number a farmer plans a day around.
                Text('${f.rainProbabilityPct}%',
                    style: AppText.sans(
                        size: 10,
                        color: wet ? AppColors.slate : AppColors.faint,
                        weight: FontWeight.w600)),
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
                      if (w.hasBestWindow) ...[
                        const SizedBox(width: 10),
                        Text('${w.bestFrom}–${w.bestTo}',
                            style: AppText.sans(
                                size: 11.5,
                                color: AppColors.ink,
                                weight: FontWeight.w600)),
                      ],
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

  // ── Crop advisory ────────────────────────────────────────────────────────

  Widget _advisoryHeader(WeatherAdvisory a) {
    final sub = a.general
        ? 'General advice'
        : [
            if (a.cropName != null) a.cropName!,
            if (a.stageLabel != null) a.stageLabel!,
          ].join(' · ');
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        const Expanded(child: SectionHeaderRowLite(title: 'Crop advisory')),
        Text(sub.toUpperCase(),
            style: AppText.kicker(
                color: AppColors.brass, size: 9, letterSpacing: .14)),
      ],
    );
  }

  /// One piece of advice: what to do, then — smaller — the figures it rests on,
  /// so a landowner can check it rather than take it on trust.
  Widget _advisoryCard(AdvisoryItem item) => Container(
        margin: const EdgeInsets.only(top: 10),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.cream,
          border: Border(
            left: BorderSide(color: item.color, width: 3),
            top: const BorderSide(color: AppColors.line),
            right: const BorderSide(color: AppColors.line),
            bottom: const BorderSide(color: AppColors.line),
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(item.icon, size: 18, color: item.color),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(item.title,
                      style: AppText.sans(
                          size: 13,
                          color: AppColors.ink,
                          weight: FontWeight.w600,
                          height: 1.35)),
                  if (item.detail.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(item.detail,
                        style: AppText.sans(
                            size: 12,
                            color: AppColors.moss,
                            weight: FontWeight.w400,
                            height: 1.45)),
                  ],
                  if (item.basis.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(item.basis,
                        style: AppText.sans(
                            size: 10.5,
                            color: AppColors.faint,
                            weight: FontWeight.w400,
                            height: 1.4)),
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
      'irrigate' => AppColors.clay,
      'soon' => AppColors.amber,
      _ => AppColors.forest,
    };
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(border: Border.all(color: AppColors.line), borderRadius: context.corners.br),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('ROOT-ZONE WATER USED',
              style: AppText.kicker(size: 9, letterSpacing: .14)),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: context.corners.brSmall,
            child: LinearProgressIndicator(
              value: wb.used,
              minHeight: 8,
              backgroundColor: AppColors.line,
              color: colour,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '${wb.depletionMm.round()} of ${wb.readilyAvailableMm.round()} mm used '
            'since ${_shortDate(wb.since)} · crop used ${wb.cropUseMm.round()} mm, '
            'rain gave ${wb.effectiveRainMm.round()} mm',
            style: AppText.sans(
                size: 11,
                color: AppColors.moss,
                weight: FontWeight.w400,
                height: 1.4),
          ),
        ],
      ),
    );
  }

  /// FR8.5: what the weather job moved, and why — so a changed date is never a
  /// surprise.
  Widget _calendarChanges(List<CalendarChange> changes) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          borderRadius: context.corners.br,
          color: const Color(0xFFEAF0E6),
          border: Border.all(color: const Color(0xFFCFDCC9)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              const Icon(Icons.event_repeat, size: 16, color: AppColors.forest),
              const SizedBox(width: 10),
              Text(
                  'CROP CALENDAR — ${changes.length} '
                  'CHANGE${changes.length == 1 ? '' : 'S'}',
                  style: AppText.kicker(
                      color: AppColors.forest, size: 9.5, letterSpacing: .16)),
            ]),
            ...changes.map((c) => Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    '${c.title}: ${_shortDate(c.originalDate)} → '
                    '${_shortDate(c.scheduledDate)}'
                    '${c.reason == null ? '' : ' · ${c.reason}'}',
                    style: AppText.sans(
                        size: 11.5,
                        color: AppColors.moss,
                        weight: FontWeight.w400,
                        height: 1.45),
                  ),
                )),
          ],
        ),
      );

  Widget _historyLink() => InkWell(
        onTap: () => Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => WeatherHistoryScreen(
            parcelId: parcelId!,
            parcelName: _selected?.name ?? _nameFromApp() ?? 'Parcel',
          ),
        )),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(border: Border.all(color: AppColors.line), borderRadius: context.corners.br),
          child: Row(children: [
            const Icon(Icons.history, size: 18, color: AppColors.forest),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Weather history',
                      style: AppText.sans(
                          size: 13,
                          color: AppColors.ink,
                          weight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(
                      'Two years of rain and temperature, beside each '
                      "season's yield",
                      style: AppText.sans(
                          size: 11,
                          color: AppColors.moss,
                          weight: FontWeight.w400)),
                ],
              ),
            ),
            const Icon(Icons.chevron_right, size: 18, color: AppColors.faint),
          ]),
        ),
      );

  /// '2026-10-14' -> '14 Oct'.
  String _shortDate(String iso) {
    final d = DateTime.tryParse(iso);
    if (d == null) return iso;
    const m = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${d.day} ${m[d.month - 1]}';
  }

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

  String _ageWords(int minutes) =>
      minutes < 60 ? '$minutes min' : '${(minutes / 60).floor()} h';

  String _capitalise(String s) =>
      s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  IconData _iconFor(String? condition) {
    final c = (condition ?? '').toLowerCase();
    // Thunder first: "thunderstorm with rain" is a storm, not a shower.
    if (c.contains('storm') || c.contains('thunder')) {
      return Icons.thunderstorm_outlined;
    }
    if (c.contains('rain') || c.contains('drizzle')) {
      return Icons.water_drop_outlined;
    }
    if (c.contains('cloud') || c.contains('overcast')) {
      return Icons.cloud_outlined;
    }
    if (c.contains('fog')) return Icons.foggy;
    if (c.contains('snow')) return Icons.ac_unit_outlined;
    return Icons.wb_sunny_outlined;
  }
}
