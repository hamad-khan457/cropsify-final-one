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
  /// The server's id. Null for a sample subtask, which has no server side.
  final String? id;
  String title;
  String details;
  bool done;

  /// The worker the job is given to — their login id and name. Null: unassigned.
  String? workerId;
  String? workerName;
  Subtask({this.id, required this.title, this.details = '', this.done = false,
      this.workerId, this.workerName});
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

  /// What the landowner said "done" looks like. Empty when they did not say —
  /// which the review screen states, rather than inventing criteria to judge
  /// someone's work against.
  final String successCriteria;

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
    this.successCriteria = '',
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

/// 1275 -> "1,275".
String grouped(int n) => _group(n);

class NotifItem {
  final String title;
  final String body;
  final String time;
  final bool unread;
  final String tag;
  final IconData icon;
  final Color tone;

  /// The server row behind it, and its type — what a tap is routed on. Null
  /// for sample rows, which open nothing.
  final String? id;
  final String? type;

  /// What it is about (a thread id for a message), so a tap can open it.
  final String? entityId;

  const NotifItem({
    required this.title,
    required this.body,
    required this.time,
    required this.unread,
    required this.tag,
    required this.icon,
    required this.tone,
    this.id,
    this.type,
    this.entityId,
  });

  NotifItem copyWith({bool? unread}) => NotifItem(
        title: title,
        body: body,
        time: time,
        unread: unread ?? this.unread,
        tag: tag,
        icon: icon,
        tone: tone,
        id: id,
        type: type,
        entityId: entityId,
      );
}

class ChatMessage {
  final bool me;
  final String text;

  /// The knowledge-base passages an assistant answer cites, numbered as in its text.
  final List<ChatSource> sources;

  /// What the answer cannot rest on (foreign guidance, unread sources...), from the server.
  final List<String> warnings;

  /// A diagnosis question's choices, sent back as the reply when tapped.
  final List<String> options;

  /// Still being written (streaming), or the request failed.
  final bool pending;
  final bool failed;

  /// A plant photo the user attached (M9 FE-1): the file on this phone, shown in
  /// the bubble, and what the on-device disease model read from it. The photo
  /// itself never leaves the phone; the assistant gets the recorded scan.
  final String? imagePath;
  final String? scanLabel;

  const ChatMessage({
    required this.me,
    required this.text,
    this.sources = const [],
    this.warnings = const [],
    this.options = const [],
    this.pending = false,
    this.failed = false,
    this.imagePath,
    this.scanLabel,
  });

  /// Urdu script in the text itself: lay it out right-to-left whatever the app language.
  bool get isUrduScript {
    final letters = text.runes.where((r) => r > 64).toList();
    if (letters.isEmpty) return false;
    final urdu = letters.where((r) => r >= 0x0600 && r <= 0x06FF).length;
    return urdu * 2 >= letters.length;
  }
}

/// One cited passage: which document, which page.
class ChatSource {
  final int n;
  final String chunkId;
  final String title;
  final String publisher;
  final String country;
  final String? edition;
  final int? pageStart;
  final int? pageEnd;
  final String? section;

  const ChatSource({
    required this.n,
    required this.chunkId,
    required this.title,
    required this.publisher,
    required this.country,
    this.edition,
    this.pageStart,
    this.pageEnd,
    this.section,
  });

  factory ChatSource.fromJson(Map<String, dynamic> j) => ChatSource(
        n: (j['n'] as num).toInt(),
        chunkId: j['chunkId'] as String,
        title: j['title'] as String,
        publisher: (j['publisher'] as String?) ?? '',
        country: (j['country'] as String?) ?? '',
        edition: j['edition'] as String?,
        pageStart: (j['pageStart'] as num?)?.toInt(),
        pageEnd: (j['pageEnd'] as num?)?.toInt(),
        section: j['section'] as String?,
      );

  /// "p. 14" or "pp. 14-15"; empty for a table row.
  String get pages => pageStart == null
      ? ''
      : (pageEnd != null && pageEnd != pageStart ? 'pp. $pageStart-$pageEnd' : 'p. $pageStart');
}

class BudgetLine {
  final String name;
  final int spent;
  final int cap;
  final int pct;

  /// Which parcel and season this allocation belongs to. Empty on the sample
  /// rows. The detail screen joins on [parcelId] rather than [name]: two parcels
  /// may share a name, and matching text would show one parcel's spending under
  /// the other's heading.
  final String parcelId;
  final String season;

  /// The server's budget row, for editing it. Empty on the sample rows.
  final String budgetId;

  /// Committed but not yet approved, and utilisation if it all were. This is the
  /// number that says whether the owner is about to overspend.
  final int pending;
  final int projectedPct;

  const BudgetLine({
    required this.name,
    required this.spent,
    required this.cap,
    required this.pct,
    this.budgetId = '',
    this.parcelId = '',
    this.season = '',
    this.pending = 0,
    this.projectedPct = 0,
  });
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
  final String yld;
  final int profit;
  final int match;
  const CropPlanOption({
    required this.num,
    required this.crop,
    required this.price,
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

  /// The parcel this worker is registered on; empty for sample rows.
  final String parcel;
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
    this.parcel = '',
  });

  /// "Field hand · Chak Shehzad Plot · Verified": the role, where they work, and
  /// today's GPS check only once there is one ("—" means not checked in).
  String get summary => [
        role,
        if (parcel.isNotEmpty) parcel,
        if (gps.isNotEmpty && gps != '—') gps,
      ].join(' · ');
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

  /// Where the job is, as a Google Maps link, when the task names a place.
  final String? navigateUrl;

  /// A real job from the server, whose id is a subtask id. False for sample.
  final bool live;

  /// A real job's steps as the server split them (FR5.18), how many are ticked,
  /// and the photo of the finished work (FR5.20). Empty / zero / false for sample.
  final List<String> steps;
  int stepsDone;
  bool hasProof;
  bool? proofWithinParcel;

  /// The photo just taken on this phone, to show it back before (or instead
  /// of) downloading it.
  String? proofLocalPath;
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
    this.navigateUrl,
    this.live = false,
    this.steps = const [],
    this.stepsDone = 0,
    this.hasProof = false,
    this.proofWithinParcel,
    this.proofLocalPath,
  });

  /// Every step ticked and the photo on it: what the worker's "done" needs (FR5.21).
  bool get readyToComplete => stepsDone >= steps.length && hasProof;
}

class AttendanceDay {
  final String day;
  final String hrs;
  final bool present;

  /// The raw values behind [hrs] for a real record, so the screen can word
  /// them in the worker's language: hours worked once checked out, or the
  /// check-in time while still on shift. Null for sample rows.
  final double? workedHours;
  final String? inSince;
  const AttendanceDay(
      {required this.day, required this.hrs, required this.present, this.workedHours, this.inSince});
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

  /// A voice message's audio (an attachment id) and length. Null for text, and
  /// for a recording that is still uploading.
  final String? audioId;
  final int? durationMs;

  /// Sent at, for the time under the bubble. Null for sample bubbles.
  final DateTime? at;

  /// True while an outgoing message is on its way to the server.
  final bool sending;

  /// Set when the message is queued offline (the outbox item's id): it goes
  /// when the signal returns, and survives the app being closed meanwhile.
  final String? outboxId;

  /// The server's message id, once it has one. Lets a message pushed live be
  /// recognised if a re-read already brought it in.
  final String? id;

  /// A moderator hid it (FE-2): it keeps its place, its words are withheld.
  final bool hidden;

  const ChatBubble({
    required this.me,
    this.id,
    this.hidden = false,
    this.voice = false,
    this.text = '',
    this.dur = '',
    this.audioId,
    this.durationMs,
    this.at,
    this.sending = false,
    this.outboxId,
  });
}

class ThreadInfo {
  final String id;
  final String name;
  final String sub;
  final String initials;
  final List<ChatBubble> messages;

  /// Unread count; drives the clay dot on the conversation list.
  final int unread;

  /// The other person's role in this conversation — 'landowner', 'manager' or
  /// 'worker' — and the last line ("Voice message · 0:12" for audio). The list
  /// rows carry no messages, so the preview is its own field.
  final String role;
  final String preview;

  ThreadInfo({
    required this.id,
    required this.name,
    required this.sub,
    required this.initials,
    this.unread = 0,
    this.role = '',
    this.preview = '',
    List<ChatBubble>? messages,
  }) : messages = messages ?? [];
}

/// Someone the signed-in user may start a conversation with, and the parcel
/// that connects them (`/messages/contacts`).
class ChatContact {
  final String userId;
  final String name;
  final String role;
  final String parcelId;
  final String parcelName;

  const ChatContact({
    required this.userId,
    required this.name,
    required this.role,
    required this.parcelId,
    required this.parcelName,
  });

  factory ChatContact.fromJson(Map<String, dynamic> j) => ChatContact(
        userId: '${j['user_id']}',
        name: j['full_name'] as String? ?? '',
        role: j['role'] as String? ?? '',
        parcelId: '${j['parcel_id']}',
        parcelName: j['parcel_name'] as String? ?? '',
      );

  String get initials {
    final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return '?';
    if (parts.length == 1) return parts.first[0].toUpperCase();
    return (parts.first[0] + parts.last[0]).toUpperCase();
  }
}

/// 65000 → "1:05".
String formatVoiceDuration(int ms) {
  final s = (ms / 1000).round();
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}
