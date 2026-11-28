import '../../models.dart';

/// Money, as the backend stores it (`/api/v1/finance`).
///
/// Every amount arrives as a string — PostgreSQL DECIMAL through the pg driver —
/// so nothing here casts, it parses. The app rounds to whole rupees for display
/// because that is how the screens are written; the server keeps the paisa.

class ExpenseModel {
  final String id;
  final String parcelId;
  final String? parcelName;
  final String? budgetId;
  final String? submittedBy;
  final String? submittedByName;
  final String category;
  final double amountPkr;
  final String description;
  final String? receiptAttachmentId;
  final String? vendorId;
  final String? vendorName;

  /// `pending`, `approved` or `rejected`.
  final String status;
  final String? reviewedBy;
  final String? reviewedByName;
  final DateTime? reviewedAt;
  final String? reviewNote;

  /// Flagged, never blocked — a real second delivery is not fraud (FR7.13).
  final bool isPossibleDuplicate;
  final String? duplicateOf;

  /// Stamped by the server, never by the device (FR7.14).
  final DateTime? submittedAt;

  const ExpenseModel({
    required this.id,
    required this.parcelId,
    required this.category,
    required this.amountPkr,
    required this.description,
    required this.status,
    this.parcelName,
    this.budgetId,
    this.submittedBy,
    this.submittedByName,
    this.receiptAttachmentId,
    this.vendorId,
    this.vendorName,
    this.reviewedBy,
    this.reviewedByName,
    this.reviewedAt,
    this.reviewNote,
    this.isPossibleDuplicate = false,
    this.duplicateOf,
    this.submittedAt,
  });

  factory ExpenseModel.fromJson(Map<String, dynamic> j) => ExpenseModel(
        id: '${j['id']}',
        parcelId: '${j['parcel_id']}',
        parcelName: j['parcel_name'] as String?,
        budgetId: j['budget_id'] as String?,
        submittedBy: j['submitted_by'] as String?,
        submittedByName: j['submitted_by_name'] as String?,
        category: j['category'] as String? ?? 'other',
        amountPkr: _d(j['amount_pkr']) ?? 0,
        description: j['description'] as String? ?? '',
        receiptAttachmentId: j['receipt_attachment_id'] as String?,
        vendorId: j['vendor_id'] as String?,
        vendorName: j['vendor_name'] as String?,
        status: j['status'] as String? ?? 'pending',
        reviewedBy: j['reviewed_by'] as String?,
        reviewedByName: j['reviewed_by_name'] as String?,
        reviewedAt: _date(j['reviewed_at']),
        reviewNote: j['review_note'] as String?,
        isPossibleDuplicate: j['is_possible_duplicate'] == true,
        duplicateOf: j['duplicate_of'] as String?,
        submittedAt: _date(j['submitted_at']),
      );

  /// The view model the finance screens render. Their `status` is a capitalised
  /// display string rather than the wire value.
  ExpenseItem toExpenseItem() => ExpenseItem(
        id: id,
        cat: _categoryLabel(category),
        title: description,
        amount: amountPkr.round(),
        mgr: submittedByName ?? '—',
        parcel: parcelName ?? '—',
        date: submittedAt == null ? '' : _shortDate(submittedAt!),
        dup: isPossibleDuplicate,
        status: _statusLabel(status),
      );

  static String _categoryLabel(String c) =>
      c.isEmpty ? 'Other' : c[0].toUpperCase() + c.substring(1);

  static String _statusLabel(String s) => switch (s) {
        'approved' => 'Approved',
        'rejected' => 'Rejected',
        _ => 'Pending',
      };

  /// The wire value for a display label, for filtering against the API.
  static String wireStatus(String label) => label.toLowerCase();
}

/// A parcel's allocation, with utilisation the server derived from approved
/// expenses rather than from a stored running total.
class BudgetModel {
  final String id;
  final String parcelId;
  final String? parcelName;
  final String season;
  final double amountPkr;
  final double spentPkr;

  /// What is awaiting review. Not spent yet, but committed in practice.
  final double pendingPkr;
  final double remainingPkr;
  final int utilisationPct;

  /// Utilisation if everything in the queue were approved — the figure that
  /// tells a landowner whether they are about to overspend.
  final int projectedPct;
  final int alertThresholdPct;
  final bool overThreshold;

  const BudgetModel({
    required this.id,
    required this.parcelId,
    required this.season,
    required this.amountPkr,
    required this.spentPkr,
    required this.pendingPkr,
    required this.remainingPkr,
    required this.utilisationPct,
    required this.projectedPct,
    required this.alertThresholdPct,
    required this.overThreshold,
    this.parcelName,
  });

  factory BudgetModel.fromJson(Map<String, dynamic> j) => BudgetModel(
        id: '${j['id']}',
        parcelId: '${j['parcel_id']}',
        parcelName: j['parcel_name'] as String?,
        season: j['season'] as String? ?? '',
        amountPkr: _d(j['amount_pkr']) ?? 0,
        spentPkr: _d(j['spent_pkr']) ?? 0,
        pendingPkr: _d(j['pending_pkr']) ?? 0,
        remainingPkr: _d(j['remaining_pkr']) ?? 0,
        utilisationPct: _i(j['utilisation_pct']) ?? 0,
        projectedPct: _i(j['projected_pct']) ?? 0,
        alertThresholdPct: _i(j['alert_threshold_pct']) ?? 80,
        overThreshold: j['over_threshold'] == true,
      );

  BudgetLine toBudgetLine() => BudgetLine(
        budgetId: id,
        name: parcelName ?? season,
        spent: spentPkr.round(),
        cap: amountPkr.round(),
        pct: utilisationPct,
        parcelId: parcelId,
        season: season,
        pending: pendingPkr.round(),
        projectedPct: projectedPct,
      );
}

class VendorModel {
  final String id;
  final String name;
  final String? phone;
  final String? paymentTerms;
  final String? notes;
  final double totalSpent;
  final int purchaseCount;
  final DateTime? lastPurchaseAt;

  const VendorModel({
    required this.id,
    required this.name,
    this.phone,
    this.paymentTerms,
    this.notes,
    this.totalSpent = 0,
    this.purchaseCount = 0,
    this.lastPurchaseAt,
  });

  factory VendorModel.fromJson(Map<String, dynamic> j) => VendorModel(
        id: '${j['id']}',
        name: j['name'] as String? ?? '',
        phone: j['phone'] as String?,
        paymentTerms: j['payment_terms'] as String?,
        notes: j['notes'] as String?,
        totalSpent: _d(j['total_spent']) ?? 0,
        purchaseCount: _i(j['purchase_count']) ?? 0,
        lastPurchaseAt: _date(j['last_purchase_at']),
      );
}

/// What was bought from one vendor (`GET /finance/vendors/:id/expenses`, FR7.5).
/// Approved purchases only; the server groups them so every client shows the
/// same averages.
/// How a vendor has done (M7 FE-5): delivery from the managers' "on time?"
/// answers, and how its bills fared at review. Percentages are null with nothing
/// to base them on.
class VendorPerformance {
  final int expenses;
  final int deliveryAnswered;
  final int? onTimePct;
  final int? rejectedPct;
  final int? duplicatePct;

  const VendorPerformance({this.expenses = 0, this.deliveryAnswered = 0, this.onTimePct,
      this.rejectedPct, this.duplicatePct});

  factory VendorPerformance.fromJson(Map<String, dynamic>? j) => j == null
      ? const VendorPerformance()
      : VendorPerformance(
          expenses: _i(j['expenses']) ?? 0,
          deliveryAnswered: _i(j['deliveryAnswered']) ?? 0,
          onTimePct: _i(j['onTimePct']),
          rejectedPct: _i(j['rejectedPct']),
          duplicatePct: _i(j['duplicatePct']),
        );
}

class VendorHistory {
  final VendorModel vendor;
  final List<VendorPurchase> purchases;
  final List<VendorCategoryPrice> byCategory;
  final VendorPerformance performance;

  const VendorHistory({
    required this.vendor,
    required this.purchases,
    required this.byCategory,
    this.performance = const VendorPerformance(),
  });

  factory VendorHistory.fromJson(Map<String, dynamic> j) {
    final purchases = j['purchases'];
    final cats = j['byCategory'];
    return VendorHistory(
      vendor: VendorModel.fromJson((j['vendor'] as Map).cast<String, dynamic>()),
      purchases: purchases is List
          ? purchases
              .whereType<Map>()
              .map((p) => VendorPurchase.fromJson(p.cast<String, dynamic>()))
              .toList()
          : const [],
      byCategory: cats is List
          ? cats
              .whereType<Map>()
              .map((c) => VendorCategoryPrice.fromJson(c.cast<String, dynamic>()))
              .toList()
          : const [],
      performance: VendorPerformance.fromJson((j['performance'] as Map?)?.cast<String, dynamic>()),
    );
  }
}

class VendorPurchase {
  final String id;
  final String? parcelName;
  final String category;
  final double amountPkr;
  final String description;
  final DateTime? submittedAt;

  const VendorPurchase({
    required this.id,
    required this.category,
    required this.amountPkr,
    required this.description,
    this.parcelName,
    this.submittedAt,
  });

  factory VendorPurchase.fromJson(Map<String, dynamic> j) => VendorPurchase(
        id: '${j['id']}',
        parcelName: j['parcel_name'] as String?,
        category: j['category'] as String? ?? 'other',
        amountPkr: _d(j['amount_pkr']) ?? 0,
        description: j['description'] as String? ?? '',
        submittedAt: _date(j['submitted_at']),
      );

  String get date => submittedAt == null ? '' : _shortDate(submittedAt!);
}

class VendorCategoryPrice {
  final String category;
  final int count;
  final double totalPkr;
  final double avgPkr;
  final double minPkr;
  final double maxPkr;
  final DateTime? lastAt;

  const VendorCategoryPrice({
    required this.category,
    required this.count,
    required this.totalPkr,
    required this.avgPkr,
    required this.minPkr,
    required this.maxPkr,
    this.lastAt,
  });

  factory VendorCategoryPrice.fromJson(Map<String, dynamic> j) => VendorCategoryPrice(
        category: j['category'] as String? ?? 'other',
        count: _i(j['count']) ?? 0,
        totalPkr: _d(j['totalPkr']) ?? 0,
        avgPkr: _d(j['avgPkr']) ?? 0,
        minPkr: _d(j['minPkr']) ?? 0,
        maxPkr: _d(j['maxPkr']) ?? 0,
        lastAt: _date(j['lastAt']),
      );

  String get label =>
      category.isEmpty ? 'Other' : category[0].toUpperCase() + category.substring(1);
}

/// What `POST /finance/export/email` reports back: where it went and its totals.
class FinanceReportReceipt {
  final String sentTo;
  final int count;
  final double approvedPkr;

  const FinanceReportReceipt({
    required this.sentTo,
    required this.count,
    required this.approvedPkr,
  });

  factory FinanceReportReceipt.fromJson(Map<String, dynamic> j) => FinanceReportReceipt(
        sentTo: j['sentTo'] as String? ?? '',
        count: _i(j['count']) ?? 0,
        approvedPkr: _d(j['approvedPkr']) ?? 0,
      );
}

/// The finance screen's headline figures and category breakdown (FR7.1, FR7.2).
class FinanceSummary {
  final double approvedPkr;
  final double pendingPkr;
  final double rejectedPkr;
  final int pendingCount;

  /// How many pending claims the server flagged as possible duplicates.
  final int flaggedCount;
  final double allocatedPkr;
  final double remainingPkr;
  final List<CategorySpend> byCategory;
  final List<BudgetModel> budgets;

  const FinanceSummary({
    required this.approvedPkr,
    required this.pendingPkr,
    required this.rejectedPkr,
    required this.pendingCount,
    required this.flaggedCount,
    required this.allocatedPkr,
    required this.remainingPkr,
    required this.byCategory,
    required this.budgets,
  });

  factory FinanceSummary.fromJson(Map<String, dynamic> j) {
    final cats = j['byCategory'];
    final budgets = j['budgets'];
    return FinanceSummary(
      approvedPkr: _d(j['approvedPkr']) ?? 0,
      pendingPkr: _d(j['pendingPkr']) ?? 0,
      rejectedPkr: _d(j['rejectedPkr']) ?? 0,
      pendingCount: _i(j['pendingCount']) ?? 0,
      flaggedCount: _i(j['flaggedCount']) ?? 0,
      allocatedPkr: _d(j['allocatedPkr']) ?? 0,
      remainingPkr: _d(j['remainingPkr']) ?? 0,
      byCategory: cats is List
          ? cats
              .whereType<Map>()
              .map((c) => CategorySpend.fromJson(c.cast<String, dynamic>()))
              .toList()
          : const [],
      budgets: budgets is List
          ? budgets
              .whereType<Map>()
              .map((b) => BudgetModel.fromJson(b.cast<String, dynamic>()))
              .toList()
          : const [],
    );
  }
}

class CategorySpend {
  final String category;
  final double amountPkr;
  final int count;

  /// The server computes the share so every client agrees on the donut.
  final int pct;

  const CategorySpend({
    required this.category,
    required this.amountPkr,
    required this.count,
    required this.pct,
  });

  factory CategorySpend.fromJson(Map<String, dynamic> j) => CategorySpend(
        category: j['category'] as String? ?? 'other',
        amountPkr: _d(j['amountPkr']) ?? 0,
        count: _i(j['count']) ?? 0,
        pct: _i(j['pct']) ?? 0,
      );

  String get label =>
      category.isEmpty ? 'Other' : category[0].toUpperCase() + category.substring(1);
}

double? _d(dynamic v) => v == null ? null : double.tryParse(v.toString());
int? _i(dynamic v) => v == null ? null : int.tryParse(v.toString());
DateTime? _date(dynamic v) => v == null ? null : DateTime.tryParse('$v')?.toLocal();

String _shortDate(DateTime d) {
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
                  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${d.day} ${months[d.month - 1]}';
}

// ---------------------------------------------------------------------------
// Profit and loss per crop cycle (M7 FE-4): GET /finance/crop-cycles
// ---------------------------------------------------------------------------

/// What a crop cycle earned: recorded sales (`actual`), the projection the plan
/// was accepted on (`projected`), or nothing to go on (`none`).
class CycleRevenue {
  final String basis;
  final int? amountPkr;
  const CycleRevenue({required this.basis, this.amountPkr});

  factory CycleRevenue.fromJson(Map<String, dynamic>? j) =>
      CycleRevenue(basis: (j?['basis'] as String?) ?? 'none', amountPkr: _i(j?['amountPkr']));

  bool get isActual => basis == 'actual';
  bool get isProjected => basis == 'projected';
}

class HarvestSale {
  final String id;
  final double quantity40kg;
  final double pricePkrPer40kg;
  final int amountPkr;
  final String? buyer;
  final String soldOn;

  const HarvestSale({required this.id, required this.quantity40kg, required this.pricePkrPer40kg,
      required this.amountPkr, this.buyer, required this.soldOn});

  factory HarvestSale.fromJson(Map<String, dynamic> j) => HarvestSale(
        id: '${j['id']}',
        quantity40kg: _d(j['quantity_40kg']) ?? 0,
        pricePkrPer40kg: _d(j['price_pkr_per_40kg']) ?? 0,
        amountPkr: _i(j['amount_pkr']) ?? 0,
        buyer: j['buyer'] as String?,
        soldOn: '${j['sold_on'] ?? ''}',
      );
}

class CropCycle {
  final String planId;
  final String parcelName;
  final String cropName;
  final String? season;
  final String status;
  final String sowingDate;
  final String harvestDate;
  final double? areaAcres;
  final String costFrom;
  final String costTo;
  final int costPkr;
  final List<({String category, int amountPkr})> costByCategory;
  final CycleRevenue revenue;
  final int? profitPkr;
  final int? profitPerAcrePkr;
  final List<HarvestSale> sales;

  const CropCycle({
    required this.planId, required this.parcelName, required this.cropName, this.season,
    required this.status, required this.sowingDate, required this.harvestDate, this.areaAcres,
    required this.costFrom, required this.costTo, required this.costPkr, this.costByCategory = const [],
    required this.revenue, this.profitPkr, this.profitPerAcrePkr, this.sales = const [],
  });

  factory CropCycle.fromJson(Map<String, dynamic> j) {
    final window = (j['cost_window'] as Map?)?.cast<String, dynamic>() ?? const {};
    return CropCycle(
      planId: '${j['plan_id']}',
      parcelName: (j['parcel_name'] as String?) ?? '',
      cropName: (j['crop_name'] as String?) ?? '',
      season: j['season'] as String?,
      status: (j['status'] as String?) ?? '',
      sowingDate: '${j['sowing_date'] ?? ''}',
      harvestDate: '${j['harvest_date'] ?? ''}',
      areaAcres: _d(j['area_acres']),
      costFrom: '${window['from'] ?? ''}',
      costTo: '${window['to'] ?? ''}',
      costPkr: _i(j['cost_pkr']) ?? 0,
      costByCategory: [
        for (final c in (j['cost_by_category'] as List?) ?? const [])
          (category: '${(c as Map)['category']}', amountPkr: _i(c['amountPkr']) ?? 0),
      ],
      revenue: CycleRevenue.fromJson((j['revenue'] as Map?)?.cast<String, dynamic>()),
      profitPkr: _i(j['profit_pkr']),
      profitPerAcrePkr: _i(j['profit_per_acre_pkr']),
      sales: [
        for (final s in (j['sales'] as List?) ?? const [])
          HarvestSale.fromJson((s as Map).cast<String, dynamic>()),
      ],
    );
  }
}

/// One parcel's approved spending over the last 12 months, per measured acre.
class ParcelCostPerAcre {
  final String parcelName;
  final double? areaAcres;
  final int costPkr;
  final int? costPerAcrePkr;
  const ParcelCostPerAcre({required this.parcelName, this.areaAcres, required this.costPkr, this.costPerAcrePkr});

  factory ParcelCostPerAcre.fromJson(Map<String, dynamic> j) => ParcelCostPerAcre(
        parcelName: (j['parcel_name'] as String?) ?? '',
        areaAcres: _d(j['area_acres']),
        costPkr: _i(j['cost_pkr']) ?? 0,
        costPerAcrePkr: _i(j['cost_per_acre_pkr']),
      );
}

class CropCycleReport {
  final List<CropCycle> cycles;
  final List<ParcelCostPerAcre> comparison;
  const CropCycleReport({this.cycles = const [], this.comparison = const []});

  factory CropCycleReport.fromJson(Map<String, dynamic> j) => CropCycleReport(
        cycles: [for (final c in (j['cycles'] as List?) ?? const [])
          CropCycle.fromJson((c as Map).cast<String, dynamic>())],
        comparison: [for (final c in (j['comparison'] as List?) ?? const [])
          ParcelCostPerAcre.fromJson((c as Map).cast<String, dynamic>())],
      );
}
