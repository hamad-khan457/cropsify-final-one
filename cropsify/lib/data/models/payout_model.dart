/// Paying a manager through Cropsify (`/payouts`, and the extra fields on
/// `GET /managers/assignments/:id/pay` and `GET /managers/me/pay`).
///
/// The landowner pays Cropsify through Safepay; Cropsify pays the manager out
/// to their payout account. Every figure and every status here is the
/// server's — the app never decides that money moved.
library;

double _d(dynamic v) => v == null ? 0 : (v is num ? v.toDouble() : double.tryParse('$v') ?? 0);
int _i(dynamic v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;
DateTime? _date(dynamic v) => v == null ? null : DateTime.tryParse('$v')?.toLocal();
Map<String, dynamic> _map(dynamic v) => v is Map ? v.cast<String, dynamic>() : const {};
String? _s(dynamic v) => v == null ? null : '$v';

/// Where a manager's money goes. The number is never sent whole: [masked]
/// shows the last four digits.
class PayoutAccount {
  final String id;

  /// easypaisa · jazzcash · raast · bank
  final String method;
  final String methodLabel;
  final String accountTitle;
  final String last4;
  final String masked;
  final String? bankName;
  final DateTime? usableFrom;

  /// A changed account waits out a safety hold before money goes to it.
  final bool onHold;

  const PayoutAccount({
    required this.id,
    required this.method,
    required this.methodLabel,
    required this.accountTitle,
    required this.last4,
    required this.masked,
    this.bankName,
    this.usableFrom,
    this.onHold = false,
  });

  String get summary => '$methodLabel $masked';

  factory PayoutAccount.fromJson(Map<String, dynamic> j) => PayoutAccount(
        id: '${j['id']}',
        method: '${j['method'] ?? ''}',
        methodLabel: '${j['methodLabel'] ?? j['method'] ?? ''}',
        accountTitle: '${j['accountTitle'] ?? ''}',
        last4: '${j['last4'] ?? ''}',
        masked: '${j['masked'] ?? '•••• ${j['last4'] ?? ''}'}',
        bankName: _s(j['bankName']),
        usableFrom: _date(j['usableFrom']),
        onHold: j['onHold'] == true,
      );

  static PayoutAccount? maybe(dynamic v) => v is Map ? PayoutAccount.fromJson(_map(v)) : null;
}

/// An approved expense the manager paid from their own pocket.
class Reimbursement {
  final String expenseId;
  final String category;
  final double amountPkr;
  final String description;

  /// owed · in_payment · repaid
  final String status;
  final DateTime? approvedAt;
  final DateTime? repaidAt;

  const Reimbursement({
    required this.expenseId,
    required this.category,
    required this.amountPkr,
    required this.description,
    required this.status,
    this.approvedAt,
    this.repaidAt,
  });

  bool get isOwed => status == 'owed';

  factory Reimbursement.fromJson(Map<String, dynamic> j) => Reimbursement(
        expenseId: '${j['expenseId']}',
        category: '${j['category'] ?? ''}',
        amountPkr: _d(j['amountPkr']),
        description: '${j['description'] ?? ''}',
        status: '${j['status'] ?? 'owed'}',
        approvedAt: _date(j['approvedAt']),
        repaidAt: _date(j['repaidAt']),
      );
}

/// One payment from a landowner to a manager through Cropsify.
class ManagerTransfer {
  final String id;
  final String ref;

  /// payment · settlement (also removes the manager)
  final String kind;
  final String? parcelName;
  final String? ownerName;
  final String? managerName;
  final double salaryPkr;
  final double reimbursementPkr;
  final double amountPkr;

  /// awaiting_payment · payment_failed · sending · needs_account · on_hold ·
  /// needs_attention · sent · received · disputed
  final String status;
  final String statusLabel;
  final String? payoutRef;
  final String? payoutMessage;
  final DateTime? sentAt;
  final String? accountSummary;
  final String? manualReference;
  final DateTime? createdAt;
  final DateTime? receivedAt;
  final String? issueLabel;
  final bool issueOpen;
  final String? resolutionNote;
  final bool canConfirm;
  final bool canDispute;

  const ManagerTransfer({
    required this.id,
    required this.ref,
    required this.kind,
    required this.amountPkr,
    required this.status,
    required this.statusLabel,
    this.salaryPkr = 0,
    this.reimbursementPkr = 0,
    this.parcelName,
    this.ownerName,
    this.managerName,
    this.payoutRef,
    this.payoutMessage,
    this.sentAt,
    this.accountSummary,
    this.manualReference,
    this.createdAt,
    this.receivedAt,
    this.issueLabel,
    this.issueOpen = false,
    this.resolutionNote,
    this.canConfirm = false,
    this.canDispute = false,
  });

  bool get isAwaitingPayment => status == 'awaiting_payment';
  bool get isPaymentFailed => status == 'payment_failed';
  bool get isDone => status == 'sent' || status == 'received';

  /// Money left the landowner and has not reached the manager yet.
  bool get isInFlight => const {'sending', 'needs_account', 'on_hold', 'needs_attention'}.contains(status);

  factory ManagerTransfer.fromJson(Map<String, dynamic> j) {
    final payout = _map(j['payout']);
    final account = _map(payout['account']);
    final issue = _map(j['issue']);
    return ManagerTransfer(
      id: '${j['id']}',
      ref: '${j['ref'] ?? ''}',
      kind: '${j['kind'] ?? 'payment'}',
      parcelName: _s(j['parcelName']),
      ownerName: _s(j['ownerName']),
      managerName: _s(j['managerName']),
      salaryPkr: _d(j['salaryPkr']),
      reimbursementPkr: _d(j['reimbursementPkr']),
      amountPkr: _d(j['amountPkr']),
      status: '${j['status'] ?? ''}',
      statusLabel: '${j['statusLabel'] ?? ''}',
      payoutRef: _s(payout['ref']),
      payoutMessage: _s(payout['message']),
      sentAt: _date(payout['sentAt']),
      accountSummary: account.isEmpty ? null : '${account['methodLabel'] ?? ''} ${account['masked'] ?? ''}'.trim(),
      manualReference: _s(j['manualReference']),
      createdAt: _date(j['createdAt']),
      receivedAt: _date(j['receivedAt']),
      issueLabel: issue.isEmpty ? null : _s(issue['label']),
      issueOpen: issue['open'] == true,
      resolutionNote: issue.isEmpty ? null : _s(issue['note']),
      canConfirm: j['canConfirm'] == true,
      canDispute: j['canDispute'] == true,
    );
  }
}

/// What `POST /payouts/assignments/:id/checkout` hands back: the Safepay page
/// to open, or — for "Pay & remove" with nothing owed — that the manager was
/// removed straight away.
class TransferCheckout {
  final ManagerTransfer? transfer;
  final String? checkoutUrl;
  final bool removed;

  const TransferCheckout({this.transfer, this.checkoutUrl, this.removed = false});

  factory TransferCheckout.fromJson(Map<String, dynamic> j) => TransferCheckout(
        transfer: j['transfer'] is Map ? ManagerTransfer.fromJson(_map(j['transfer'])) : null,
        checkoutUrl: _s(j['checkoutUrl']),
        removed: j['removed'] == true,
      );
}

/// Summary of the reimbursement block on a pay view.
class ReimbursementSummary {
  final double owedPkr;
  final List<Reimbursement> items;

  const ReimbursementSummary({this.owedPkr = 0, this.items = const []});

  factory ReimbursementSummary.fromJson(dynamic v) {
    final j = _map(v);
    final items = j['items'];
    return ReimbursementSummary(
      owedPkr: _d(j['owedPkr']),
      items: items is List ? [for (final e in items) if (e is Map) Reimbursement.fromJson(_map(e))] : const [],
    );
  }
}

int transferCount(dynamic v) => v is List ? v.length : _i(v);
