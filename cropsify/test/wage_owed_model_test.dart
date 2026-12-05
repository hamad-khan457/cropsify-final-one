import 'package:flutter_test/flutter_test.dart';
import 'package:cropsify/data/models/wage_model.dart';

/// The manager's Pay card reads what the server says is owed; the app never
/// works the amount out itself. DECIMALs arrive as strings.
void main() {
  test('what a worker is owed, from GET /wages/workers/:id/owed', () {
    final o = WorkerOwed.fromJson({
      'workerId': 'w1',
      'name': 'Ali',
      'parcelId': 'p1',
      'linked': true,
      'periodStart': '2026-11-29',
      'periodEnd': '2026-12-05',
      'lastPaidThrough': '2026-11-28',
      'days': {'present': 3, 'late': 1, 'absent': 1, 'leave': 1},
      'dailyWagePkr': '1000.00',
      'lateDeductionPct': '20.00',
      'owedPkr': 3800,
      'account': null,
      'flags': [],
      'canCropsify': false,
      'inAppPayments': true,
      'openRequest': {'id': 'r1', 'ref': 'W1', 'paidBy': 'manager', 'awaitingPayment': true},
    });
    expect(o.owedPkr, 3800);
    expect(o.owesAnything, isTrue);
    expect(o.dailyWagePkr, 1000);
    expect(o.days.worked, 4);
    expect(o.openRequestId, 'r1');
    expect(o.openRequestIsMine, isTrue);
    expect(o.openAwaitingPayment, isTrue);
  });

  test('nothing owed and nothing open', () {
    final o = WorkerOwed.fromJson({
      'workerId': 'w1', 'name': 'Ali', 'parcelId': 'p1', 'linked': false,
      'days': {}, 'dailyWagePkr': 800, 'lateDeductionPct': 0, 'owedPkr': 0,
      'canCropsify': false, 'inAppPayments': false, 'openRequest': null,
    });
    expect(o.owesAnything, isFalse);
    expect(o.openRequestId, isNull);
  });

  test('a Pay & remove answer: a Safepay link, or removed at once', () {
    final paying = WorkerPayResult.fromJson({
      'removed': false,
      'checkoutUrl': 'https://sandbox.api.getsafepay.com/x',
      'request': {'id': 'r1', 'ref': 'W1', 'paidBy': 'manager', 'settlesWorker': true, 'lines': []},
    });
    expect(paying.checkoutUrl, isNotNull);
    expect(paying.request!.paidByManager, isTrue);
    expect(paying.request!.settlesWorker, isTrue);

    final gone = WorkerPayResult.fromJson({'removed': true, 'request': null, 'checkoutUrl': null});
    expect(gone.removed, isTrue);
    expect(gone.request, isNull);
  });
}
