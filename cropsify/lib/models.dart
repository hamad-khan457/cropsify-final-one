import 'package:flutter/material.dart';
import 'theme.dart';

enum ParcelStatus { healthy, watch, stressed }

extension ParcelStatusX on ParcelStatus {
  String get label => switch (this) {
        ParcelStatus.healthy => 'Healthy',
        ParcelStatus.watch => 'Watch',
        ParcelStatus.stressed => 'Stressed',
      };
  Color get color => switch (this) {
        ParcelStatus.healthy => AppColors.moss,
        ParcelStatus.watch => AppColors.amber,
        ParcelStatus.stressed => AppColors.clay,
      };
}

class Parcel {
  final String id;
  final String name;
  final String loc;
  final int acres;
  final String crop;
  final String soil;
  final double ndvi;
  final ParcelStatus status;
  const Parcel({
    required this.id,
    required this.name,
    required this.loc,
    required this.acres,
    required this.crop,
    required this.soil,
    required this.ndvi,
    required this.status,
  });

  Color get ndviColor => ndvi >= 0.6
      ? AppColors.moss
      : ndvi >= 0.5
          ? AppColors.amber
          : AppColors.clay;
}

class ManagerProfile {
  final String id;
  final String name;
  final String loc;
  final String exp;
  final double rating;
  final int parcels;
  final String done;
  final int overdue;
  final String acc;
  final bool assigned;
  final String initials;
  const ManagerProfile({
    required this.id,
    required this.name,
    required this.loc,
    required this.exp,
    required this.rating,
    required this.parcels,
    required this.done,
    required this.overdue,
    required this.acc,
    required this.assigned,
    required this.initials,
  });
}

enum TaskStatus { assigned, inProgress, submitted, pendingReview, done, approved, rejected }

extension TaskStatusX on TaskStatus {
  String get label => switch (this) {
        TaskStatus.assigned => 'Assigned',
        TaskStatus.pendingReview => 'Pending review',
        TaskStatus.inProgress => 'In progress',
        TaskStatus.submitted => 'Submitted',
        TaskStatus.done => 'Done',
        TaskStatus.approved => 'Approved',
        TaskStatus.rejected => 'Rejected',
      };
  Color get color => switch (this) {
        TaskStatus.assigned => AppColors.faint,
        TaskStatus.pendingReview => AppColors.amber,
        TaskStatus.inProgress => AppColors.slate,
        TaskStatus.submitted => AppColors.amber,
        TaskStatus.done => AppColors.faint,
        TaskStatus.approved => AppColors.moss,
        TaskStatus.rejected => AppColors.clay,
      };
}

class Subtask {
  String title;
  String details;
  bool done;
  Subtask({required this.title, this.details = '', this.done = false});
}

enum Priority { high, medium, low }

extension PriorityX on Priority {
  String get label => switch (this) {
        Priority.high => 'High',
        Priority.medium => 'Medium',
        Priority.low => 'Low',
      };
  Color get color => switch (this) {
        Priority.high => AppColors.clay,
        Priority.medium => AppColors.amber,
        Priority.low => AppColors.faint,
      };
}

class TaskItem {
  final String id;
  final String title;
  final String parcel;
  final String mgr;
  TaskStatus status;
  final int proof;
  final String when;
  final String gps;
  final Priority priority;
  final String due;
  final String from;
  final String details;
  String worker;
  final List<Subtask> subtasks;
  TaskItem({
    required this.id,
    required this.title,
    required this.parcel,
    required this.mgr,
    required this.status,
    required this.proof,
    this.when = '',
    this.gps = '',
    required this.priority,
    this.due = '',
    this.from = '',
    this.details = '',
    this.worker = '',
    List<Subtask>? subtasks,
  }) : subtasks = subtasks ?? [];
}

class ExpenseItem {
  final String id;
  String cat;
  String title;
  int amount;
  final String mgr;
  String parcel;
  final String date;
  final bool dup;
  String status;
  ExpenseItem({
    required this.id,
    required this.cat,
    required this.title,
    required this.amount,
    required this.mgr,
    required this.parcel,
    required this.date,
    required this.dup,
    required this.status,
  });

  String get amountStr => 'PKR ${_group(amount)}';
}

String _group(int n) {
  final s = n.toString();
  final buf = StringBuffer();
  for (int i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
    buf.write(s[i]);
  }
  return buf.toString();
}

String money(int n) => 'PKR ${_group(n)}';

class NotifItem {
  final String title;
  final String body;
  final String time;
  final bool unread;
  final String tag;
  final IconData icon;
  final Color tone;
  const NotifItem({
    required this.title,
    required this.body,
    required this.time,
    required this.unread,
    required this.tag,
    required this.icon,
    required this.tone,
  });

  NotifItem copyWith({bool? unread}) => NotifItem(
        title: title,
        body: body,
        time: time,
        unread: unread ?? this.unread,
        tag: tag,
        icon: icon,
        tone: tone,
      );
}

class ChatMessage {
  final bool me;
  final String text;
  const ChatMessage({required this.me, required this.text});
}

class BudgetLine {
  final String name;
  final int spent;
  final int cap;
  final int pct;
  const BudgetLine({required this.name, required this.spent, required this.cap, required this.pct});
  Color get color => pct >= 85 ? AppColors.clay : (pct >= 70 ? AppColors.amber : AppColors.moss);
}

class DonutSlice {
  final String label;
  final int pct;
  final Color color;
  const DonutSlice({required this.label, required this.pct, required this.color});
}

class Anomaly {
  final String zone;
  final String area;
  final double ndvi;
  final String cause;
  final String sev;
  final Color tone;
  const Anomaly({
    required this.zone,
    required this.area,
    required this.ndvi,
    required this.cause,
    required this.sev,
    required this.tone,
  });
}

class CropPlanOption {
  final String num;
  final String crop;
  final String price;
  final int cost;
  final String yld;
  final int profit;
  final int match;
  const CropPlanOption({
    required this.num,
    required this.crop,
    required this.price,
    required this.cost,
    required this.yld,
    required this.profit,
    required this.match,
  });
}

class ForecastDay {
  final String d;
  final int t;
  final bool rain;
  const ForecastDay({required this.d, required this.t, this.rain = false});
}

class ActivityEntry {
  final String who;
  final String act;
  final String t;
  final String i;
  const ActivityEntry({required this.who, required this.act, required this.t, required this.i});
}

/// One dated row of a crop's seasonal schedule.
class ScheduleRow {
  final String date;
  final String stage;
  final String note;
  const ScheduleRow({required this.date, required this.stage, required this.note});
}

/// A crop's full season plan: how long the cycle runs, when it is harvested,
/// and the dated stages in between.
class CropSchedule {
  final String duration;
  final String harvest;
  final List<ScheduleRow> rows;
  const CropSchedule({required this.duration, required this.harvest, required this.rows});
}

class HistoryEntry {
  final String t;
  final String d;
  const HistoryEntry({required this.t, required this.d});
}

class Worker {
  final String id;
  final String name;
  final String role;
  final String initials;
  final double rating;
  final int days;
  final int wage;
  bool present;
  String checkIn;
  String gps;
  Worker({
    required this.id,
    required this.name,
    required this.role,
    required this.initials,
    required this.rating,
    required this.days,
    required this.wage,
    required this.present,
    required this.checkIn,
    required this.gps,
  });
}

class WorkerTaskModel {
  final String id;
  final String titleEn;
  final String titleUr;
  final String parcelEn;
  final String parcelUr;
  final Priority priority;
  TaskStatus status;
  final String insEn;
  final String insUr;
  String? fbEn;
  String? fbUr;
  String fbBy;
  WorkerTaskModel({
    required this.id,
    required this.titleEn,
    required this.titleUr,
    required this.parcelEn,
    required this.parcelUr,
    required this.priority,
    required this.status,
    required this.insEn,
    required this.insUr,
    this.fbEn,
    this.fbUr,
    this.fbBy = '',
  });
}

class AttendanceDay {
  final String day;
  final String hrs;
  final bool present;
  const AttendanceDay({required this.day, required this.hrs, required this.present});
}

class PaymentEntry {
  final String labelEn;
  final String labelUr;
  final String date;
  final int amount;
  final bool credit;
  const PaymentEntry({required this.labelEn, required this.labelUr, required this.date, required this.amount, required this.credit});
}

class ChatBubble {
  final bool me;
  final bool voice;
  final String text;
  final String dur;
  const ChatBubble({required this.me, this.voice = false, this.text = '', this.dur = ''});
}

class ThreadInfo {
  final String id;
  final String name;
  final String sub;
  final String initials;
  final List<ChatBubble> messages;

  /// Unread count; drives the clay dot on the conversation list.
  final int unread;
  ThreadInfo({required this.id, required this.name, required this.sub, required this.initials, this.unread = 0, List<ChatBubble>? messages}) : messages = messages ?? [];
}
