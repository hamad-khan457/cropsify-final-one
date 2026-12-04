/// A manager's salary on one parcel, as the server computes it
/// (`GET /managers/assignments/:id/pay`, `GET /managers/me/pay`).
///
/// The app never works money out itself. Earned, paid and owed are the server's
/// figures — a day's salary counts once the day is over — and [months] is the
/// breakdown behind them, so a number on screen can always be traced.
library;

import 'payout_model.dart';

double? _d(dynamic v) => v == null ? null : (v is num ? v.toDouble() : double.tryParse('$v'));
int _i(dynamic v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;
DateTime? _date(dynamic v) => v == null ? null : DateTime.tryParse('$v')?.toLocal();
Map<String, dynamic> _map(dynamic v) => v is Map ? v.cast<String, dynamic>() : const {};
List<Map<String, dynamic>> _list(dynamic v) =>
    v is List ? [for (final e in v) if (e is Map) e.cast<String, dynamic>()] : const [];

/// The salary in force now. [basis] is `scale` (the admin's band for the parcel's
/// measured area) or `landowner` (set by hand, with a [reason]).
class CurrentSalary {
  final double monthlyPkr;
  final String basis;
  final DateTime? effectiveFrom;
  final String? reason;

  const CurrentSalary({required this.monthlyPkr, required this.basis, this.effectiveFrom, this.reason});

  bool get fromScale => basis == 'scale';

  factory CurrentSalary.fromJson(Map<String, dynamic> j) => CurrentSalary(
        monthlyPkr: _d(j['monthlyPkr']) ?? 0,
        basis: '${j['basis'] ?? 'landowner'}',
        effectiveFrom: _date(j['effectiveFrom']),
        reason: j['reason'] as String?,
      );
}

/// What the admin's scale pays for this parcel's area now — shown beside the
/// salary so a landowner adjusting it can see the reference.
class SalarySuggestion {
  final double? monthlyPkr;
  final double? areaAcres;
  final String? reason;

  const SalarySuggestion({this.monthlyPkr, this.areaAcres, this.reason});

  factory SalarySuggestion.fromJson(Map<String, dynamic> j) => SalarySuggestion(
        monthlyPkr: _d(j['monthlySalaryPkr']),
        areaAcres: _d(j['areaAcres']),
        reason: j['reason'] as String?,
      );
}

/// A salary change the landowner proposed. It takes effect only when the
/// manager accepts it, from that day. [status] is `pending`, `accepted`,
/// `declined` or `withdrawn`.
class SalaryProposal {
  final String id;
  final double monthlyPkr;
  final String basis;
  final String? reason;
  final String status;
  final DateTime? createdAt;
  final DateTime? respondedAt;
  final String? responseNote;

  const SalaryProposal({
    required this.id,
    required this.monthlyPkr,
    required this.basis,
    required this.status,
    this.reason,
    this.createdAt,
    this.respondedAt,
    this.responseNote,
  });

  bool get isPending => status == 'pending';
  bool get isDeclined => status == 'declined';
  bool get fromScale => basis == 'scale';

  static SalaryProposal? maybe(dynamic v) => v is Map ? SalaryProposal.fromJson(_map(v)) : null;

  factory SalaryProposal.fromJson(Map<String, dynamic> j) => SalaryProposal(
        id: '${j['id']}',
        monthlyPkr: _d(j['monthlyPkr']) ?? 0,
        basis: '${j['basis'] ?? 'landowner'}',
        reason: j['reason'] as String?,
        status: '${j['status'] ?? 'pending'}',
        createdAt: _date(j['createdAt']),
        respondedAt: _date(j['respondedAt']),
        responseNote: j['responseNote'] as String?,
      );
}

class SalaryRate {
  final String id;
  final double monthlyPkr;
  final String basis;
  final DateTime? effectiveFrom;
  final String? reason;
  final String? setByName;

  const SalaryRate({
    required this.id,
    required this.monthlyPkr,
    required this.basis,
    this.effectiveFrom,
    this.reason,
    this.setByName,
  });

  factory SalaryRate.fromJson(Map<String, dynamic> j) => SalaryRate(
        id: '${j['id']}',
        monthlyPkr: _d(j['monthly_salary_pkr']) ?? 0,
        basis: '${j['basis'] ?? ''}',
        effectiveFrom: _date(j['effective_from']),
        reason: j['reason'] as String?,
        setByName: j['set_by_name'] as String?,
      );
}

class SalaryPayment {
  final String id;
  final double amountPkr;
  final DateTime? paidOn;
  final String method;
  final String? note;
  final String? receiptAttachmentId;
  final bool isSettlement;
  final DateTime? voidedAt;
  final String? voidReason;

  const SalaryPayment({
    required this.id,
    required this.amountPkr,
    required this.method,
    this.paidOn,
    this.note,
    this.receiptAttachmentId,
    this.isSettlement = false,
    this.voidedAt,
    this.voidReason,
  });

  bool get isVoided => voidedAt != null;

  bool get viaCropsify => method == 'cropsify';

  /// 'mobile_wallet' -> 'Mobile wallet'.
  String get methodLabel {
    if (viaCropsify) return 'Through Cropsify';
    final words = method.replaceAll('_', ' ');
    return words.isEmpty ? '' : words[0].toUpperCase() + words.substring(1);
  }

  factory SalaryPayment.fromJson(Map<String, dynamic> j) => SalaryPayment(
        id: '${j['id']}',
        amountPkr: _d(j['amount_pkr']) ?? 0,
        paidOn: _date(j['paid_on']),
        method: '${j['method'] ?? ''}',
        note: j['note'] as String?,
        receiptAttachmentId: j['receipt_attachment_id'] as String?,
        isSettlement: j['is_settlement'] == true,
        voidedAt: _date(j['voided_at']),
        voidReason: j['void_reason'] as String?,
      );
}

class MonthEarned {
  final String month; // 'YYYY-MM'
  final int days;
  final double earnedPkr;

  const MonthEarned({required this.month, required this.days, required this.earnedPkr});

  factory MonthEarned.fromJson(Map<String, dynamic> j) => MonthEarned(
        month: '${j['month']}',
        days: _i(j['days']),
        earnedPkr: _d(j['earnedPkr']) ?? 0,
      );
}

class ManagerPay {
  final String assignmentId;
  final String parcelId;
  final String parcelName;
  final String managerId;
  final String managerName;
  final String? managerPhone;
  final bool isActive;
  final DateTime? assignedAt;
  final DateTime? revokedAt;
  final double? areaAcres;

  /// Null when no salary has been set: no scale band applied and none entered.
  final CurrentSalary? salary;

  /// Only for the landowner.
  final SalarySuggestion? suggested;

  /// A change waiting for the manager's answer; null when there is none.
  final SalaryProposal? salaryProposal;

  /// The last change that was accepted, declined or withdrawn.
  final SalaryProposal? lastSalaryProposal;

  final double earnedPkr;
  final double paidPkr;
  final double owedPkr;
  final List<MonthEarned> months;
  final List<SalaryRate> rates;
  final List<SalaryPayment> payments;

  /// Approved expenses the manager paid from their own pocket.
  final ReimbursementSummary reimbursements;

  /// Salary owed plus own-pocket expenses not yet repaid — what "Pay" pays.
  final double totalOwedPkr;

  /// Payments through Cropsify, newest first.
  final List<ManagerTransfer> transfers;

  /// Where the manager's money goes; null until they add one.
  final PayoutAccount? payoutAccount;

  /// Whether this server can take payments through Cropsify (Safepay set up).
  final bool inAppPayments;

  const ManagerPay({
    required this.assignmentId,
    required this.parcelId,
    required this.parcelName,
    required this.managerId,
    required this.managerName,
    required this.isActive,
    required this.earnedPkr,
    required this.paidPkr,
    required this.owedPkr,
    this.managerPhone,
    this.assignedAt,
    this.revokedAt,
    this.areaAcres,
    this.salary,
    this.suggested,
    this.salaryProposal,
    this.lastSalaryProposal,
    this.months = const [],
    this.rates = const [],
    this.payments = const [],
    this.reimbursements = const ReimbursementSummary(),
    double? totalOwedPkr,
    this.transfers = const [],
    this.payoutAccount,
    this.inAppPayments = false,
  }) : totalOwedPkr = totalOwedPkr ?? owedPkr;

  /// Anything at all owed — salary or expenses.
  bool get isOwed => totalOwedPkr > 0;

  /// A checkout the landowner opened and Safepay has not answered yet.
  ManagerTransfer? get openCheckout => transfers.where((t) => t.isAwaitingPayment).firstOrNull;

  factory ManagerPay.fromJson(Map<String, dynamic> j) {
    final a = _map(j['assignment']);
    return ManagerPay(
      assignmentId: '${a['id']}',
      parcelId: '${a['parcelId']}',
      parcelName: '${a['parcelName'] ?? ''}',
      managerId: '${a['managerId']}',
      managerName: '${a['managerName'] ?? ''}',
      managerPhone: a['managerPhone'] as String?,
      isActive: a['isActive'] == true,
      assignedAt: _date(a['assignedAt']),
      revokedAt: _date(a['revokedAt']),
      areaAcres: _d(a['areaAcres']),
      salary: j['salary'] is Map ? CurrentSalary.fromJson(_map(j['salary'])) : null,
      // The pay view nests the scale's figure as { monthlySalaryPkr, areaAcres, ... }.
      suggested: j['suggested'] is Map ? SalarySuggestion.fromJson(_map(j['suggested'])) : null,
      salaryProposal: SalaryProposal.maybe(j['salaryProposal']),
      lastSalaryProposal: SalaryProposal.maybe(j['lastSalaryProposal']),
      earnedPkr: _d(j['earnedPkr']) ?? 0,
      paidPkr: _d(j['paidPkr']) ?? 0,
      owedPkr: _d(j['owedPkr']) ?? 0,
      months: _list(j['months']).map(MonthEarned.fromJson).toList(),
      rates: _list(j['rates']).map(SalaryRate.fromJson).toList(),
      payments: _list(j['payments']).map(SalaryPayment.fromJson).toList(),
      reimbursements: ReimbursementSummary.fromJson(j['reimbursements']),
      totalOwedPkr: _d(j['totalOwedPkr']),
      transfers: _list(j['transfers']).map(ManagerTransfer.fromJson).toList(),
      payoutAccount: PayoutAccount.maybe(j['payoutAccount']),
      inAppPayments: j['inAppPayments'] == true,
    );
  }
}

/// The manager's own pay across every parcel they manage or have managed.
class MyPay {
  final List<ManagerPay> assignments;
  final double earnedPkr;
  final double paidPkr;
  final double owedPkr;

  /// Own-pocket expenses not yet repaid, across every parcel.
  final double reimbursementOwedPkr;

  /// Salary and expenses owed together.
  final double totalOwedPkr;

  /// Where Cropsify sends their money; null until they add one.
  final PayoutAccount? payoutAccount;

  const MyPay({
    required this.assignments,
    required this.earnedPkr,
    required this.paidPkr,
    required this.owedPkr,
    this.reimbursementOwedPkr = 0,
    double? totalOwedPkr,
    this.payoutAccount,
  }) : totalOwedPkr = totalOwedPkr ?? owedPkr;

  /// Every payment through Cropsify across parcels, newest first.
  List<ManagerTransfer> get transfers {
    final all = [for (final a in assignments) ...a.transfers];
    all.sort((a, b) => (b.createdAt ?? DateTime(0)).compareTo(a.createdAt ?? DateTime(0)));
    return all;
  }

  factory MyPay.fromJson(Map<String, dynamic> j) {
    final t = _map(j['totals']);
    return MyPay(
      assignments: _list(j['assignments']).map(ManagerPay.fromJson).toList(),
      earnedPkr: _d(t['earnedPkr']) ?? 0,
      paidPkr: _d(t['paidPkr']) ?? 0,
      owedPkr: _d(t['owedPkr']) ?? 0,
      reimbursementOwedPkr: _d(t['reimbursementOwedPkr']) ?? 0,
      totalOwedPkr: _d(t['totalOwedPkr']),
      payoutAccount: PayoutAccount.maybe(j['payoutAccount']),
    );
  }
}

/// One month's star rating from the landowner (`GET /managers/:id/ratings`).
class ManagerReview {
  /// The rating's id — what a report about its note names.
  final String? id;
  final DateTime? month;
  final int stars;
  final String? note;

  /// A moderator hid the note (FE-2): [note] is null, the stars still count.
  final bool noteHidden;

  const ManagerReview({required this.stars, this.id, this.month, this.note, this.noteHidden = false});

  factory ManagerReview.fromJson(Map<String, dynamic> j) => ManagerReview(
        id: j['id'] == null ? null : '${j['id']}',
        month: _date(j['month']),
        stars: _i(j['stars']),
        note: j['note'] as String?,
        noteHidden: j['hidden_at'] != null,
      );
}
