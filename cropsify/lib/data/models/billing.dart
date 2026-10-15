/// What a plan allows (`limits` in `GET /billing`). Null means unlimited.
class PlanLimits {
  final int? parcels;
  final int? managers;
  final bool satellite;

  const PlanLimits({this.parcels, this.managers, this.satellite = false});

  factory PlanLimits.fromJson(Map<String, dynamic>? j) => PlanLimits(
        parcels: (j?['parcels'] as num?)?.toInt(),
        managers: (j?['managers'] as num?)?.toInt(),
        satellite: j?['satellite'] == true,
      );
}

/// The landowner's plan — Billing & plan (`GET /billing`). Every field comes
/// from the server, which takes it from JazzCash's own answer; the app never
/// decides it.
class Billing {
  /// 'free' or 'pro' — the plan in force now.
  final String plan;
  final String planName;

  /// Where Pro comes from: 'jazzcash', 'admin', 'default' — null on Free.
  final String? source;

  /// The end of the prepaid Pro period. Pro does not renew by itself.
  final DateTime? paidUntil;

  /// The JazzCash account that paid, masked: "0300•••4567".
  final String? wallet;

  /// A payment still waiting for the landowner's MPIN, or for JazzCash.
  final bool hasPendingPayment;

  /// Whether Upgrade / Renew can take a payment now — false while a whole
  /// period is already paid ahead, for admin-given Pro, or with no gateway.
  final bool canPay;
  final PlanLimits limits;
  final int parcelsUsed;
  final int managersUsed;
  final int proPricePkr;
  final int proPeriodDays;
  final PlanLimits proLimits;
  final PlanLimits freeLimits;

  /// False until the server has JazzCash credentials — the upgrade button says so.
  final bool paymentsEnabled;

  const Billing({
    required this.plan,
    required this.planName,
    this.source,
    this.paidUntil,
    this.wallet,
    this.hasPendingPayment = false,
    this.canPay = false,
    this.limits = const PlanLimits(),
    this.parcelsUsed = 0,
    this.managersUsed = 0,
    this.proPricePkr = 4500,
    this.proPeriodDays = 30,
    this.proLimits = const PlanLimits(),
    this.freeLimits = const PlanLimits(),
    this.paymentsEnabled = false,
  });

  factory Billing.fromJson(Map<String, dynamic> j) {
    final usage = j['usage'] as Map<String, dynamic>? ?? const {};
    final pro = j['pro'] as Map<String, dynamic>? ?? const {};
    final free = j['free'] as Map<String, dynamic>? ?? const {};
    return Billing(
      plan: j['plan'] as String? ?? 'free',
      planName: j['planName'] as String? ?? 'Cropsify Free',
      source: j['source'] as String?,
      paidUntil: DateTime.tryParse('${j['paidUntil'] ?? ''}')?.toLocal(),
      wallet: j['wallet'] as String?,
      hasPendingPayment: j['pendingPayment'] != null,
      canPay: j['canPay'] == true,
      limits: PlanLimits.fromJson(j['limits'] as Map<String, dynamic>?),
      parcelsUsed: (usage['parcels'] as num?)?.toInt() ?? 0,
      managersUsed: (usage['managers'] as num?)?.toInt() ?? 0,
      proPricePkr: (pro['pricePkr'] as num?)?.toInt() ?? 4500,
      proPeriodDays: (pro['periodDays'] as num?)?.toInt() ?? 30,
      proLimits: PlanLimits.fromJson(pro['limits'] as Map<String, dynamic>?),
      freeLimits: PlanLimits.fromJson(free['limits'] as Map<String, dynamic>?),
      paymentsEnabled: j['paymentsEnabled'] == true,
    );
  }

  bool get isPro => plan == 'pro';

  /// Paid through JazzCash — so there is a "paid until" date and a Renew button.
  bool get isPaid => isPro && source == 'jazzcash';

  /// Paid Pro ending within a week: the screen nudges towards Renew.
  bool get endsSoon =>
      isPaid && paidUntil != null && paidUntil!.difference(DateTime.now()) < const Duration(days: 7);
}

/// What `POST /billing/pay` and `POST /billing/refresh` answer: how the payment
/// went, and the plan after it.
class BillingPaymentResult {
  /// 'paid', 'pending' (waiting for the MPIN or for JazzCash) or 'failed'.
  /// Null from a refresh with nothing pending.
  final String? status;

  /// JazzCash's own words — e.g. why a payment was declined.
  final String? message;
  final Billing billing;

  const BillingPaymentResult({this.status, this.message, required this.billing});

  factory BillingPaymentResult.fromJson(Map<String, dynamic> j) {
    final payment = j['payment'] as Map<String, dynamic>?;
    return BillingPaymentResult(
      status: payment?['status'] as String?,
      message: payment?['message'] as String?,
      billing: Billing.fromJson(j['billing'] as Map<String, dynamic>),
    );
  }

  bool get isPaid => status == 'paid';
  bool get isPending => status == 'pending';
  bool get isFailed => status == 'failed';
}
