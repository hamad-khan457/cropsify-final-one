import '../../models.dart';

/// Workers, attendance and wages (`/api/v1/workers`).
///
/// Wages are never sent up and never stored: the server computes them from the
/// month's attendance and the worker's rate every time they are asked for
/// (FR1.42), and returns the breakdown so a worker can see how the figure was
/// reached rather than taking it on trust.

class WorkerModel {
  final String id;
  final String parcelId;
  final String? parcelName;

  /// The login account, once they have one. Null for a worker registered by a
  /// manager who has not signed up yet.
  final String? userId;
  final String fullName;
  final String? phone;
  final String? skill;
  final double dailyWagePkr;
  final int lateDeductionPct;
  final String shiftStart;

  /// Today's attendance, joined on by the list endpoint.
  final String? todayStatus;
  final DateTime? todayCheckIn;
  final DateTime? todayCheckOut;

  /// True inside the fence, false outside, **null when the parcel has no
  /// boundary drawn**. Not checked is not the same as failed.
  final bool? todayWithinGeofence;

  /// Today's check-in was made with no signal and sent later: the time is the
  /// phone's, within the server's 48-hour window. Shown so the manager can
  /// check it, and override it if it looks wrong (FR1.30).
  final bool todayRecordedOffline;

  final double? avgRating;
  final int daysPresentThisMonth;

  const WorkerModel({
    required this.id,
    required this.parcelId,
    required this.fullName,
    required this.dailyWagePkr,
    this.parcelName,
    this.userId,
    this.phone,
    this.skill,
    this.lateDeductionPct = 25,
    this.shiftStart = '08:00',
    this.todayStatus,
    this.todayCheckIn,
    this.todayCheckOut,
    this.todayWithinGeofence,
    this.todayRecordedOffline = false,
    this.avgRating,
    this.daysPresentThisMonth = 0,
  });

  factory WorkerModel.fromJson(Map<String, dynamic> j) => WorkerModel(
        id: '${j['id']}',
        parcelId: '${j['parcel_id']}',
        parcelName: j['parcel_name'] as String?,
        userId: j['user_id'] as String?,
        fullName: j['full_name'] as String? ?? '',
        phone: j['phone'] as String?,
        skill: j['skill'] as String?,
        dailyWagePkr: _d(j['daily_wage_pkr']) ?? 0,
        lateDeductionPct: _i(j['late_deduction_pct']) ?? 25,
        shiftStart: '${j['shift_start'] ?? '08:00'}',
        todayStatus: j['today_status'] as String?,
        todayCheckIn: _date(j['today_check_in']),
        todayCheckOut: _date(j['today_check_out']),
        // Read with `is` rather than `== true`: null must survive as null.
        todayWithinGeofence: j['today_within_geofence'] is bool
            ? j['today_within_geofence'] as bool
            : null,
        todayRecordedOffline: j['today_recorded_offline'] == true,
        avgRating: _d(j['avg_rating']),
        daysPresentThisMonth: _i(j['days_present_this_month']) ?? 0,
      );

  bool get isPresentToday =>
      todayStatus == 'present' || todayStatus == 'late';

  /// On the farm right now: checked in today and not yet out. Not the same as
  /// [isPresentToday], which stays true after check-out — a worker who has gone
  /// home must be offered check-in, not a second check-out the server refuses.
  bool get isCheckedInNow => todayCheckIn != null && todayCheckOut == null;

  /// Checked in, but the GPS put them outside the farm (ER20). Distinct from
  /// [todayWithinGeofence] being null, which means it could not be checked.
  bool get locationMismatch => todayWithinGeofence == false;

  String get initials {
    final parts = fullName.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return '?';
    if (parts.length == 1) return parts.first[0].toUpperCase();
    return (parts.first[0] + parts.last[0]).toUpperCase();
  }

  Worker toWorker() => Worker(
        id: id,
        name: fullName,
        role: skill ?? 'Field worker',
        initials: initials,
        rating: avgRating ?? 0,
        days: daysPresentThisMonth,
        wage: dailyWagePkr.round(),
        present: isPresentToday,
        checkIn: todayCheckIn == null
            ? '—'
            : '${_clock(todayCheckIn!)}${todayRecordedOffline ? ' · recorded offline' : ''}',
        // The screen shows a GPS note; a mismatch is the thing worth surfacing.
        gps: todayWithinGeofence == null
            ? '—'
            : todayWithinGeofence!
                ? 'Verified'
                : 'Location mismatch',
        parcel: parcelName ?? '',
      );
}

/// A worker account a manager could take on, from `GET /workers/directory`.
///
/// [id] is the worker's **user id**, not a `workers` row: they may not work on
/// any farm yet. Hiring sends it as `userId`, and the server takes the name and
/// phone from the account rather than from the form.
class WorkerCandidate {
  final String id;
  final String fullName;
  final String? photoId;

  /// Where they are looking for work, in their own words ("Shujabad, Multan").
  final String? location;
  final List<String> skills;
  final int? yearsExperience;
  final bool isAvailable;
  final double? avgRating;
  final int ratingCount;

  /// Farms they work on across Cropsify, this manager's included.
  final int activeFarms;

  /// Which of **this manager's** parcels they are already on.
  final List<String> hiredParcels;

  /// Their location names one of the manager's places.
  final bool inRegion;

  const WorkerCandidate({
    required this.id,
    required this.fullName,
    this.photoId,
    this.location,
    this.skills = const [],
    this.yearsExperience,
    this.isAvailable = true,
    this.avgRating,
    this.ratingCount = 0,
    this.activeFarms = 0,
    this.hiredParcels = const [],
    this.inRegion = false,
  });

  factory WorkerCandidate.fromJson(Map<String, dynamic> j) => WorkerCandidate(
        id: '${j['id']}',
        fullName: j['full_name'] as String? ?? '',
        photoId: j['photo_id'] as String?,
        location: j['location'] as String?,
        skills: _strings(j['skills']),
        yearsExperience: _i(j['years_experience']),
        isAvailable: j['is_available'] != false,
        avgRating: _d(j['avg_rating']),
        ratingCount: _i(j['rating_count']) ?? 0,
        activeFarms: _i(j['active_farms']) ?? 0,
        hiredParcels: _strings(j['hired_parcels']),
        inRegion: j['in_region'] == true,
      );

  bool get isHired => hiredParcels.isNotEmpty;

  String get initials {
    final parts = fullName.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return '?';
    if (parts.length == 1) return parts.first[0].toUpperCase();
    return (parts.first[0] + parts.last[0]).toUpperCase();
  }
}

/// A page of the directory, with the place names the server took the
/// manager's region to be — so the screen can say what "near you" means.
class WorkerDirectoryPage {
  final List<String> region;
  final List<WorkerCandidate> workers;
  const WorkerDirectoryPage({required this.region, required this.workers});
}

/// The signed-in worker's own listing (`/workers/me/profile`).
class WorkerProfile {
  final String? location;
  final List<String> skills;
  final int? yearsExperience;
  final bool isAvailable;

  const WorkerProfile({
    this.location,
    this.skills = const [],
    this.yearsExperience,
    this.isAvailable = true,
  });

  factory WorkerProfile.fromJson(Map<String, dynamic> j) => WorkerProfile(
        location: j['location'] as String?,
        skills: _strings(j['skills']),
        yearsExperience: _i(j['years_experience']),
        isAvailable: j['is_available'] != false,
      );
}

class AttendanceModel {
  final String id;
  final String workerId;
  final String parcelId;

  /// A calendar date, 'YYYY-MM-DD'. The server returns DATE as a plain string
  /// so it cannot shift a day across timezones.
  final String workDate;
  final DateTime? checkInAt;
  final DateTime? checkOutAt;

  /// `present`, `late`, `absent` or `leave`.
  final String status;
  final double? checkInLat;
  final double? checkInLng;
  final bool? isWithinGeofence;
  final double? distanceM;

  /// Closed out by the end-of-day job because nobody checked out (ER21). The
  /// system does not know when they left, and says so rather than inventing it.
  final bool autoCheckout;
  final String? overrideBy;
  final String? overrideReason;
  final String? fullName;

  /// Made with no signal and sent later — the times are the phone's.
  final bool recordedOffline;

  const AttendanceModel({
    required this.id,
    required this.workerId,
    required this.parcelId,
    required this.workDate,
    required this.status,
    this.checkInAt,
    this.checkOutAt,
    this.checkInLat,
    this.checkInLng,
    this.isWithinGeofence,
    this.distanceM,
    this.autoCheckout = false,
    this.overrideBy,
    this.overrideReason,
    this.fullName,
    this.recordedOffline = false,
  });

  factory AttendanceModel.fromJson(Map<String, dynamic> j) => AttendanceModel(
        id: '${j['id']}',
        workerId: '${j['worker_id']}',
        parcelId: '${j['parcel_id']}',
        workDate: '${j['work_date']}',
        status: j['status'] as String? ?? 'present',
        checkInAt: _date(j['check_in_at']),
        checkOutAt: _date(j['check_out_at']),
        checkInLat: _d(j['check_in_lat']),
        checkInLng: _d(j['check_in_lng']),
        isWithinGeofence:
            j['is_within_geofence'] is bool ? j['is_within_geofence'] as bool : null,
        distanceM: _d(j['distance_m']),
        autoCheckout: j['auto_checkout'] == true,
        overrideBy: j['override_by'] as String?,
        overrideReason: j['override_reason'] as String?,
        fullName: j['full_name'] as String?,
        recordedOffline: j['recorded_offline'] == true,
      );

  bool get present => status == 'present' || status == 'late';

  /// Hours on site, or a dash when the day is still open.
  String get hours {
    if (checkInAt == null) return '—';
    final end = checkOutAt;
    if (end == null) return 'In since ${_clock(checkInAt!)}';
    final mins = end.difference(checkInAt!).inMinutes;
    return '${(mins / 60).toStringAsFixed(1)}h';
  }

  AttendanceDay toAttendanceDay() => AttendanceDay(
        // '2026-04-02' -> '02'
        day: workDate.length >= 10 ? workDate.substring(8, 10) : workDate,
        hrs: hours,
        present: present,
        workedHours: checkInAt != null && checkOutAt != null
            ? checkOutAt!.difference(checkInAt!).inMinutes / 60
            : null,
        inSince: checkInAt != null && checkOutAt == null ? _clock(checkInAt!) : null,
      );
}

/// A month's pay, computed server-side from attendance (FR1.42, FR1.11).
class WageStatement {
  final String workerId;
  final String workerName;

  /// 'YYYY-MM'.
  final String month;
  final double dailyWagePkr;
  final int lateDeductionPct;
  final List<WageLine> lines;
  final int daysWorked;

  /// Days the GPS put them outside the farm. Shown so a disputed figure has
  /// something concrete behind it.
  final int locationMismatches;
  final double totalPkr;

  const WageStatement({
    required this.workerId,
    required this.workerName,
    required this.month,
    required this.dailyWagePkr,
    required this.lateDeductionPct,
    required this.lines,
    required this.daysWorked,
    required this.locationMismatches,
    required this.totalPkr,
  });

  factory WageStatement.fromJson(Map<String, dynamic> j) {
    final lines = j['lines'];
    return WageStatement(
      workerId: '${j['workerId']}',
      workerName: j['workerName'] as String? ?? '',
      month: '${j['month']}',
      dailyWagePkr: _d(j['dailyWagePkr']) ?? 0,
      lateDeductionPct: _i(j['lateDeductionPct']) ?? 0,
      lines: lines is List
          ? lines
              .whereType<Map>()
              .map((l) => WageLine.fromJson(l.cast<String, dynamic>()))
              .toList()
          : const [],
      daysWorked: _i(j['daysWorked']) ?? 0,
      locationMismatches: _i(j['locationMismatches']) ?? 0,
      totalPkr: _d(j['totalPkr']) ?? 0,
    );
  }

  /// The wallet screen's history rows, skipping statuses that earned nothing.
  List<PaymentEntry> toPaymentEntries() => lines
      .where((l) => l.days > 0)
      .map((l) => PaymentEntry(
            labelEn: l.label,
            labelUr: l.labelUr,
            date: month,
            amount: l.totalPkr.round(),
            credit: l.totalPkr > 0,
          ))
      .toList();
}

class WageLine {
  /// `present`, `late`, `absent` or `leave`.
  final String status;
  final int days;
  final double perDayPkr;
  final double totalPkr;

  const WageLine({
    required this.status,
    required this.days,
    required this.perDayPkr,
    required this.totalPkr,
  });

  factory WageLine.fromJson(Map<String, dynamic> j) => WageLine(
        status: j['status'] as String? ?? '',
        days: _i(j['days']) ?? 0,
        perDayPkr: _d(j['perDayPkr']) ?? 0,
        totalPkr: _d(j['totalPkr']) ?? 0,
      );

  String get label => switch (status) {
        'present' => 'Full days',
        'late' => 'Late days',
        'absent' => 'Absent',
        'leave' => 'Leave',
        _ => status,
      };

  /// The worker interface is Urdu-first (CON-5). These are the four wage
  /// statuses; a proper i18n layer replaces this when one exists.
  String get labelUr => switch (status) {
        'present' => 'مکمل دن',
        'late' => 'دیر سے',
        'absent' => 'غیر حاضر',
        'leave' => 'چھٹی',
        _ => status,
      };
}

double? _d(dynamic v) => v == null ? null : double.tryParse(v.toString());
int? _i(dynamic v) => v == null ? null : int.tryParse(v.toString());
DateTime? _date(dynamic v) => v == null ? null : DateTime.tryParse('$v')?.toLocal();
List<String> _strings(dynamic v) =>
    v is List ? v.map((s) => '$s').where((s) => s.isNotEmpty).toList() : const [];

/// '07:02 AM'
String _clock(DateTime d) {
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  final m = d.minute.toString().padLeft(2, '0');
  return '$h:$m ${d.hour < 12 ? 'AM' : 'PM'}';
}
