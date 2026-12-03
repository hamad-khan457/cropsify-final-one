import 'package:cropsify/data/models/manager_pay_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// The pay view as the server sends it after a landowner paid through Cropsify:
/// decimals arrive as strings, nested payout and issue blocks.
void main() {
  final json = {
    'assignment': {'id': 'a1', 'parcelId': 'p1', 'parcelName': 'East block', 'managerId': 'm1',
      'managerName': 'Ali', 'isActive': true},
    'earnedPkr': 15000, 'paidPkr': 0, 'owedPkr': 15000, 'totalOwedPkr': 23400,
    'reimbursements': {
      'owedPkr': 8400,
      'items': [
        {'expenseId': 'e1', 'category': 'fertiliser', 'amountPkr': '8400.00', 'description': 'DAP', 'status': 'owed'},
      ],
    },
    'transfers': [
      {
        'id': 't1', 'ref': 'M2026120312000012345', 'kind': 'payment', 'amountPkr': 23400,
        'salaryPkr': 15000, 'reimbursementPkr': 8400, 'status': 'sent', 'statusLabel': 'Sent to the manager',
        'payout': {'ref': 'SBX-ABC-1234ABCD-K', 'account': {'methodLabel': 'Easypaisa', 'masked': '•••• 4567'}},
        'issue': null, 'canConfirm': true, 'canDispute': true, 'createdAt': '2026-12-03T07:00:00Z',
      },
      {'id': 't0', 'ref': 'M0', 'kind': 'payment', 'amountPkr': 100, 'status': 'awaiting_payment', 'statusLabel': 'x'},
    ],
    'payoutAccount': {'id': 'pa', 'method': 'easypaisa', 'methodLabel': 'Easypaisa', 'accountTitle': 'Ali Khan',
      'last4': '4567', 'masked': '•••• 4567', 'onHold': false},
    'inAppPayments': true,
  };

  test('reads salary, expenses owed back, transfers and the payout account', () {
    final p = ManagerPay.fromJson(json);
    expect(p.totalOwedPkr, 23400);
    expect(p.isOwed, isTrue);
    expect(p.reimbursements.owedPkr, 8400);
    expect(p.reimbursements.items.single.amountPkr, 8400);
    expect(p.reimbursements.items.single.isOwed, isTrue);
    expect(p.transfers.first.accountSummary, 'Easypaisa •••• 4567');
    expect(p.transfers.first.isDone, isTrue);
    expect(p.transfers.first.canConfirm, isTrue);
    expect(p.openCheckout?.id, 't0');
    expect(p.payoutAccount?.summary, 'Easypaisa •••• 4567');
    expect(p.inAppPayments, isTrue);
  });

  test('an older server without the new fields still parses', () {
    final p = ManagerPay.fromJson({
      'assignment': {'id': 'a', 'parcelId': 'p', 'managerId': 'm', 'isActive': true},
      'earnedPkr': '100.00', 'paidPkr': '0', 'owedPkr': '100.00',
    });
    expect(p.totalOwedPkr, 100);
    expect(p.transfers, isEmpty);
    expect(p.payoutAccount, isNull);
    expect(p.inAppPayments, isFalse);
  });
}
