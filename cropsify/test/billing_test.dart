import 'package:cropsify/data/api/app_exception.dart';
import 'package:cropsify/data/models/billing.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Billing', () {
    test('reads a Free plan from GET /billing', () {
      final b = Billing.fromJson({
        'plan': 'free',
        'planName': 'Cropsify Free',
        'source': null,
        'paidUntil': null,
        'pendingPayment': null,
        'canPay': true,
        'limits': {'parcels': 2, 'managers': null, 'satellite': true},
        'usage': {'parcels': 2, 'managers': 0},
        'pro': {
          'name': 'Cropsify Pro',
          'pricePkr': 4500,
          'interval': 'month',
          'periodDays': 30,
          'limits': {'parcels': 8, 'managers': null, 'satellite': true},
        },
        'free': {
          'name': 'Cropsify Free',
          'limits': {'parcels': 2, 'managers': null, 'satellite': true},
        },
        'paymentsEnabled': true,
      });
      expect(b.isPro, isFalse);
      expect(b.isPaid, isFalse);
      expect(b.limits.parcels, 2);
      expect(b.parcelsUsed, 2);
      expect(b.proLimits.managers, isNull); // unlimited
      expect(b.proLimits.satellite, isTrue);
      expect(b.proPricePkr, 4500);
      expect(b.proPeriodDays, 30);
      expect(b.hasPendingPayment, isFalse);
      expect(b.canPay, isTrue);
      expect(b.paymentsEnabled, isTrue);
    });

    test('Pro paid through Safepay has a paid-until date', () {
      final b = Billing.fromJson({
        'plan': 'pro',
        'planName': 'Cropsify Pro',
        'source': 'paid',
        'paidUntil': DateTime.now().toUtc().add(const Duration(days: 3)).toIso8601String(),
        'canPay': true,
        'limits': {'parcels': 8, 'managers': null, 'satellite': true},
        'usage': {'parcels': 3, 'managers': 2},
      });
      expect(b.isPaid, isTrue);
      expect(b.paidUntil!.isUtc, isFalse); // shown in the phone's time
      expect(b.endsSoon, isTrue);
      expect(b.limits.managers, isNull);
    });

    test('Pro given by an admin is Pro, with nothing to pay', () {
      final b = Billing.fromJson({'plan': 'pro', 'planName': 'Cropsify Pro', 'source': 'admin'});
      expect(b.isPro, isTrue);
      expect(b.isPaid, isFalse);
      expect(b.canPay, isFalse);
      expect(b.endsSoon, isFalse);
    });

    test('a checkout from POST /billing/checkout carries the Safepay link', () {
      final c = BillingCheckout.fromJson({
        'txnRefNo': 'T2026101512000012345',
        'amountPkr': 4500,
        'checkoutUrl': 'https://sandbox.api.getsafepay.com/embedded/?tracker=track_x',
        'billing': {
          'plan': 'free',
          'planName': 'Cropsify Free',
          'pendingPayment': {'txnRefNo': 'T2026101512000012345', 'amountPkr': 4500},
        },
      });
      expect(c.checkoutUrl, startsWith('https://sandbox.api.getsafepay.com/'));
      expect(c.billing.hasPendingPayment, isTrue);
      expect(c.billing.isPro, isFalse);
    });

    test('a pending payment is read from POST /billing/refresh', () {
      final r = BillingPaymentResult.fromJson({
        'payment': {'txnRefNo': 'T2026101512000012345', 'amountPkr': 4500, 'status': 'pending', 'message': null},
        'billing': {
          'plan': 'free',
          'planName': 'Cropsify Free',
          'pendingPayment': {'txnRefNo': 'T2026101512000012345', 'amountPkr': 4500},
        },
      });
      expect(r.isPending, isTrue);
      expect(r.billing.hasPendingPayment, isTrue);
      expect(r.billing.isPro, isFalse);
    });

    test('a declined payment carries Safepay’s reason; a refresh with nothing pending has no status', () {
      final failed = BillingPaymentResult.fromJson({
        'payment': {'status': 'failed', 'message': 'The payment was cancelled'},
        'billing': {'plan': 'free', 'planName': 'Cropsify Free'},
      });
      expect(failed.isFailed, isTrue);
      expect(failed.message, 'The payment was cancelled');

      final idle = BillingPaymentResult.fromJson({
        'payment': null,
        'billing': {'plan': 'pro', 'planName': 'Cropsify Pro', 'source': 'paid'},
      });
      expect(idle.status, isNull);
      expect(idle.billing.isPaid, isTrue);
    });
  });

  test('a 402 PLAN_LIMIT is recognised', () {
    const e = AppException('The Free plan allows 2 parcels — upgrade to Pro to add more',
        statusCode: 402, code: 'PLAN_LIMIT');
    expect(e.isPlanLimit, isTrue);
    expect(const AppException('x', statusCode: 409).isPlanLimit, isFalse);
  });
}
