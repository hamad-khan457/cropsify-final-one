import 'package:latlong2/latlong.dart';

import '../data/models/satellite_model.dart';

/// The crop-health screen's article: a headline, a short lede, what changed
/// between the last two clear passes, and what to do about it.
///
/// Every figure is one the server measured — this only compares two of them
/// and words the result. It stands in until the backend writes the report
/// itself (per-area comparison across the last five passes); when it does,
/// the screen reads that instead and this goes.
class SatelliteReport {
  final String headline;
  final String lede;

  /// Greenness, moisture and stressed area, latest clear pass against the one
  /// before it. A single neutral line when there is nothing to compare with.
  final List<ReportChange> changes;

  /// What needs doing, from the confirmed zones' likely causes. Never empty.
  final List<String> actions;

  /// The last five clear passes, oldest first — the trend chart.
  final List<SatelliteScene> recent;

  /// Cloudy passes among the ones [recent] spans, skipped because the field
  /// was not visible.
  final int cloudySkipped;

  const SatelliteReport({
    required this.headline,
    required this.lede,
    required this.changes,
    required this.actions,
    required this.recent,
    required this.cloudySkipped,
  });

  /// Smallest moves counted as a change rather than noise between passes.
  static const ndviStep = 0.05;
  static const ndmiStep = 0.05;
  static const stressedStepPct = 5.0;

  /// How many clear passes the screen shows. Every pass stays on the server.
  static const shownPasses = 5;

  factory SatelliteReport.from(SatelliteHealth h, List<SatelliteScene> history) {
    final latest = h.scene;

    // History is newest first and includes the latest pass; the map's scene
    // is the authority for "now", so anything on or after its date is it.
    final clear = history.where((s) => !s.isCloudy && s.ndviMean != null).toList();
    final previous = latest == null
        ? null
        : clear.where((s) => s.acquiredOn.compareTo(latest.acquiredOn) < 0).firstOrNull;

    final recentNewestFirst = clear.take(shownPasses).toList();
    final oldestShown = recentNewestFirst.isEmpty ? null : recentNewestFirst.last.acquiredOn;
    final cloudySkipped = oldestShown == null
        ? 0
        : history.where((s) => s.isCloudy && s.acquiredOn.compareTo(oldestShown) >= 0).length;

    final changes = _changes(latest, previous);
    final green = changes.isEmpty ? null : changes.first;
    final confirmed = h.zones.where((z) => z.confirmed).toList();

    return SatelliteReport(
      headline: _headline(green, previous == null, confirmed.length),
      lede: _lede(latest, previous),
      changes: changes,
      actions: _actions(confirmed, changes),
      recent: recentNewestFirst.reversed.toList(),
      cloudySkipped: cloudySkipped,
    );
  }

  static List<ReportChange> _changes(SatelliteScene? now, SatelliteScene? before) {
    if (now == null) return const [];
    if (before == null) {
      return [
        const ReportChange(ChangeTone.same, 'No earlier clear pass to compare with yet.', subject: 'none'),
      ];
    }
    final out = <ReportChange>[];
    final since = 'since ${shortDate(before.acquiredOn)}';

    final a = before.ndviMean, b = now.ndviMean;
    if (a != null && b != null) {
      final d = b - a;
      out.add(d >= ndviStep
          ? ReportChange(ChangeTone.better, 'Greenness rose $since (${_f(a)} → ${_f(b)}).', subject: 'ndvi')
          : d <= -ndviStep
              ? ReportChange(ChangeTone.worse, 'Greenness fell $since (${_f(a)} → ${_f(b)}).', subject: 'ndvi')
              : ReportChange(ChangeTone.same, 'Greenness unchanged at ${_f(b)}.', subject: 'ndvi'));
    }

    final m0 = before.ndmiMean, m1 = now.ndmiMean;
    if (m0 != null && m1 != null) {
      final d = m1 - m0;
      out.add(d >= ndmiStep
          ? ReportChange(ChangeTone.better, 'Moisture rose $since.', subject: 'ndmi')
          : d <= -ndmiStep
              ? ReportChange(ChangeTone.worse, 'Moisture fell $since.', subject: 'ndmi')
              : const ReportChange(ChangeTone.same, 'Moisture unchanged.', subject: 'ndmi'));
    }

    final s0 = before.stressedPct, s1 = now.stressedPct;
    if (s0 != null && s1 != null) {
      final d = s1 - s0;
      out.add(d >= stressedStepPct
          ? ReportChange(ChangeTone.worse, 'Stressed area grew from ${s0.round()}% to ${s1.round()}%.', subject: 'stressed')
          : d <= -stressedStepPct
              ? ReportChange(ChangeTone.better, 'Stressed area shrank from ${s0.round()}% to ${s1.round()}%.', subject: 'stressed')
              : ReportChange(ChangeTone.same, 'Stressed area unchanged at ${s1.round()}%.', subject: 'stressed'));
    }
    return out;
  }

  static String _headline(ReportChange? green, bool firstPass, int patches) {
    final base = firstPass || green == null
        ? 'A first clear look at this field'
        : switch (green.tone) {
            ChangeTone.better => 'The crop is greening up',
            ChangeTone.worse => 'Crop greenness is falling',
            ChangeTone.same => 'The field is holding steady',
          };
    if (patches == 0) return '$base.';
    final n = switch (patches) { 1 => 'one', 2 => 'two', 3 => 'three', _ => '$patches' };
    return '$base, with $n ${patches == 1 ? 'patch' : 'patches'} to check.';
  }

  static String _lede(SatelliteScene? now, SatelliteScene? before) {
    if (now == null) return '';
    final parts = ['Sentinel-2 last saw this field clearly on ${shortDate(now.acquiredOn)}.'];
    if (now.ndviMean != null) parts.add('Average greenness (NDVI) was ${_f(now.ndviMean!)}.');
    if (now.stressedPct != null) {
      final was = before?.stressedPct;
      parts.add('${now.stressedPct!.round()}% of the field was below the stress line'
          '${was == null ? '' : ', against ${was.round()}% on ${shortDate(before!.acquiredOn)}'}.');
    }
    return parts.join(' ');
  }

  static List<String> _actions(List<SatelliteZone> confirmed, List<ReportChange> changes) {
    final byCause = <String, List<int>>{};
    for (final z in confirmed) {
      byCause.putIfAbsent(z.likelyCause, () => []).add(z.zoneNo);
    }
    final out = <String>[
      for (final e in byCause.entries)
        switch (e.key) {
          'water_stress' => 'Check that irrigation reaches ${_zones(e.value)}.',
          'rapid_decline' => 'Look for pest or disease damage in ${_zones(e.value)}.',
          _ => 'Check fertiliser and germination in ${_zones(e.value)}.',
        },
    ];
    if (out.isNotEmpty) return out;

    bool worse(String subject) =>
        changes.any((c) => c.subject == subject && c.tone == ChangeTone.worse);
    if (worse('ndmi')) out.add('Moisture is dropping — review the irrigation schedule.');
    if (worse('ndvi') || worse('stressed')) {
      out.add('No single patch stands out yet — walk the field and watch the next pass.');
    }
    return out.isEmpty ? const ['Nothing to fix — keep the current routine.'] : out;
  }

  static String _zones(List<int> nos) {
    final names = nos.map((n) => '$n').toList();
    if (names.length == 1) return 'zone ${names.first}';
    return 'zones ${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
  }

  static String _f(double v) => v.toStringAsFixed(2);
}

enum ChangeTone { better, same, worse }

class ReportChange {
  final ChangeTone tone;
  final String text;

  /// 'ndvi' | 'ndmi' | 'stressed' | 'none' — what the line compares.
  final String subject;
  const ReportChange(this.tone, this.text, {required this.subject});
}

/// '2026-10-06' → '6 Oct'. The server's string is kept as-is when it is not a
/// date, so nothing is shifted by a timezone.
String shortDate(String ymd) {
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final p = ymd.split('-');
  if (p.length != 3) return ymd;
  final m = int.tryParse(p[1]), d = int.tryParse(p[2]);
  if (m == null || d == null || m < 1 || m > 12) return ymd;
  return '$d ${months[m - 1]}';
}

/// Where a point sits in the parcel, in the words a landowner would use:
/// 'North-east', 'Centre', 'South'. Null without a boundary, or when the
/// point is outside its box.
String? whereInField(double lat, double lng, List<LatLng> boundary) {
  if (boundary.length < 3) return null;
  var minLat = boundary.first.latitude, maxLat = minLat;
  var minLng = boundary.first.longitude, maxLng = minLng;
  for (final p in boundary) {
    if (p.latitude < minLat) minLat = p.latitude;
    if (p.latitude > maxLat) maxLat = p.latitude;
    if (p.longitude < minLng) minLng = p.longitude;
    if (p.longitude > maxLng) maxLng = p.longitude;
  }
  if (maxLat - minLat <= 0 || maxLng - minLng <= 0) return null;
  final y = (lat - minLat) / (maxLat - minLat);
  final x = (lng - minLng) / (maxLng - minLng);
  if (x < 0 || x > 1 || y < 0 || y > 1) return null;
  final ns = y > 2 / 3 ? 'north' : y < 1 / 3 ? 'south' : '';
  final ew = x > 2 / 3 ? 'east' : x < 1 / 3 ? 'west' : '';
  final s = ns.isNotEmpty && ew.isNotEmpty ? '$ns-$ew' : ns + ew;
  if (s.isEmpty) return 'Centre';
  return s[0].toUpperCase() + s.substring(1);
}
