import 'package:flutter/material.dart';

import '../../models.dart';
import '../../theme.dart';

/// The remaining backend shapes: messages, weather, the seasonal calendar, the
/// notification feed, the risk log and the dashboard.
///
/// Grouped in one file because each is small and they are always wired together
/// — a screen showing weather also shows the alerts and the calendar it affects.

// ═══════════════════════════════════════════════════════════════════════════
// Messages
// ═══════════════════════════════════════════════════════════════════════════

/// One landowner ↔ manager conversation, always about a specific parcel.
class ThreadModel {
  final String id;
  final String parcelId;
  final String parcelName;

  /// The *other* party — the server works out which side the caller is on.
  final String otherUserId;
  final String otherUserName;
  final String otherUserRole;
  final String? lastMessage;
  final DateTime? lastMessageAt;
  final int unreadCount;

  const ThreadModel({
    required this.id,
    required this.parcelId,
    required this.parcelName,
    required this.otherUserId,
    required this.otherUserName,
    required this.otherUserRole,
    this.lastMessage,
    this.lastMessageAt,
    this.unreadCount = 0,
  });

  factory ThreadModel.fromJson(Map<String, dynamic> j) => ThreadModel(
        id: '${j['id']}',
        parcelId: '${j['parcel_id']}',
        parcelName: j['parcel_name'] as String? ?? '',
        otherUserId: '${j['other_user_id']}',
        otherUserName: j['other_user_name'] as String? ?? '',
        otherUserRole: j['other_user_role'] as String? ?? '',
        lastMessage: j['last_message'] as String?,
        lastMessageAt: _date(j['last_message_at']),
        unreadCount: _i(j['unread_count']) ?? 0,
      );

  String get initials {
    final parts =
        otherUserName.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return '?';
    if (parts.length == 1) return parts.first[0].toUpperCase();
    return (parts.first[0] + parts.last[0]).toUpperCase();
  }

  ThreadInfo toThreadInfo({List<MessageModel> messages = const [], String? myUserId}) =>
      ThreadInfo(
        id: id,
        name: otherUserName,
        sub: parcelName,
        initials: initials,
        unread: unreadCount,
        messages: messages.map((m) => m.toChatBubble(myUserId)).toList(),
      );
}

class MessageModel {
  final String id;
  final String threadId;

  /// Null when the sender's account has gone. The conversation survives it.
  final String? senderId;
  final String? senderName;
  final String body;
  final DateTime? readAt;
  final DateTime? createdAt;

  const MessageModel({
    required this.id,
    required this.threadId,
    required this.body,
    this.senderId,
    this.senderName,
    this.readAt,
    this.createdAt,
  });

  factory MessageModel.fromJson(Map<String, dynamic> j) => MessageModel(
        id: '${j['id']}',
        threadId: '${j['thread_id']}',
        senderId: j['sender_id'] as String?,
        senderName: j['sender_name'] as String?,
        body: j['body'] as String? ?? '',
        readAt: _date(j['read_at']),
        createdAt: _date(j['created_at']),
      );

  ChatBubble toChatBubble(String? myUserId) =>
      ChatBubble(me: myUserId != null && senderId == myUserId, text: body);
}

// ═══════════════════════════════════════════════════════════════════════════
// Weather
// ═══════════════════════════════════════════════════════════════════════════

/// A parcel's weather, served from the cache the poller fills (ER28).
class ParcelWeather {
  final String parcelId;
  final WeatherReading? current;
  final List<DailyForecast> forecast;
  final List<WeatherAlert> alerts;

  /// False when the parcel has never been polled — the screen must say so
  /// rather than draw an empty chart that reads as calm weather.
  final bool hasData;

  const ParcelWeather({
    required this.parcelId,
    required this.forecast,
    required this.alerts,
    required this.hasData,
    this.current,
  });

  factory ParcelWeather.fromJson(Map<String, dynamic> j) {
    final forecast = j['forecast'];
    final alerts = j['alerts'];
    return ParcelWeather(
      parcelId: '${j['parcelId']}',
      current: j['current'] == null
          ? null
          : WeatherReading.fromJson((j['current'] as Map).cast<String, dynamic>()),
      forecast: forecast is List
          ? forecast
              .whereType<Map>()
              .map((f) => DailyForecast.fromJson(f.cast<String, dynamic>()))
              .toList()
          : const [],
      alerts: alerts is List
          ? alerts
              .whereType<Map>()
              .map((a) => WeatherAlert.fromJson(a.cast<String, dynamic>()))
              .toList()
          : const [],
      hasData: j['hasData'] == true,
    );
  }
}

class WeatherReading {
  final double? tempC;
  final double? feelsLikeC;
  final int? humidityPct;
  final double? windKmh;
  final double? uvIndex;
  final String? condition;
  final DateTime? observedAt;

  /// How old the reading is, and whether the server considers it stale. Shown
  /// rather than hidden: presenting an hours-old reading as "now" would turn an
  /// approximation into a lie (LI-7).
  final int ageMinutes;
  final bool stale;

  const WeatherReading({
    this.tempC,
    this.feelsLikeC,
    this.humidityPct,
    this.windKmh,
    this.uvIndex,
    this.condition,
    this.observedAt,
    this.ageMinutes = 0,
    this.stale = false,
  });

  factory WeatherReading.fromJson(Map<String, dynamic> j) => WeatherReading(
        tempC: _d(j['temp_c']),
        feelsLikeC: _d(j['feels_like_c']),
        humidityPct: _i(j['humidity_pct']),
        windKmh: _d(j['wind_kmh']),
        uvIndex: _d(j['uv_index']),
        condition: j['condition'] as String?,
        observedAt: _date(j['observed_at']),
        ageMinutes: _i(j['ageMinutes']) ?? 0,
        stale: j['stale'] == true,
      );
}

class DailyForecast {
  final String forecastDate;
  final double? minC;
  final double? maxC;
  final double windKmh;
  final double rainMm;
  final int rainProbabilityPct;
  final String? condition;
  final String? conditionCode;

  const DailyForecast({
    required this.forecastDate,
    this.minC,
    this.maxC,
    this.windKmh = 0,
    this.rainMm = 0,
    this.rainProbabilityPct = 0,
    this.condition,
    this.conditionCode,
  });

  factory DailyForecast.fromJson(Map<String, dynamic> j) => DailyForecast(
        forecastDate: '${j['forecastDate'] ?? j['forecast_date']}',
        minC: _d(j['minC'] ?? j['min_c']),
        maxC: _d(j['maxC'] ?? j['max_c']),
        windKmh: _d(j['windKmh'] ?? j['wind_kmh']) ?? 0,
        rainMm: _d(j['rainMm'] ?? j['rain_mm']) ?? 0,
        rainProbabilityPct:
            _i(j['rainProbabilityPct'] ?? j['rain_probability_pct']) ?? 0,
        condition: (j['condition'] ?? j['conditionCode']) as String?,
        conditionCode: (j['conditionCode'] ?? j['condition_code']) as String?,
      );
}

/// An extreme-weather warning. Undismissable until acknowledged (FR8.8), which
/// is why the acknowledgement is a stored fact rather than client-side state.
class WeatherAlert {
  final String id;
  final String parcelId;
  final String? parcelName;

  /// `storm`, `frost`, `heatwave`, `heavy_rain` or `high_wind`.
  final String eventType;

  /// `watch`, `warning` or `severe`.
  final String severity;
  final String forecastDate;
  final String headline;
  final String? detail;

  /// Crop-specific field actions (FR8.9) — an alert without them is just alarm.
  final List<String> recommendations;
  final String? acknowledgedBy;
  final DateTime? acknowledgedAt;

  const WeatherAlert({
    required this.id,
    required this.parcelId,
    required this.eventType,
    required this.severity,
    required this.forecastDate,
    required this.headline,
    this.parcelName,
    this.detail,
    this.recommendations = const [],
    this.acknowledgedBy,
    this.acknowledgedAt,
  });

  factory WeatherAlert.fromJson(Map<String, dynamic> j) {
    final recs = j['recommendations'];
    return WeatherAlert(
      id: '${j['id']}',
      parcelId: '${j['parcel_id']}',
      parcelName: j['parcel_name'] as String?,
      eventType: j['event_type'] as String? ?? '',
      severity: j['severity'] as String? ?? 'warning',
      forecastDate: '${j['forecast_date']}',
      headline: j['headline'] as String? ?? '',
      detail: j['detail'] as String?,
      recommendations:
          recs is List ? recs.map((r) => '$r').toList() : const [],
      acknowledgedBy: j['acknowledged_by'] as String?,
      acknowledgedAt: _date(j['acknowledged_at']),
    );
  }

  bool get isAcknowledged => acknowledgedAt != null;
  bool get isSevere => severity == 'severe';
}

/// A day rated for spraying (FR8.10), with the reasons — a manager told
/// "Unsafe" with no explanation sprays anyway.
class SprayWindow {
  final String date;

  /// `safe`, `caution` or `unsafe`.
  final String rating;
  final List<String> reasons;
  final double windKmh;
  final double rainMm;
  final int rainProbabilityPct;

  const SprayWindow({
    required this.date,
    required this.rating,
    required this.reasons,
    this.windKmh = 0,
    this.rainMm = 0,
    this.rainProbabilityPct = 0,
  });

  factory SprayWindow.fromJson(Map<String, dynamic> j) {
    final reasons = j['reasons'];
    return SprayWindow(
      date: '${j['date']}',
      rating: j['rating'] as String? ?? 'safe',
      reasons: reasons is List ? reasons.map((r) => '$r').toList() : const [],
      windKmh: _d(j['windKmh']) ?? 0,
      rainMm: _d(j['rainMm']) ?? 0,
      rainProbabilityPct: _i(j['rainProbabilityPct']) ?? 0,
    );
  }

  Color get color => switch (rating) {
        'unsafe' => AppColors.clay,
        'caution' => AppColors.amber,
        _ => AppColors.forest,
      };

  String get label => switch (rating) {
        'unsafe' => 'Unsafe',
        'caution' => 'Caution',
        _ => 'Safe',
      };
}

// ═══════════════════════════════════════════════════════════════════════════
// Seasonal plan and crop calendar
// ═══════════════════════════════════════════════════════════════════════════

class SeasonalPlan {
  final String id;
  final String parcelId;
  final String? parcelName;
  final String cropId;
  final String cropName;
  final String? season;

  /// Calendar dates, 'YYYY-MM-DD'.
  final String sowingDate;
  final String harvestDate;
  final double? areaAcres;

  /// `active`, `completed` or `abandoned`.
  final String status;

  /// What the generator could not do cleanly — a sowing window already past,
  /// stage lengths it had to estimate. Surfaced, not hidden.
  final List<PlanWarning> warnings;
  final int activityCount;
  final int activitiesDone;
  final String? nextActivityDate;

  const SeasonalPlan({
    required this.id,
    required this.parcelId,
    required this.cropId,
    required this.cropName,
    required this.sowingDate,
    required this.harvestDate,
    required this.status,
    this.parcelName,
    this.season,
    this.areaAcres,
    this.warnings = const [],
    this.activityCount = 0,
    this.activitiesDone = 0,
    this.nextActivityDate,
  });

  factory SeasonalPlan.fromJson(Map<String, dynamic> j) {
    final warnings = j['warnings'];
    return SeasonalPlan(
      id: '${j['id']}',
      parcelId: '${j['parcel_id']}',
      parcelName: j['parcel_name'] as String?,
      cropId: '${j['crop_id']}',
      cropName: j['crop_name'] as String? ?? '',
      season: j['season'] as String?,
      sowingDate: '${j['sowing_date']}',
      harvestDate: '${j['harvest_date']}',
      areaAcres: _d(j['area_acres']),
      status: j['status'] as String? ?? 'active',
      warnings: warnings is List
          ? warnings
              .whereType<Map>()
              .map((w) => PlanWarning.fromJson(w.cast<String, dynamic>()))
              .toList()
          : const [],
      activityCount: _i(j['activity_count']) ?? 0,
      activitiesDone: _i(j['activities_done']) ?? 0,
      nextActivityDate:
          j['next_activity_date'] == null ? null : '${j['next_activity_date']}',
    );
  }

  double get progress =>
      activityCount == 0 ? 0 : activitiesDone / activityCount;
}

class PlanWarning {
  final String code;
  final String message;

  const PlanWarning({required this.code, required this.message});

  factory PlanWarning.fromJson(Map<String, dynamic> j) => PlanWarning(
        code: j['code'] as String? ?? '',
        message: j['message'] as String? ?? '',
      );
}

class PlanActivity {
  final String id;
  final String planId;
  final String? parcelId;
  final String? parcelName;
  final String? cropName;

  /// `sowing`, `irrigation`, `fertilisation`, `pest_control`, `weeding`, `harvest`.
  final String activityType;
  final String title;
  final String? details;
  final String? stage;
  final String scheduledDate;

  /// Never changes. The gap between this and [scheduledDate] is what makes a
  /// weather reschedule visible as a change (FR8.5).
  final String originalDate;
  final String? rescheduleReason;

  /// `pending`, `task_created`, `done` or `skipped`.
  final String status;
  final String? taskId;

  const PlanActivity({
    required this.id,
    required this.planId,
    required this.activityType,
    required this.title,
    required this.scheduledDate,
    required this.originalDate,
    required this.status,
    this.parcelId,
    this.parcelName,
    this.cropName,
    this.details,
    this.stage,
    this.rescheduleReason,
    this.taskId,
  });

  factory PlanActivity.fromJson(Map<String, dynamic> j) => PlanActivity(
        id: '${j['id']}',
        planId: '${j['plan_id']}',
        parcelId: j['parcel_id'] as String?,
        parcelName: j['parcel_name'] as String?,
        cropName: j['crop_name'] as String?,
        activityType: j['activity_type'] as String? ?? '',
        title: j['title'] as String? ?? '',
        details: j['details'] as String?,
        stage: j['stage'] as String?,
        scheduledDate: '${j['scheduled_date']}',
        originalDate: '${j['original_date']}',
        rescheduleReason: j['reschedule_reason'] as String?,
        status: j['status'] as String? ?? 'pending',
        taskId: j['task_id'] as String?,
      );

  bool get wasMoved => scheduledDate != originalDate;
  bool get hasTask => taskId != null;

  IconData get icon => switch (activityType) {
        'sowing' => Icons.grass_outlined,
        'irrigation' => Icons.water_drop_outlined,
        'fertilisation' => Icons.science_outlined,
        'pest_control' => Icons.pest_control_outlined,
        'weeding' => Icons.content_cut_outlined,
        'harvest' => Icons.agriculture_outlined,
        _ => Icons.event_outlined,
      };
}

// ═══════════════════════════════════════════════════════════════════════════
// Notification feed
// ═══════════════════════════════════════════════════════════════════════════

class NotificationModel {
  final String id;
  final String type;
  final String title;
  final String? body;
  final String? entityType;
  final String? entityId;
  final bool isRead;
  final DateTime? createdAt;

  const NotificationModel({
    required this.id,
    required this.type,
    required this.title,
    required this.isRead,
    this.body,
    this.entityType,
    this.entityId,
    this.createdAt,
  });

  factory NotificationModel.fromJson(Map<String, dynamic> j) => NotificationModel(
        id: '${j['id']}',
        type: j['type'] as String? ?? '',
        title: j['title'] as String? ?? '',
        body: j['body'] as String?,
        entityType: j['entity_type'] as String?,
        entityId: j['entity_id'] as String?,
        isRead: j['is_read'] == true,
        createdAt: _date(j['created_at']),
      );

  /// Which family the notification belongs to, for the icon and the tag.
  /// Declared here rather than per-screen so the feed and the badge agree.
  ({IconData icon, Color tone, String tag}) get presentation => switch (type) {
        'weather_alert' => (icon: Icons.thunderstorm_outlined, tone: AppColors.clay, tag: 'WEATHER'),
        'satellite_anomaly' => (icon: Icons.satellite_alt_outlined, tone: AppColors.clay, tag: 'SATELLITE'),
        'disease_detected' => (icon: Icons.coronavirus_outlined, tone: AppColors.clay, tag: 'DISEASE'),
        'budget_threshold' => (icon: Icons.account_balance_wallet_outlined, tone: AppColors.clay, tag: 'BUDGET'),
        'task_escalated' => (icon: Icons.priority_high, tone: AppColors.clay, tag: 'OVERDUE'),
        'task_assigned' => (icon: Icons.assignment_outlined, tone: AppColors.forest, tag: 'TASK'),
        'task_submitted' => (icon: Icons.fact_check_outlined, tone: AppColors.brassDeep, tag: 'REVIEW'),
        'task_approved' => (icon: Icons.check_circle_outline, tone: AppColors.forest, tag: 'TASK'),
        'task_rejected' => (icon: Icons.undo_outlined, tone: AppColors.amber, tag: 'TASK'),
        'expense_submitted' => (icon: Icons.receipt_long_outlined, tone: AppColors.brassDeep, tag: 'EXPENSE'),
        'expense_approved' => (icon: Icons.check_circle_outline, tone: AppColors.forest, tag: 'EXPENSE'),
        'expense_rejected' => (icon: Icons.cancel_outlined, tone: AppColors.amber, tag: 'EXPENSE'),
        'message_received' => (icon: Icons.chat_bubble_outline, tone: AppColors.forest, tag: 'MESSAGE'),
        'calendar_activity_due' => (icon: Icons.event_outlined, tone: AppColors.brassDeep, tag: 'CALENDAR'),
        'calendar_rescheduled' => (icon: Icons.event_repeat_outlined, tone: AppColors.amber, tag: 'CALENDAR'),
        'daily_briefing' => (icon: Icons.wb_sunny_outlined, tone: AppColors.brassDeep, tag: 'BRIEFING'),
        'manager_assigned' => (icon: Icons.person_add_alt, tone: AppColors.forest, tag: 'MANAGER'),
        _ => (icon: Icons.notifications_none, tone: AppColors.moss, tag: 'UPDATE'),
      };

  NotifItem toNotifItem() {
    final p = presentation;
    return NotifItem(
      title: title,
      body: body ?? '',
      time: createdAt == null ? '' : _relative(createdAt!),
      unread: !isRead,
      tag: p.tag,
      icon: p.icon,
      tone: p.tone,
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Risk log
// ═══════════════════════════════════════════════════════════════════════════

/// One entry from the append-only Risk Log (FR3.5).
class RiskEntry {
  final String id;
  final String parcelId;
  final String? parcelName;

  /// `satellite`, `weather`, `disease`, `agent` or `manual`.
  final String source;
  final String riskType;
  final String severity;
  final String headline;
  final String? detail;

  /// What the system did on its own. Usually not empty — that is the point.
  final String? actionTaken;
  final String? taskId;
  final String? assignedToName;

  /// `open`, `assigned`, `resolved` or `dismissed`.
  final String status;
  final DateTime? detectedAt;
  final DateTime? resolvedAt;
  final String? resolutionNote;

  const RiskEntry({
    required this.id,
    required this.parcelId,
    required this.source,
    required this.riskType,
    required this.severity,
    required this.headline,
    required this.status,
    this.parcelName,
    this.detail,
    this.actionTaken,
    this.taskId,
    this.assignedToName,
    this.detectedAt,
    this.resolvedAt,
    this.resolutionNote,
  });

  factory RiskEntry.fromJson(Map<String, dynamic> j) => RiskEntry(
        id: '${j['id']}',
        parcelId: '${j['parcel_id']}',
        parcelName: j['parcel_name'] as String?,
        source: j['source'] as String? ?? '',
        riskType: j['risk_type'] as String? ?? '',
        severity: j['severity'] as String? ?? 'medium',
        headline: j['headline'] as String? ?? '',
        detail: j['detail'] as String?,
        actionTaken: j['action_taken'] as String?,
        taskId: j['task_id'] as String?,
        assignedToName: j['assigned_to_name'] as String?,
        status: j['status'] as String? ?? 'open',
        detectedAt: _date(j['detected_at']),
        resolvedAt: _date(j['resolved_at']),
        resolutionNote: j['resolution_note'] as String?,
      );

  bool get isOpen => status == 'open' || status == 'assigned';
  bool get isCritical => severity == 'critical' || severity == 'high';
}

// ═══════════════════════════════════════════════════════════════════════════
// Dashboard and briefing
// ═══════════════════════════════════════════════════════════════════════════

class DashboardData {
  final int parcelCount;
  final double totalAcres;
  final int tasksPending;
  final int tasksOverdue;
  final int tasksAwaitingReview;
  final int pendingExpenses;
  final double pendingAmountPkr;
  final double allocatedPkr;
  final double spentPkr;

  /// Null when no budget is set. "No budget" and "nothing spent" are different
  /// answers and a progress bar cannot show both.
  final int? utilisationPct;
  final int weatherAlerts;
  final int openRisks;
  final int criticalRisks;
  final int workersRegistered;
  final int workersPresentToday;
  final String? nextActivityDate;
  final int activitiesDueThisWeek;
  final int unreadNotifications;
  final int unreadMessages;

  const DashboardData({
    this.parcelCount = 0,
    this.totalAcres = 0,
    this.tasksPending = 0,
    this.tasksOverdue = 0,
    this.tasksAwaitingReview = 0,
    this.pendingExpenses = 0,
    this.pendingAmountPkr = 0,
    this.allocatedPkr = 0,
    this.spentPkr = 0,
    this.utilisationPct,
    this.weatherAlerts = 0,
    this.openRisks = 0,
    this.criticalRisks = 0,
    this.workersRegistered = 0,
    this.workersPresentToday = 0,
    this.nextActivityDate,
    this.activitiesDueThisWeek = 0,
    this.unreadNotifications = 0,
    this.unreadMessages = 0,
  });

  factory DashboardData.fromJson(Map<String, dynamic> j) {
    Map<String, dynamic> sub(String key) =>
        (j[key] as Map?)?.cast<String, dynamic>() ?? const {};

    final parcels = sub('parcels');
    final tasks = sub('tasks');
    final finance = sub('finance');
    final alerts = sub('alerts');
    final workers = sub('workers');
    final calendar = sub('calendar');
    final unread = sub('unread');

    return DashboardData(
      parcelCount: _i(parcels['count']) ?? 0,
      totalAcres: _d(parcels['totalAcres']) ?? 0,
      tasksPending: _i(tasks['pending']) ?? 0,
      tasksOverdue: _i(tasks['overdue']) ?? 0,
      tasksAwaitingReview: _i(tasks['awaitingReview']) ?? 0,
      pendingExpenses: _i(finance['pendingExpenses']) ?? 0,
      pendingAmountPkr: _d(finance['pendingAmountPkr']) ?? 0,
      allocatedPkr: _d(finance['allocatedPkr']) ?? 0,
      spentPkr: _d(finance['spentPkr']) ?? 0,
      utilisationPct: _i(finance['utilisationPct']),
      weatherAlerts: _i(alerts['weather']) ?? 0,
      openRisks: _i(alerts['risks']) ?? 0,
      criticalRisks: _i(alerts['critical']) ?? 0,
      workersRegistered: _i(workers['registered']) ?? 0,
      workersPresentToday: _i(workers['presentToday']) ?? 0,
      nextActivityDate:
          calendar['next'] == null ? null : '${calendar['next']}',
      activitiesDueThisWeek: _i(calendar['dueThisWeek']) ?? 0,
      unreadNotifications: _i(unread['notifications']) ?? 0,
      unreadMessages: _i(unread['messages']) ?? 0,
    );
  }
}

/// The morning briefing (FR1.18). Every line states a figure the landowner
/// could go and verify — it is composed from live data, not generated.
class Briefing {
  final String headline;
  final List<BriefingLine> lines;
  final bool needsAttention;
  final DashboardData? overview;

  const Briefing({
    required this.headline,
    required this.lines,
    required this.needsAttention,
    this.overview,
  });

  factory Briefing.fromJson(Map<String, dynamic> j) {
    final lines = j['lines'];
    return Briefing(
      headline: j['headline'] as String? ?? '',
      lines: lines is List
          ? lines
              .whereType<Map>()
              .map((l) => BriefingLine.fromJson(l.cast<String, dynamic>()))
              .toList()
          : const [],
      needsAttention: j['needsAttention'] == true,
      overview: j['overview'] == null
          ? null
          : DashboardData.fromJson((j['overview'] as Map).cast<String, dynamic>()),
    );
  }
}

class BriefingLine {
  final String kind;

  /// `urgent`, `action` or `neutral`.
  final String tone;
  final String text;

  const BriefingLine({required this.kind, required this.tone, required this.text});

  factory BriefingLine.fromJson(Map<String, dynamic> j) => BriefingLine(
        kind: j['kind'] as String? ?? '',
        tone: j['tone'] as String? ?? 'neutral',
        text: j['text'] as String? ?? '',
      );

  Color get color => switch (tone) {
        'urgent' => AppColors.clay,
        'action' => AppColors.brassDeep,
        _ => AppColors.moss,
      };
}

double? _d(dynamic v) => v == null ? null : double.tryParse(v.toString());
int? _i(dynamic v) => v == null ? null : int.tryParse(v.toString());
DateTime? _date(dynamic v) => v == null ? null : DateTime.tryParse('$v')?.toLocal();

/// '2h ago', '3d ago' — the feed's relative stamp.
String _relative(DateTime d) {
  final diff = DateTime.now().difference(d);
  if (diff.inMinutes < 1) return 'just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
  if (diff.inHours < 24) return '${diff.inHours}h ago';
  if (diff.inDays < 7) return '${diff.inDays}d ago';
  return '${(diff.inDays / 7).floor()}w ago';
}
