import '../api/api_config.dart';
import '../api/api_service.dart';
import '../models/finance_model.dart';

/// Wraps `/finance` — expenses, budgets and vendors.
///
/// Three server rules shape this class and cannot be worked around here:
/// a claim needs a receipt before it exists (CON-9), the submission time is the
/// server's (FR7.14), and an approval that crosses the budget threshold comes
/// back 409 until it is confirmed (FR7.4).
class FinanceRepository {
  final ApiService _api;
  FinanceRepository([ApiService? api]) : _api = api ?? ApiService();

  // ── Expenses ──────────────────────────────────────────────────────────────

  Future<List<ExpenseModel>> expenses({
    String? parcelId,
    String? status,
    String? category,
    int limit = 50,
  }) async {
    final params = <String>[
      if (parcelId != null) 'parcelId=$parcelId',
      if (status != null) 'status=$status',
      if (category != null) 'category=$category',
      'limit=$limit',
    ];
    final res = await _api.authGet('${ApiConfig.expenses}?${params.join('&')}');
    final list = (res['data'] as Map<String, dynamic>)['expenses'] as List? ?? const [];
    return list.map((e) => ExpenseModel.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<ExpenseModel> getExpense(String id) async {
    final res = await _api.authGet(ApiConfig.expense(id));
    return _expense(res);
  }

  /// Upload the receipt, then file the claim.
  ///
  /// Two steps because the server refuses a claim without one, and a single
  /// combined call would mean a failed upload loses the typed description too.
  ///
  /// Returns the claim and whether the server flagged it as a possible
  /// duplicate — flagged, never blocked (FR7.13).
  Future<({ExpenseModel expense, bool flaggedDuplicate})> submitExpense({
    required String parcelId,
    required String category,
    required double amountPkr,
    required String description,
    required String receiptPath,
    String? vendorId,
    bool? deliveredOnTime,
    bool paidBySubmitter = false,
    String? uploadKey,
    String? idempotencyKey,
  }) async {
    final upload = await _api.authPostFile(
      ApiConfig.attachments,
      receiptPath,
      fieldName: 'file',
      fields: {'kind': 'expense_receipt'},
      idempotencyKey: uploadKey,
    );
    final attachment =
        (upload['data'] as Map<String, dynamic>)['attachment'] as Map<String, dynamic>;

    final res = await _api.authPost(ApiConfig.expenses, {
      'parcelId': parcelId,
      'category': category,
      'amountPkr': amountPkr,
      // The server requires at least 20 characters so a receipt can be matched
      // back to a claim (FR7.11).
      'description': description.trim(),
      'receiptAttachmentId': attachment['id'],
      if (vendorId != null) 'vendorId': vendorId,
      // M7 FE-5: the vendor's delivery, when the manager answered.
      if (vendorId != null && deliveredOnTime != null) 'deliveredOnTime': deliveredOnTime,
      // Paid from the manager's own pocket: approved, it is owed back to them.
      if (paidBySubmitter) 'paidBySubmitter': true,
    }, idempotencyKey: idempotencyKey);

    final data = res['data'] as Map<String, dynamic>;
    return (
      expense: ExpenseModel.fromJson(data['expense'] as Map<String, dynamic>),
      flaggedDuplicate: data['possibleDuplicate'] != null,
    );
  }

  /// Approve a claim.
  ///
  /// [confirm] answers the 409 the server returns when this approval would push
  /// the budget past its alert threshold. Send it only after the landowner has
  /// actually seen the warning — passing it blindly defeats the check.
  Future<ExpenseModel> approveExpense(String id, {bool confirm = false, String? note}) async {
    final res = await _api.authPost(ApiConfig.expenseApprove(id), {
      if (confirm) 'confirm': true,
      if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
    });
    return _expense(res);
  }

  /// A reason is mandatory (FR7.9).
  Future<ExpenseModel> rejectExpense(String id, String reason) async {
    final res = await _api.authPost(ApiConfig.expenseReject(id), {'reason': reason.trim()});
    return _expense(res);
  }

  // ── Budgets ───────────────────────────────────────────────────────────────

  Future<List<BudgetModel>> budgets({String? parcelId}) async {
    final res = await _api.authGet(
      parcelId == null ? ApiConfig.budgets : '${ApiConfig.budgets}?parcelId=$parcelId',
    );
    final list = (res['data'] as Map<String, dynamic>)['budgets'] as List? ?? const [];
    return list.map((b) => BudgetModel.fromJson(b as Map<String, dynamic>)).toList();
  }

  /// Allocate a season's budget. Landowner only; the server refuses a manager.
  Future<BudgetModel> setBudget({
    required String parcelId,
    required String season,
    required double amountPkr,
    int alertThresholdPct = 80,
  }) async {
    final res = await _api.authPost(ApiConfig.budgets, {
      'parcelId': parcelId,
      'season': season.trim(),
      'amountPkr': amountPkr,
      'alertThresholdPct': alertThresholdPct,
    });
    final data = res['data'] as Map<String, dynamic>;
    return BudgetModel.fromJson(data['budget'] as Map<String, dynamic>);
  }

  Future<BudgetModel> updateBudget(String id,
      {double? amountPkr, int? alertThresholdPct}) async {
    final res = await _api.authPatch(ApiConfig.budget(id), {
      if (amountPkr != null) 'amountPkr': amountPkr,
      if (alertThresholdPct != null) 'alertThresholdPct': alertThresholdPct,
    });
    final data = res['data'] as Map<String, dynamic>;
    return BudgetModel.fromJson(data['budget'] as Map<String, dynamic>);
  }

  // ── Vendors ───────────────────────────────────────────────────────────────

  Future<List<VendorModel>> vendors() async {
    final res = await _api.authGet(ApiConfig.vendors);
    final list = (res['data'] as Map<String, dynamic>)['vendors'] as List? ?? const [];
    return list.map((v) => VendorModel.fromJson(v as Map<String, dynamic>)).toList();
  }

  Future<VendorModel> addVendor({
    required String name,
    String? phone,
    String? paymentTerms,
    String? notes,
  }) async {
    final res = await _api.authPost(ApiConfig.vendors, {
      'name': name.trim(),
      if (phone != null && phone.trim().isNotEmpty) 'phone': phone.trim(),
      if (paymentTerms != null && paymentTerms.trim().isNotEmpty)
        'paymentTerms': paymentTerms.trim(),
      if (notes != null && notes.trim().isNotEmpty) 'notes': notes.trim(),
    });
    final data = res['data'] as Map<String, dynamic>;
    return VendorModel.fromJson(data['vendor'] as Map<String, dynamic>);
  }

  Future<void> removeVendor(String id) => _api.authDelete(ApiConfig.vendor(id));

  /// Approved purchases from one vendor and their pricing per category (FR7.5).
  Future<VendorHistory> vendorHistory(String id) async {
    final res = await _api.authGet(ApiConfig.vendorExpenses(id));
    return VendorHistory.fromJson(res['data'] as Map<String, dynamic>);
  }

  // ── Crop cycles: profit and loss per seasonal plan (M7 FE-4) ─────────────

  Future<CropCycleReport> cropCycles({String? parcelId}) async {
    final res = await _api.authGet(
        parcelId == null ? ApiConfig.cropCycles : '${ApiConfig.cropCycles}?parcelId=$parcelId');
    return CropCycleReport.fromJson((res['data'] as Map).cast<String, dynamic>());
  }

  /// The server computes the amount from quantity × price; none is sent.
  Future<void> recordSale(String planId, {required double quantity40kg, required double pricePkrPer40kg,
      required String soldOn, String? buyer}) =>
      _api.authPost(ApiConfig.cropCycleSales(planId), {
        'quantity40kg': quantity40kg,
        'pricePkrPer40kg': pricePkrPer40kg,
        'soldOn': soldOn,
        if (buyer != null && buyer.trim().isNotEmpty) 'buyer': buyer.trim(),
      });

  Future<void> deleteSale(String saleId) => _api.authDelete(ApiConfig.harvestSale(saleId));

  // ── Reporting ─────────────────────────────────────────────────────────────

  Future<FinanceSummary> summary({String? parcelId, String? season}) async {
    final params = <String>[
      if (parcelId != null) 'parcelId=$parcelId',
      if (season != null) 'season=${Uri.encodeComponent(season)}',
    ];
    final res = await _api.authGet(
      params.isEmpty ? ApiConfig.financeSummary : '${ApiConfig.financeSummary}?${params.join('&')}',
    );
    return FinanceSummary.fromJson(res['data'] as Map<String, dynamic>);
  }

  /// Email the expense report to the landowner's own verified address (FR7.5).
  /// The server builds it from the same rows as the summary, so its totals match
  /// what the ledger shows for the same filters. A manager gets 403.
  /// [format] is `csv` or `pdf`; both are built from the same rows.
  Future<FinanceReportReceipt> emailReport(
      {String? parcelId, String? season, String format = 'csv'}) async {
    final params = <String>[
      if (parcelId != null) 'parcelId=$parcelId',
      if (season != null) 'season=${Uri.encodeComponent(season)}',
      'format=$format',
    ];
    final res = await _api.authPost(
      '${ApiConfig.financeExportEmail}?${params.join('&')}',
      const {},
    );
    return FinanceReportReceipt.fromJson(res['data'] as Map<String, dynamic>);
  }

  ExpenseModel _expense(Map<String, dynamic> res) {
    final data = res['data'] as Map<String, dynamic>;
    return ExpenseModel.fromJson(data['expense'] as Map<String, dynamic>);
  }
}
