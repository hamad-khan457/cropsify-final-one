import '../api/api_config.dart';
import '../api/api_service.dart';
import '../models/worker_model.dart';
import '../models/worker_performance_model.dart';

/// Wraps `/workers` — registration, GPS attendance and wages.
///
/// Nothing here sends a timestamp or a wage. Both are the server's: the check-in
/// time is stamped on receipt (FR1.39) because a device clock can be set by
/// hand, and the month's pay is computed from attendance (FR1.42) so it can
/// never disagree with the record behind it.
class WorkerRepository {
  final ApiService _api;
  WorkerRepository([ApiService? api]) : _api = api ?? ApiService();

  Future<List<WorkerModel>> list({String? parcelId, String? date}) async {
    final params = <String>[
      if (parcelId != null) 'parcelId=$parcelId',
      if (date != null) 'date=$date',
    ];
    final res = await _api.authGet(
      params.isEmpty ? ApiConfig.workers : '${ApiConfig.workers}?${params.join('&')}',
    );
    final list = (res['data'] as Map<String, dynamic>)['workers'] as List? ?? const [];
    return list.map((w) => WorkerModel.fromJson(w as Map<String, dynamic>)).toList();
  }

  Future<WorkerModel> register({
    required String parcelId,
    required String fullName,
    required double dailyWagePkr,
    String? phone,
    String? skill,
    int? lateDeductionPct,
    String? shiftStart,
    String? userId,
  }) async {
    final res = await _api.authPost(ApiConfig.workers, {
      'parcelId': parcelId,
      'fullName': fullName.trim(),
      'dailyWagePkr': dailyWagePkr,
      if (phone != null && phone.trim().isNotEmpty) 'phone': phone.trim(),
      if (skill != null && skill.trim().isNotEmpty) 'skill': skill.trim(),
      if (lateDeductionPct != null) 'lateDeductionPct': lateDeductionPct,
      if (shiftStart != null) 'shiftStart': shiftStart,
      if (userId != null) 'userId': userId,
    });
    return _worker(res);
  }

  Future<WorkerModel> update(
    String id, {
    String? fullName,
    String? phone,
    String? skill,
    double? dailyWagePkr,
    int? lateDeductionPct,
    String? shiftStart,
  }) async {
    final res = await _api.authPatch(ApiConfig.worker(id), {
      if (fullName != null) 'fullName': fullName.trim(),
      if (phone != null) 'phone': phone.trim(),
      if (skill != null) 'skill': skill.trim(),
      if (dailyWagePkr != null) 'dailyWagePkr': dailyWagePkr,
      if (lateDeductionPct != null) 'lateDeductionPct': lateDeductionPct,
      if (shiftStart != null) 'shiftStart': shiftStart,
    });
    return _worker(res);
  }

  Future<void> remove(String id) => _api.authDelete(ApiConfig.worker(id));

  // ── Attendance ────────────────────────────────────────────────────────────

  /// The worker checking themselves in.
  ///
  /// [lat] and [lng] are optional: a fix that never arrived still produces a
  /// check-in, recorded with an unknown geofence rather than refused. Outside
  /// the boundary the server records it and flags it too (ER20) — the result
  /// carries `is_within_geofence` so the screen can say which happened.
  ///
  /// [occurredAt] and [idempotencyKey] are set by the offline queue: the time
  /// the worker really checked in, and the key that makes a retry harmless.
  Future<AttendanceModel> checkIn({
    String? parcelId,
    double? lat,
    double? lng,
    DateTime? occurredAt,
    String? idempotencyKey,
  }) async {
    final res = await _api.authPost(ApiConfig.workerCheckIn, {
      if (parcelId != null) 'parcelId': parcelId,
      if (lat != null) 'lat': lat,
      if (lng != null) 'lng': lng,
      if (occurredAt != null) 'occurredAt': occurredAt.toUtc().toIso8601String(),
    }, idempotencyKey: idempotencyKey);
    final data = res['data'] as Map<String, dynamic>;
    return AttendanceModel.fromJson(data['attendance'] as Map<String, dynamic>);
  }

  Future<AttendanceModel> checkOut({
    String? parcelId,
    DateTime? occurredAt,
    String? idempotencyKey,
  }) async {
    final res = await _api.authPost(ApiConfig.workerCheckOut, {
      if (parcelId != null) 'parcelId': parcelId,
      if (occurredAt != null) 'occurredAt': occurredAt.toUtc().toIso8601String(),
    }, idempotencyKey: idempotencyKey);
    return _attendance(res);
  }

  /// The manager's daily board.
  Future<List<AttendanceModel>> attendanceForDate({String? parcelId, String? date}) async {
    final params = <String>[
      if (parcelId != null) 'parcelId=$parcelId',
      if (date != null) 'date=$date',
    ];
    final res = await _api.authGet(
      params.isEmpty ? ApiConfig.attendance : '${ApiConfig.attendance}?${params.join('&')}',
    );
    final list = (res['data'] as Map<String, dynamic>)['attendance'] as List? ?? const [];
    return list.map((a) => AttendanceModel.fromJson(a as Map<String, dynamic>)).toList();
  }

  /// One worker's month, for the calendar view (FR1.31).
  Future<List<AttendanceModel>> attendanceForMonth(String workerId, {String? month}) async {
    final url = month == null
        ? ApiConfig.workerAttendance(workerId)
        : '${ApiConfig.workerAttendance(workerId)}?month=$month';
    final res = await _api.authGet(url);
    final list = (res['data'] as Map<String, dynamic>)['attendance'] as List? ?? const [];
    return list.map((a) => AttendanceModel.fromJson(a as Map<String, dynamic>)).toList();
  }

  /// Correct a recorded day. The reason is mandatory and stored with the
  /// manager's id (FR1.30) — a record that can change without trace is worth
  /// nothing as evidence.
  Future<AttendanceModel> override(String attendanceId,
      {String? status, required String reason}) async {
    final res = await _api.authPatch(ApiConfig.attendanceRecord(attendanceId), {
      if (status != null) 'status': status,
      'reason': reason.trim(),
    });
    return _attendance(res);
  }

  /// Mark a day by hand — absent, on leave — without the worker's device.
  Future<AttendanceModel> recordDay(
    String workerId, {
    required String status,
    required String reason,
    String? workDate,
  }) async {
    final res = await _api.authPost(ApiConfig.workerAttendance(workerId), {
      'status': status,
      'reason': reason.trim(),
      if (workDate != null) 'workDate': workDate,
    });
    return _attendance(res);
  }

  // ── Wages and ratings ─────────────────────────────────────────────────────

  /// The month's pay with its full breakdown. A worker may read their own
  /// without any parcel access (FR1.11).
  Future<WageStatement> wages(String workerId, {String? month}) async {
    final url = month == null
        ? ApiConfig.workerWages(workerId)
        : '${ApiConfig.workerWages(workerId)}?month=$month';
    final res = await _api.authGet(url);
    return WageStatement.fromJson(res['data'] as Map<String, dynamic>);
  }

  /// FR1.33 requires at least 10 characters of feedback; the server enforces it.
  /// [trainingTopics] come from `trainingTopicLabels` (M1 FE-7).
  Future<void> rate(String workerId, {required int stars, required String feedback,
      List<String> trainingTopics = const [], String? trainingNote}) =>
      _api.authPost(ApiConfig.workerRatings(workerId), {
        'stars': stars,
        'feedback': feedback.trim(),
        if (trainingTopics.isNotEmpty) 'trainingTopics': trainingTopics,
        if (trainingNote != null && trainingNote.trim().isNotEmpty) 'trainingNote': trainingNote.trim(),
      });

  Future<List<WorkerRating>> ratings(String workerId) async {
    final res = await _api.authGet(ApiConfig.workerRatings(workerId));
    return [
      for (final r in ((res['data'] as Map)['ratings'] as List?) ?? const [])
        WorkerRating.fromJson((r as Map).cast<String, dynamic>()),
    ];
  }

  /// The month-by-month trend (M1 FE-7).
  Future<WorkerPerformance> performance(String workerId, {int months = 6}) async {
    final res = await _api.authGet('${ApiConfig.workerPerformance(workerId)}?months=$months');
    return WorkerPerformance.fromJson((res['data'] as Map).cast<String, dynamic>());
  }

  // ── Hiring ────────────────────────────────────────────────────────────────

  /// Workers in the manager's region — or, with [query], anyone on Cropsify
  /// matching it by name, area, skill or full phone number.
  Future<WorkerDirectoryPage> directory({String? query, int limit = 30, int offset = 0}) async {
    final params = <String>[
      if (query != null && query.trim().isNotEmpty) 'q=${Uri.encodeComponent(query.trim())}',
      'limit=$limit',
      if (offset > 0) 'offset=$offset',
    ];
    final res = await _api.authGet('${ApiConfig.workerDirectory}?${params.join('&')}');
    final data = res['data'] as Map<String, dynamic>;
    return WorkerDirectoryPage(
      region: (data['region'] as List? ?? const []).map((r) => '$r').toList(),
      workers: (data['workers'] as List? ?? const [])
          .map((w) => WorkerCandidate.fromJson(w as Map<String, dynamic>))
          .toList(),
    );
  }

  /// The signed-in worker's own listing.
  Future<WorkerProfile> myProfile() async {
    final res = await _api.authGet(ApiConfig.workerMyProfile);
    return _profile(res);
  }

  /// Fields left null are kept; an empty [location] clears it.
  Future<WorkerProfile> updateMyProfile({
    String? location,
    List<String>? skills,
    int? yearsExperience,
    bool? isAvailable,
  }) async {
    final res = await _api.authPut(ApiConfig.workerMyProfile, {
      if (location != null) 'location': location.trim(),
      if (skills != null) 'skills': skills,
      if (yearsExperience != null) 'yearsExperience': yearsExperience,
      if (isAvailable != null) 'isAvailable': isAvailable,
    });
    return _profile(res);
  }

  WorkerProfile _profile(Map<String, dynamic> res) {
    final data = res['data'] as Map<String, dynamic>;
    return WorkerProfile.fromJson(data['profile'] as Map<String, dynamic>);
  }

  WorkerModel _worker(Map<String, dynamic> res) {
    final data = res['data'] as Map<String, dynamic>;
    return WorkerModel.fromJson(data['worker'] as Map<String, dynamic>);
  }

  AttendanceModel _attendance(Map<String, dynamic> res) {
    final data = res['data'] as Map<String, dynamic>;
    return AttendanceModel.fromJson(data['attendance'] as Map<String, dynamic>);
  }
}
