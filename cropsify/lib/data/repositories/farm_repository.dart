import '../../models.dart' show ChatContact;
import '../api/api_config.dart';
import '../api/api_service.dart';
import '../api/realtime_service.dart';
import '../models/farm_models.dart';
import '../models/irrigation_model.dart';

/// Wraps the remaining endpoints: messages, weather, the seasonal calendar, the
/// notification feed, the risk log and the dashboard.
///
/// One class because each is a handful of calls and they are always used
/// together — a home screen asks for the dashboard, the briefing and the feed in
/// the same breath.
class FarmRepository {
  final ApiService _api;
  final RealtimeService _live;
  FarmRepository([ApiService? api, RealtimeService? live])
      : _api = api ?? ApiService(),
        _live = live ?? RealtimeService();

  // ═══ Messages ═══════════════════════════════════════════════════════════

  Future<({List<ThreadModel> threads, int unreadTotal})> threads() async {
    final res = await _api.authGet(ApiConfig.threads);
    final data = res['data'] as Map<String, dynamic>;
    final list = data['threads'] as List? ?? const [];
    return (
      threads: list.map((t) => ThreadModel.fromJson(t as Map<String, dynamic>)).toList(),
      unreadTotal: int.tryParse('${data['unreadTotal']}') ?? 0,
    );
  }

  /// Open the conversation for a parcel, or return the existing one. A manager
  /// need not name anybody — the other side can only be that parcel's landowner.
  /// Start (or continue) the conversation with [userId] about [parcelId]. The
  /// server decides whether the pair may talk: landowner ↔ manager ↔ worker.
  /// [managerId] is the older name for the other person.
  Future<ThreadModel> openThread({required String parcelId, String? userId, String? managerId}) async {
    final res = await _api.authPost(ApiConfig.threads, {
      'parcelId': parcelId,
      if (userId != null) 'userId': userId,
      if (managerId != null) 'managerId': managerId,
    });
    final data = res['data'] as Map<String, dynamic>;
    return ThreadModel.fromJson(data['thread'] as Map<String, dynamic>);
  }

  /// Everyone this user may start a conversation with, per parcel.
  /// Unread messages across every conversation — what the mail icon's dot shows.
  Future<int> unreadMessages() async {
    final res = await _api.authGet(ApiConfig.messagesUnread);
    return int.tryParse('${(res['data'] as Map<String, dynamic>)['unreadTotal']}') ?? 0;
  }

  Future<List<ChatContact>> contacts() async {
    final res = await _api.authGet(ApiConfig.messageContacts);
    final list = (res['data'] as Map<String, dynamic>)['contacts'] as List? ?? const [];
    return list.map((c) => ChatContact.fromJson(c as Map<String, dynamic>)).toList();
  }

  /// Upload a recorded voice message (.m4a); returns its attachment id.
  Future<String> uploadVoice(String filePath, {String? idempotencyKey}) async {
    final res = await _api.authPostFile(
      ApiConfig.attachments,
      filePath,
      fieldName: 'file',
      fields: const {'kind': 'voice_message'},
      idempotencyKey: idempotencyKey,
    );
    final attachment = (res['data'] as Map<String, dynamic>)['attachment'] as Map<String, dynamic>;
    return '${attachment['id']}';
  }

  Future<MessageModel> sendVoice(String threadId, String attachmentId, int durationMs,
      {String? idempotencyKey}) async {
    final res = await _api.authPost(ApiConfig.thread(threadId), {
      'kind': 'voice',
      'attachmentId': attachmentId,
      'durationMs': durationMs,
    }, idempotencyKey: idempotencyKey);
    final data = res['data'] as Map<String, dynamic>;
    return MessageModel.fromJson(data['message'] as Map<String, dynamic>);
  }

  /// A voice message's audio, to play it.
  Future<List<int>> voiceBytes(String attachmentId) =>
      _api.authGetBytes(ApiConfig.attachmentFile(attachmentId));

  /// Reading the thread marks the other side's messages read, server-side.
  ///
  /// [before] is a cursor, not an offset: a conversation grows while it is being
  /// read, and an offset would skip or repeat lines as messages arrive.
  Future<({ThreadModel thread, List<MessageModel> messages})> messages(
    String threadId, {
    DateTime? before,
    int limit = 50,
  }) async {
    final params = <String>[
      'limit=$limit',
      if (before != null) 'before=${before.toUtc().toIso8601String()}',
    ];
    final res = await _api.authGet('${ApiConfig.thread(threadId)}?${params.join('&')}');
    final data = res['data'] as Map<String, dynamic>;
    final list = data['messages'] as List? ?? const [];
    return (
      thread: ThreadModel.fromJson(data['thread'] as Map<String, dynamic>),
      messages: list.map((m) => MessageModel.fromJson(m as Map<String, dynamic>)).toList(),
    );
  }

  Future<MessageModel> sendMessage(String threadId, String body, {String? idempotencyKey}) async {
    final res = await _api.authPost(ApiConfig.thread(threadId), {'body': body.trim()},
        idempotencyKey: idempotencyKey);
    final data = res['data'] as Map<String, dynamic>;
    return MessageModel.fromJson(data['message'] as Map<String, dynamic>);
  }

  Future<void> markThreadRead(String threadId) =>
      _api.authPost(ApiConfig.threadRead(threadId), {});

  // Live: the server pushes a message to the other person's open app over the
  // socket the moment it is sent (`message.new`), instead of being polled.

  void connectLive() => _live.connect();
  Future<void> disconnectLive() => _live.disconnect();
  bool get isLive => _live.isConnected;

  /// True when the socket comes up (re-read what was missed), false on a drop.
  Stream<bool> get liveConnection => _live.connection;

  /// Messages sent to this user, as they are sent.
  Stream<MessageModel> incomingMessages() => _live.events
      .where((e) => e.name == 'message.new' && e.data['message'] is Map)
      .map((e) => MessageModel.fromJson((e.data['message'] as Map).cast<String, dynamic>()));

  // ═══ Weather ════════════════════════════════════════════════════════════

  /// Every parcel the user can see, with its latest reading — the switcher row.
  Future<List<ParcelWeatherSummary>> weatherSummaries() async {
    final res = await _api.authGet(ApiConfig.weatherParcels);
    final list = (res['data'] as Map<String, dynamic>)['parcels'] as List? ?? const [];
    return list
        .map((p) => ParcelWeatherSummary.fromJson(p as Map<String, dynamic>))
        .toList();
  }

  /// Current conditions, the week ahead and anything outstanding.
  ///
  /// Served from the cache the poller fills; the server fetches afresh first
  /// when the stored reading is over half an hour old. Check `current.stale`
  /// before presenting the reading as now.
  Future<ParcelWeather> weatherFor(String parcelId, {int days = 7}) async {
    final res = await _api.authGet('${ApiConfig.parcelWeather(parcelId)}?days=$days');
    return ParcelWeather.fromJson(res['data'] as Map<String, dynamic>);
  }

  Future<List<SprayWindow>> sprayWindows(String parcelId, {int days = 5}) async {
    final res = await _api.authGet('${ApiConfig.sprayWindows(parcelId)}?days=$days');
    final list = (res['data'] as Map<String, dynamic>)['windows'] as List? ?? const [];
    return list.map((w) => SprayWindow.fromJson(w as Map<String, dynamic>)).toList();
  }

  Future<List<WeatherAlert>> weatherAlerts({String? parcelId}) async {
    final res = await _api.authGet(
      parcelId == null ? ApiConfig.weatherAlerts : '${ApiConfig.weatherAlerts}?parcelId=$parcelId',
    );
    final list = (res['data'] as Map<String, dynamic>)['alerts'] as List? ?? const [];
    return list.map((a) => WeatherAlert.fromJson(a as Map<String, dynamic>)).toList();
  }

  /// FR8.4 / FR8.9: advice for the parcel's crop and growth stage.
  Future<WeatherAdvisory> weatherAdvisory(String parcelId) async {
    final res = await _api.authGet(ApiConfig.weatherAdvisory(parcelId));
    return WeatherAdvisory.fromJson(res['data'] as Map<String, dynamic>);
  }

  /// M1 FE-9: when the parcel next needs water, how much, and the calendar against it.
  Future<IrrigationPlan> irrigationPlan(String parcelId) async {
    final res = await _api.authGet(ApiConfig.weatherIrrigation(parcelId));
    final data = res['data'] as Map<String, dynamic>;
    return IrrigationPlan.fromJson(data['irrigation'] as Map<String, dynamic>);
  }

  /// Puts the plan's watering on the calendar as a task for the parcel's manager.
  /// [date] must be a day the plan marks "irrigate"; the server sets the amount.
  Future<IrrigationScheduled> scheduleIrrigation(String parcelId, {String? date}) async {
    final res = await _api.authPost(ApiConfig.weatherIrrigationSchedule(parcelId), {
      if (date != null) 'date': date,
    });
    return IrrigationScheduled.fromJson(res['data'] as Map<String, dynamic>);
  }

  /// FR8.6: past weather between two dates ('YYYY-MM-DD'), at most two years.
  Future<WeatherHistory> weatherHistory(String parcelId, {String? from, String? to}) async {
    final query = [
      if (from != null) 'from=$from',
      if (to != null) 'to=$to',
    ].join('&');
    final url = ApiConfig.weatherHistory(parcelId);
    final res = await _api.authGet(query.isEmpty ? url : '$url?$query');
    return WeatherHistory.fromJson(res['data'] as Map<String, dynamic>);
  }

  /// FR8.8: the card stays up until somebody says they have seen it.
  Future<WeatherAlert> acknowledgeAlert(String alertId) async {
    final res = await _api.authPost(ApiConfig.weatherAck(alertId), {});
    final data = res['data'] as Map<String, dynamic>;
    return WeatherAlert.fromJson(data['alert'] as Map<String, dynamic>);
  }

  // ═══ Seasonal plan and crop calendar ════════════════════════════════════

  Future<List<SeasonalPlan>> plans({String? parcelId, String? status}) async {
    final params = <String>[
      if (parcelId != null) 'parcelId=$parcelId',
      if (status != null) 'status=$status',
    ];
    final res = await _api.authGet(
      params.isEmpty ? ApiConfig.plans : '${ApiConfig.plans}?${params.join('&')}',
    );
    final list = (res['data'] as Map<String, dynamic>)['plans'] as List? ?? const [];
    return list.map((p) => SeasonalPlan.fromJson(p as Map<String, dynamic>)).toList();
  }

  Future<({SeasonalPlan plan, List<PlanActivity> activities})> plan(String id) async {
    final res = await _api.authGet(ApiConfig.plan(id));
    final data = res['data'] as Map<String, dynamic>;
    final list = data['activities'] as List? ?? const [];
    return (
      plan: SeasonalPlan.fromJson(data['plan'] as Map<String, dynamic>),
      activities: list.map((a) => PlanActivity.fromJson(a as Map<String, dynamic>)).toList(),
    );
  }

  /// Activities across every active plan the caller can reach.
  Future<List<PlanActivity>> calendar({String? parcelId, String? from, String? to}) async {
    final params = <String>[
      if (parcelId != null) 'parcelId=$parcelId',
      if (from != null) 'from=$from',
      if (to != null) 'to=$to',
    ];
    final res = await _api.authGet(
      params.isEmpty ? ApiConfig.cropCalendar : '${ApiConfig.cropCalendar}?${params.join('&')}',
    );
    final list = (res['data'] as Map<String, dynamic>)['activities'] as List? ?? const [];
    return list.map((a) => PlanActivity.fromJson(a as Map<String, dynamic>)).toList();
  }

  /// Move an activity. The reason is mandatory: the original date is kept
  /// forever, so an unexplained move leaves a visible gap nobody can account for.
  Future<PlanActivity> rescheduleActivity(String activityId,
      {required String scheduledDate, required String reason}) async {
    final res = await _api.authPatch(ApiConfig.planActivity(activityId), {
      'scheduledDate': scheduledDate,
      'reason': reason.trim(),
    });
    return _activity(res);
  }

  Future<PlanActivity> setActivityStatus(String activityId, String status) async {
    final res = await _api.authPatch(ApiConfig.planActivityStatus(activityId),
        {'status': status});
    return _activity(res);
  }

  /// FR5.5: turn a suggested activity into real work, in one tap. The task is
  /// created through the tasks module, so it behaves like any other task.
  Future<PlanActivity> createTaskFromActivity(String activityId,
      {String? assignedTo, String? priority}) async {
    final res = await _api.authPost(ApiConfig.planActivityTask(activityId), {
      if (assignedTo != null) 'assignedTo': assignedTo,
      if (priority != null) 'priority': priority,
    });
    return _activity(res);
  }

  Future<void> completePlan(String id) => _api.authPost(ApiConfig.planComplete(id), {});
  Future<void> abandonPlan(String id) => _api.authPost(ApiConfig.planAbandon(id), {});

  /// Withdraw a plan before sowing so another crop can be chosen. The server
  /// refuses (409, `errors[plan]`) once sowing or irrigation has started.
  /// Returns how many of the plan's open tasks it cancelled.
  Future<int> replanPlan(String id) async {
    final res = await _api.authPost(ApiConfig.planReplan(id), {});
    final data = res['data'] as Map<String, dynamic>? ?? const {};
    return (data['cancelledTasks'] as num?)?.toInt() ?? 0;
  }

  // ═══ Notification feed ══════════════════════════════════════════════════

  Future<({List<NotificationModel> items, int unreadCount})> notifications({
    bool unreadOnly = false,
    int limit = 30,
  }) async {
    final res = await _api.authGet(
      '${ApiConfig.notificationFeed}?limit=$limit${unreadOnly ? '&unreadOnly=true' : ''}',
    );
    final data = res['data'] as Map<String, dynamic>;
    final list = data['notifications'] as List? ?? const [];
    return (
      items: list.map((n) => NotificationModel.fromJson(n as Map<String, dynamic>)).toList(),
      unreadCount: int.tryParse('${data['unreadCount']}') ?? 0,
    );
  }

  Future<void> markNotificationRead(String id) =>
      _api.authPatch(ApiConfig.notificationRead(id), {});

  /// This phone's push token, so notifications reach it when the app is closed.
  Future<void> registerDevice(String token, String platform) =>
      _api.authPost(ApiConfig.notificationDevices, {'token': token, 'platform': platform});

  /// Sign-out: this phone stops receiving this user's notifications.
  Future<void> unregisterDevice(String token) =>
      _api.authDelete(ApiConfig.notificationDevices, {'token': token});

  Future<int> markAllNotificationsRead() async {
    final res = await _api.authPost(ApiConfig.notificationsReadAll, {});
    return int.tryParse('${(res['data'] as Map<String, dynamic>)['updated']}') ?? 0;
  }

  // ═══ Risk log ═══════════════════════════════════════════════════════════

  Future<List<RiskEntry>> risks({String? parcelId, String? status, String? source}) async {
    final params = <String>[
      if (parcelId != null) 'parcelId=$parcelId',
      if (status != null) 'status=$status',
      if (source != null) 'source=$source',
    ];
    final res = await _api.authGet(
      params.isEmpty ? ApiConfig.risks : '${ApiConfig.risks}?${params.join('&')}',
    );
    final list = (res['data'] as Map<String, dynamic>)['risks'] as List? ?? const [];
    return list.map((r) => RiskEntry.fromJson(r as Map<String, dynamic>)).toList();
  }

  /// Close an entry. A note is required — the log exists to be read later, and
  /// "resolved" on its own tells the next person nothing.
  Future<RiskEntry> resolveRisk(String id, {required String note, String? status}) async {
    final res = await _api.authPost(ApiConfig.riskResolve(id), {
      'note': note.trim(),
      if (status != null) 'status': status,
    });
    final data = res['data'] as Map<String, dynamic>;
    return RiskEntry.fromJson(data['risk'] as Map<String, dynamic>);
  }

  // ═══ Dashboard and briefing ═════════════════════════════════════════════

  Future<DashboardData> dashboard({String? parcelId}) async {
    final res = await _api.authGet(
      parcelId == null ? ApiConfig.dashboard : '${ApiConfig.dashboard}?parcelId=$parcelId',
    );
    return DashboardData.fromJson(res['data'] as Map<String, dynamic>);
  }

  /// Composed live, so opening the app at noon shows the farm as it is now. The
  /// 07:00 push stays the record of what was sent this morning.
  Future<Briefing> briefing() async {
    final res = await _api.authGet(ApiConfig.briefing);
    return Briefing.fromJson(res['data'] as Map<String, dynamic>);
  }

  PlanActivity _activity(Map<String, dynamic> res) {
    final data = res['data'] as Map<String, dynamic>;
    return PlanActivity.fromJson(data['activity'] as Map<String, dynamic>);
  }
}
