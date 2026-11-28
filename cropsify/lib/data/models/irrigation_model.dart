/// The irrigation plan (M1 FE-9) from `GET /weather/parcels/:id/irrigation`.
///
/// Every figure is the server's: the water balance, the day to irrigate and the
/// amount. The screen shows them and never works one out itself — a client
/// that computed its own depth could disagree with the task the server writes.
library;

double? _d(dynamic v) => v == null ? null : (v is num ? v.toDouble() : double.tryParse('$v'));

/// One day of the seven-day schedule.
class IrrigationDay {
  final String date;
  final String label;

  /// none · watch · irrigate · hold_for_rain · short (rainfed, no rain coming)
  final String action;
  final String reason;
  final double? depletionMm;
  final double? readilyAvailableMm;
  final double? rainMm;
  final IrrigationAmount? water;

  const IrrigationDay({
    required this.date,
    required this.label,
    required this.action,
    required this.reason,
    this.depletionMm,
    this.readilyAvailableMm,
    this.rainMm,
    this.water,
  });

  bool get irrigate => action == 'irrigate';

  factory IrrigationDay.fromJson(Map<String, dynamic> j) => IrrigationDay(
        date: '${j['date']}',
        label: j['label'] as String? ?? '${j['date']}',
        action: j['action'] as String? ?? 'none',
        reason: j['reason'] as String? ?? '',
        depletionMm: _d(j['depletionMm']),
        readilyAvailableMm: _d(j['readilyAvailableMm']),
        rainMm: _d(j['rainMm']),
        water: j['water'] is Map ? IrrigationAmount.fromJson((j['water'] as Map).cast()) : null,
      );
}

/// How much to put on: what the roots need, what to let in, and the volume.
class IrrigationAmount {
  final double? netMm;
  final double? grossMm;
  final double? grossInches;

  /// Null when the parcel's area is unknown.
  final double? volumeM3;

  const IrrigationAmount({this.netMm, this.grossMm, this.grossInches, this.volumeM3});

  factory IrrigationAmount.fromJson(Map<String, dynamic> j) => IrrigationAmount(
        netMm: _d(j['netMm']),
        grossMm: _d(j['grossMm']),
        grossInches: _d(j['grossInches']),
        volumeM3: _d(j['volumeM3']),
      );
}

/// A watering already on the season's calendar, set against the balance.
class CalendarIrrigation {
  final String activityId;
  final String title;
  final String scheduledDate;

  /// keep · move · later · confirm
  final String verdict;
  final String reason;
  final String? suggestedDate;
  final String? taskId;

  const CalendarIrrigation({
    required this.activityId,
    required this.title,
    required this.scheduledDate,
    required this.verdict,
    required this.reason,
    this.suggestedDate,
    this.taskId,
  });

  factory CalendarIrrigation.fromJson(Map<String, dynamic> j) => CalendarIrrigation(
        activityId: '${j['activityId']}',
        title: j['title'] as String? ?? 'Irrigation',
        scheduledDate: '${j['scheduledDate']}',
        verdict: j['verdict'] as String? ?? 'keep',
        reason: j['reason'] as String? ?? '',
        suggestedDate: j['suggestedDate'] as String?,
        taskId: j['taskId'] as String?,
      );
}

/// What the latest clear satellite pass says about canopy water.
class SatelliteMoisture {
  final String acquiredOn;
  final double? ndmi;

  /// dry · moderate · moist · bare · old
  final String reading;

  /// Null when the pass cannot be compared (bare soil, too old).
  final bool? agrees;
  final String note;

  const SatelliteMoisture({
    required this.acquiredOn,
    required this.reading,
    required this.note,
    this.ndmi,
    this.agrees,
  });

  factory SatelliteMoisture.fromJson(Map<String, dynamic> j) => SatelliteMoisture(
        acquiredOn: '${j['acquiredOn']}',
        ndmi: _d(j['ndmi']),
        reading: j['reading'] as String? ?? 'old',
        agrees: j['agrees'] as bool?,
        note: j['note'] as String? ?? '',
      );
}

class IrrigationPlan {
  /// ok · no_plan · not_growing · no_crop_data · no_weather
  final String status;

  /// Why there is no schedule, when [status] is not 'ok'.
  final String? message;
  final String? crop;
  final String? stage;
  final bool rainfed;
  final String? method;
  final double? efficiency;
  final double? depletionMm;
  final double? readilyAvailableMm;
  final String? basis;
  final List<IrrigationDay> days;
  final IrrigationDay? next;
  final List<CalendarIrrigation> calendar;
  final SatelliteMoisture? satellite;
  final List<String> limitations;

  const IrrigationPlan({
    required this.status,
    this.message,
    this.crop,
    this.stage,
    this.rainfed = false,
    this.method,
    this.efficiency,
    this.depletionMm,
    this.readilyAvailableMm,
    this.basis,
    this.days = const [],
    this.next,
    this.calendar = const [],
    this.satellite,
    this.limitations = const [],
  });

  bool get ok => status == 'ok';

  factory IrrigationPlan.fromJson(Map<String, dynamic> j) {
    final days = (j['days'] as List? ?? const [])
        .map((d) => IrrigationDay.fromJson((d as Map).cast()))
        .toList();
    final nextDate = (j['next'] as Map?)?['date'];
    final balance = (j['balance'] as Map?)?.cast<String, dynamic>();
    return IrrigationPlan(
      status: j['status'] as String? ?? 'no_plan',
      message: j['message'] as String?,
      crop: j['crop'] as String?,
      stage: j['stage'] as String?,
      rainfed: j['rainfed'] == true,
      method: j['method'] as String?,
      efficiency: _d(j['efficiency']),
      depletionMm: _d(balance?['depletionMm']),
      readilyAvailableMm: _d(balance?['readilyAvailableMm']),
      basis: j['basis'] as String?,
      days: days,
      next: nextDate == null ? null : days.where((d) => d.date == '$nextDate').firstOrNull,
      calendar: (j['calendar'] as List? ?? const [])
          .map((c) => CalendarIrrigation.fromJson((c as Map).cast()))
          .toList(),
      satellite: j['satellite'] is Map
          ? SatelliteMoisture.fromJson((j['satellite'] as Map).cast())
          : null,
      limitations: (j['limitations'] as List? ?? const []).map((l) => '$l').toList(),
    );
  }
}

/// What `POST …/irrigation/schedule` did: added a watering, or moved the
/// calendar's own one (and its task) to the plan's day.
class IrrigationScheduled {
  final bool created;
  final String? movedFrom;
  final String? taskId;
  final String scheduledDate;

  const IrrigationScheduled({
    required this.created,
    required this.scheduledDate,
    this.movedFrom,
    this.taskId,
  });

  factory IrrigationScheduled.fromJson(Map<String, dynamic> j) => IrrigationScheduled(
        created: j['created'] == true,
        movedFrom: j['movedFrom'] as String?,
        taskId: j['taskId'] as String?,
        scheduledDate: '${(j['activity'] as Map?)?['scheduled_date'] ?? ''}',
      );
}
