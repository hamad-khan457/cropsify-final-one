/// Paying workers through Cropsify (`/wages`): the manager's wage request, the
/// landowner's approval and payment, each worker's payout, and the worker's
/// own confirmation.
///
/// Every amount is the server's — worked out from attendance — and so is every
/// status. The app only shows them, opens Safepay's page and asks again.
library;

import 'payout_model.dart';

double _d(dynamic v) => v == null ? 0 : (v is num ? v.toDouble() : double.tryParse('$v') ?? 0);
int _i(dynamic v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;
DateTime? _date(dynamic v) => v == null ? null : DateTime.tryParse('$v')?.toLocal();
Map<String, dynamic> _map(dynamic v) => v is Map ? v.cast<String, dynamic>() : const {};
List<Map<String, dynamic>> _list(dynamic v) =>
    v is List ? v.whereType<Map>().map((m) => m.cast<String, dynamic>()).toList() : const [];
String? _s(dynamic v) => v == null ? null : '$v';

/// Something about a worker's account the landowner should see before
/// approving. [holds]: Cropsify support checks it before money goes there.
class AccountFlag {
  /// shared · other_user_phone · not_own_phone
  final String code;
  final String label;
  final bool holds;

  const AccountFlag({required this.code, required this.label, this.holds = false});

  factory AccountFlag.fromJson(Map<String, dynamic> j) =>
      AccountFlag(code: '${j['code']}', label: '${j['label'] ?? j['code']}', holds: j['holds'] == true);

  static List<AccountFlag> listOf(dynamic v) => _list(v).map(AccountFlag.fromJson).toList();
}

/// Days by how they were recorded, for one worker in one period.
class WageDays {
  final int present;
  final int late;
  final int absent;
  final int leave;

  const WageDays({this.present = 0, this.late = 0, this.absent = 0, this.leave = 0});

  int get worked => present + late;

  factory WageDays.fromJson(Map<String, dynamic> j) => WageDays(
        present: _i(j['present']),
        late: _i(j['late']),
        absent: _i(j['absent']),
        leave: _i(j['leave']),
      );
}

/// One worker on the "Request wages" screen, before anything is sent.
class WagePreviewWorker {
  final String workerId;
  final String name;

  /// Has a Cropsify login — without one, only cash is possible.
  final bool linked;
  final WageDays days;
  final double dailyWagePkr;
  final double lateDeductionPct;
  final double earnedPkr;
  final int locationMismatches;
  final PayoutAccount? account;
  final List<AccountFlag> flags;
  final bool canCropsify;

  /// cropsify · cash
  final String suggestedMethod;

  /// Already in another live request for some of these days.
  final String? alreadyRequestedRef;

  const WagePreviewWorker({
    required this.workerId,
    required this.name,
    required this.linked,
    required this.days,
    required this.dailyWagePkr,
    required this.lateDeductionPct,
    required this.earnedPkr,
    required this.locationMismatches,
    required this.account,
    required this.flags,
    required this.canCropsify,
    required this.suggestedMethod,
    this.alreadyRequestedRef,
  });

  bool get available => alreadyRequestedRef == null && earnedPkr > 0;

  factory WagePreviewWorker.fromJson(Map<String, dynamic> j) => WagePreviewWorker(
        workerId: '${j['workerId']}',
        name: '${j['name'] ?? ''}',
        linked: j['linked'] == true,
        days: WageDays.fromJson(_map(j['days'])),
        dailyWagePkr: _d(j['dailyWagePkr']),
        lateDeductionPct: _d(j['lateDeductionPct']),
        earnedPkr: _d(j['earnedPkr']),
        locationMismatches: _i(j['locationMismatches']),
        account: PayoutAccount.maybe(j['account']),
        flags: AccountFlag.listOf(j['flags']),
        canCropsify: j['canCropsify'] == true,
        suggestedMethod: '${j['suggestedMethod'] ?? 'cash'}',
        alreadyRequestedRef: j['alreadyRequested'] is Map ? '${j['alreadyRequested']['ref']}' : null,
      );
}

class WagePreview {
  final String parcelId;
  final String parcelName;
  final String periodStart;
  final String periodEnd;
  final bool inAppPayments;
  final List<WagePreviewWorker> workers;

  const WagePreview({
    required this.parcelId,
    required this.parcelName,
    required this.periodStart,
    required this.periodEnd,
    required this.inAppPayments,
    required this.workers,
  });

  factory WagePreview.fromJson(Map<String, dynamic> j) {
    final parcel = _map(j['parcel']);
    return WagePreview(
      parcelId: '${parcel['id'] ?? ''}',
      parcelName: '${parcel['name'] ?? ''}',
      periodStart: '${j['periodStart'] ?? ''}',
      periodEnd: '${j['periodEnd'] ?? ''}',
      inAppPayments: j['inAppPayments'] == true,
      workers: _list(j['workers']).map(WagePreviewWorker.fromJson).toList(),
    );
  }
}

/// What the manager chose for one worker. The amount is not sent: the server
/// works it out again.
class WageLineChoice {
  final String workerId;
  final String payMethod;
  final double adjustmentPkr;
  final String? adjustmentReason;

  const WageLineChoice({
    required this.workerId,
    required this.payMethod,
    this.adjustmentPkr = 0,
    this.adjustmentReason,
  });

  Map<String, dynamic> toJson() => {
        'workerId': workerId,
        'payMethod': payMethod,
        if (adjustmentPkr != 0) 'adjustmentPkr': adjustmentPkr,
        if (adjustmentPkr != 0 && adjustmentReason != null) 'adjustmentReason': adjustmentReason!.trim(),
      };
}

/// One worker's pay in a request, and that worker's own payout.
class WageLine {
  final String id;
  final String requestId;
  final String? ref;
  final String periodStart;
  final String periodEnd;
  final String? parcelName;
  final String? managerName;
  final String workerId;
  final String workerName;
  final bool workerLinked;
  final WageDays days;
  final double dailyWagePkr;
  final double earnedPkr;
  final double adjustmentPkr;
  final String? adjustmentReason;
  final double amountPkr;

  /// cropsify · cash
  final String payMethod;
  final List<AccountFlag> flags;

  /// awaiting_approval · awaiting_payment · sending · needs_account · held ·
  /// on_hold · needs_attention · sent · received · disputed · cash_due ·
  /// cash_paid · cancelled
  final String status;
  final String statusLabel;
  final String? accountMasked;
  final String? accountMethod;
  final String? accountMethodLabel;
  final DateTime? sentAt;
  final DateTime? cashPaidAt;
  final DateTime? receivedAt;
  final String? payoutRef;
  final String? manualReference;
  final bool issueOpen;
  final String? issueLabel;
  final bool canConfirm;
  final bool canDispute;

  const WageLine({
    required this.id,
    required this.requestId,
    this.ref,
    required this.periodStart,
    required this.periodEnd,
    this.parcelName,
    this.managerName,
    required this.workerId,
    required this.workerName,
    required this.workerLinked,
    required this.days,
    required this.dailyWagePkr,
    required this.earnedPkr,
    required this.adjustmentPkr,
    this.adjustmentReason,
    required this.amountPkr,
    required this.payMethod,
    required this.flags,
    required this.status,
    required this.statusLabel,
    this.accountMasked,
    this.accountMethod,
    this.accountMethodLabel,
    this.sentAt,
    this.cashPaidAt,
    this.receivedAt,
    this.payoutRef,
    this.manualReference,
    this.issueOpen = false,
    this.issueLabel,
    this.canConfirm = false,
    this.canDispute = false,
  });

  bool get isCash => payMethod == 'cash';
  bool get isCashDue => status == 'cash_due';
  bool get isDone => status == 'received' || status == 'sent' || status == 'cash_paid';
  bool get hasHoldingFlag => flags.any((f) => f.holds);

  factory WageLine.fromJson(Map<String, dynamic> j) {
    final payout = _map(j['payout']);
    final account = _map(payout['account']);
    final issue = _map(j['issue']);
    return WageLine(
      id: '${j['id']}',
      requestId: '${j['requestId'] ?? ''}',
      ref: _s(j['ref']),
      periodStart: '${j['periodStart'] ?? ''}',
      periodEnd: '${j['periodEnd'] ?? ''}',
      parcelName: _s(j['parcelName']),
      managerName: _s(j['managerName']),
      workerId: '${j['workerId'] ?? ''}',
      workerName: '${j['workerName'] ?? ''}',
      workerLinked: j['workerLinked'] == true,
      days: WageDays.fromJson(_map(j['days'])),
      dailyWagePkr: _d(j['dailyWagePkr']),
      earnedPkr: _d(j['earnedPkr']),
      adjustmentPkr: _d(j['adjustmentPkr']),
      adjustmentReason: _s(j['adjustmentReason']),
      amountPkr: _d(j['amountPkr']),
      payMethod: '${j['payMethod'] ?? 'cropsify'}',
      flags: AccountFlag.listOf(j['flags']),
      status: '${j['status'] ?? ''}',
      statusLabel: '${j['statusLabel'] ?? ''}',
      accountMasked: _s(account['masked']),
      accountMethod: _s(account['method']),
      accountMethodLabel: _s(account['methodLabel']),
      sentAt: _date(payout['sentAt']),
      cashPaidAt: _date(j['cashPaidAt']),
      receivedAt: _date(j['receivedAt']),
      payoutRef: _s(payout['ref']),
      manualReference: _s(j['manualReference']),
      issueOpen: issue['open'] == true,
      issueLabel: _s(issue['label']),
      canConfirm: j['canConfirm'] == true,
      canDispute: j['canDispute'] == true,
    );
  }
}

/// A period's wages for one parcel's crew: one receipt for the landowner.
class WageRequest {
  final String id;
  final String ref;
  final String parcelId;
  final String parcelName;
  final String ownerName;
  final String managerName;
  final String periodStart;
  final String periodEnd;
  final String? note;
  final double cropsifyPkr;
  final double cashPkr;
  final double totalPkr;

  /// awaiting_approval · awaiting_payment · payment_failed · approved ·
  /// completed · rejected · withdrawn
  final String status;
  final String statusLabel;
  final String? rejectReason;
  final int workerCount;
  final int openIssues;
  final List<WageLine> lines;
  final DateTime? createdAt;
  final bool canApprove;
  final bool canCheckPayment;
  final bool canReject;
  final bool canWithdraw;

  /// landowner · manager — who pays it. A manager pays a worker directly.
  final String paidBy;

  /// "Pay & remove": the worker leaves the parcel once it is paid.
  final bool settlesWorker;

  const WageRequest({
    required this.id,
    required this.ref,
    required this.parcelId,
    required this.parcelName,
    required this.ownerName,
    required this.managerName,
    required this.periodStart,
    required this.periodEnd,
    this.note,
    required this.cropsifyPkr,
    required this.cashPkr,
    required this.totalPkr,
    required this.status,
    required this.statusLabel,
    this.rejectReason,
    required this.workerCount,
    this.openIssues = 0,
    this.lines = const [],
    this.createdAt,
    this.canApprove = false,
    this.canCheckPayment = false,
    this.canReject = false,
    this.canWithdraw = false,
    this.paidBy = 'landowner',
    this.settlesWorker = false,
  });

  bool get paidByManager => paidBy == 'manager';

  bool get isOpen => status == 'awaiting_approval' || status == 'awaiting_payment' || status == 'payment_failed';
  bool get isAwaitingPayment => status == 'awaiting_payment';

  factory WageRequest.fromJson(Map<String, dynamic> j) {
    final lines = _list(j['lines']).map(WageLine.fromJson).toList();
    return WageRequest(
      id: '${j['id']}',
      ref: '${j['ref'] ?? ''}',
      parcelId: '${j['parcelId'] ?? ''}',
      parcelName: '${j['parcelName'] ?? ''}',
      ownerName: '${j['ownerName'] ?? ''}',
      managerName: '${j['managerName'] ?? ''}',
      periodStart: '${j['periodStart'] ?? ''}',
      periodEnd: '${j['periodEnd'] ?? ''}',
      note: _s(j['note']),
      cropsifyPkr: _d(j['cropsifyPkr']),
      cashPkr: _d(j['cashPkr']),
      totalPkr: _d(j['totalPkr']),
      status: '${j['status'] ?? ''}',
      statusLabel: '${j['statusLabel'] ?? ''}',
      rejectReason: _s(j['rejectReason']),
      workerCount: j['workerCount'] == null ? lines.length : _i(j['workerCount']),
      openIssues: _i(j['openIssues']),
      lines: lines,
      createdAt: _date(j['createdAt']),
      canApprove: j['canApprove'] == true,
      canCheckPayment: j['canCheckPayment'] == true,
      canReject: j['canReject'] == true,
      canWithdraw: j['canWithdraw'] == true,
      paidBy: '${j['paidBy'] ?? 'landowner'}',
      settlesWorker: j['settlesWorker'] == true,
    );
  }
}

/// The landowner's "Approve & pay": a Safepay link for the Cropsify part, or
/// none when everything is paid in cash.
class WageCheckout {
  final WageRequest request;
  final String? checkoutUrl;

  const WageCheckout({required this.request, this.checkoutUrl});

  factory WageCheckout.fromJson(Map<String, dynamic> j) =>
      WageCheckout(request: WageRequest.fromJson(_map(j['request'])), checkoutUrl: _s(j['checkoutUrl']));
}

/// A worker's account waiting for the code texted to their phone.
class PendingPayoutCode {
  final String id;
  final String methodLabel;
  final String masked;
  final String? sentTo;
  final DateTime? expiresAt;

  /// Only from a sandbox server with no SMS gateway: shown as a test code.
  final String? sandboxCode;

  const PendingPayoutCode({
    required this.id,
    required this.methodLabel,
    required this.masked,
    this.sentTo,
    this.expiresAt,
    this.sandboxCode,
  });

  static PendingPayoutCode? maybe(dynamic v, {String? sandboxCode}) {
    if (v is! Map) return null;
    final j = v.cast<String, dynamic>();
    return PendingPayoutCode(
      id: '${j['id']}',
      methodLabel: '${j['methodLabel'] ?? j['method'] ?? ''}',
      masked: '${j['masked'] ?? ''}',
      sentTo: _s(j['sentTo']),
      expiresAt: _date(j['expiresAt']),
      sandboxCode: sandboxCode,
    );
  }
}

/// The worker's wallet tab: their wage payments and where money goes.
class MyWagePayments {
  final List<WageLine> lines;
  final PayoutAccount? account;
  final PendingPayoutCode? pending;

  const MyWagePayments({this.lines = const [], this.account, this.pending});

  factory MyWagePayments.fromJson(Map<String, dynamic> j) => MyWagePayments(
        lines: _list(j['lines']).map(WageLine.fromJson).toList(),
        account: PayoutAccount.maybe(j['account']),
        pending: PendingPayoutCode.maybe(j['pending']),
      );
}

/// What one worker is owed now, for the manager's Pay card
/// (`GET /wages/workers/:id/owed`): days worked since they were last paid, at
/// their daily wage — a late day less the late deduction. The server's figure.
class WorkerOwed {
  final String workerId;
  final String name;
  final String parcelId;
  final bool linked;
  final String? periodStart;
  final String? periodEnd;
  final String? lastPaidThrough;
  final WageDays days;
  final double dailyWagePkr;
  final double lateDeductionPct;
  final double owedPkr;
  final PayoutAccount? account;
  final List<AccountFlag> flags;
  final bool canCropsify;
  final bool inAppPayments;

  /// A payment already under way for this worker.
  final String? openRequestId;
  final String? openRequestRef;
  final bool openRequestIsMine;
  final bool openAwaitingPayment;

  const WorkerOwed({
    required this.workerId,
    required this.name,
    required this.parcelId,
    required this.linked,
    this.periodStart,
    this.periodEnd,
    this.lastPaidThrough,
    required this.days,
    required this.dailyWagePkr,
    required this.lateDeductionPct,
    required this.owedPkr,
    this.account,
    this.flags = const [],
    required this.canCropsify,
    required this.inAppPayments,
    this.openRequestId,
    this.openRequestRef,
    this.openRequestIsMine = false,
    this.openAwaitingPayment = false,
  });

  bool get owesAnything => owedPkr > 0;

  factory WorkerOwed.fromJson(Map<String, dynamic> j) {
    final open = _map(j['openRequest']);
    return WorkerOwed(
      workerId: '${j['workerId']}',
      name: '${j['name'] ?? ''}',
      parcelId: '${j['parcelId'] ?? ''}',
      linked: j['linked'] == true,
      periodStart: _s(j['periodStart']),
      periodEnd: _s(j['periodEnd']),
      lastPaidThrough: _s(j['lastPaidThrough']),
      days: WageDays.fromJson(_map(j['days'])),
      dailyWagePkr: _d(j['dailyWagePkr']),
      lateDeductionPct: _d(j['lateDeductionPct']),
      owedPkr: _d(j['owedPkr']),
      account: PayoutAccount.maybe(j['account']),
      flags: AccountFlag.listOf(j['flags']),
      canCropsify: j['canCropsify'] == true,
      inAppPayments: j['inAppPayments'] == true,
      openRequestId: open.isEmpty ? null : '${open['id']}',
      openRequestRef: _s(open['ref']),
      openRequestIsMine: open['paidBy'] == 'manager',
      openAwaitingPayment: open['awaitingPayment'] == true,
    );
  }
}

/// The answer to Pay / Pay & remove: a Safepay link to open, or done already
/// (cash, or nothing owed), and whether the worker was removed.
class WorkerPayResult {
  final WageRequest? request;
  final String? checkoutUrl;
  final bool removed;

  const WorkerPayResult({this.request, this.checkoutUrl, this.removed = false});

  factory WorkerPayResult.fromJson(Map<String, dynamic> j) => WorkerPayResult(
        request: j['request'] is Map ? WageRequest.fromJson(_map(j['request'])) : null,
        checkoutUrl: _s(j['checkoutUrl']),
        removed: j['removed'] == true,
      );
}
