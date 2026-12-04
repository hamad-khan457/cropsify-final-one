import '../api/api_config.dart';
import '../api/api_service.dart';
import '../models/manager_model.dart';
import '../models/manager_pay_model.dart';

/// Wraps `/managers`.
///
/// Searching and assigning are the landowner's; `myParcels` is the manager's own
/// view. The server enforces both, so this class simply calls and lets a 403 or
/// 404 come back rather than second-guessing the role here.
class ManagerRepository {
  final ApiService _api;
  ManagerRepository([ApiService? api]) : _api = api ?? ApiService();

  /// Managers a landowner could hire, filtered by name, service area or crop.
  Future<List<ManagerModel>> search({
    String? query,
    String? location,
    String? crop,
    double? minRating,
    int limit = 20,
    int offset = 0,
  }) async {
    final params = <String>[
      if (query != null && query.trim().isNotEmpty) 'q=${Uri.encodeComponent(query.trim())}',
      if (location != null && location.trim().isNotEmpty)
        'location=${Uri.encodeComponent(location.trim())}',
      if (crop != null && crop.trim().isNotEmpty) 'crop=${Uri.encodeComponent(crop.trim())}',
      if (minRating != null) 'minRating=$minRating',
      'limit=$limit',
      if (offset > 0) 'offset=$offset',
    ];
    final res = await _api.authGet('${ApiConfig.managerSearch}?${params.join('&')}');
    return _managers(res, 'managers');
  }

  /// One manager's full profile, including the contact details search omits.
  Future<ManagerModel> profile(String managerId) async {
    final res = await _api.authGet(ApiConfig.managerProfile(managerId));
    final data = res['data'] as Map<String, dynamic>;
    return ManagerModel.fromJson(data['manager'] as Map<String, dynamic>);
  }

  /// Who is currently on a parcel, with the limits set for each of them.
  Future<List<ManagerModel>> assignmentsFor(String parcelId) async {
    final res = await _api.authGet('${ApiConfig.managerAssignments}?parcelId=$parcelId');
    return _managers(res, 'assignments');
  }

  /// Give a manager access to a parcel.
  ///
  /// [permissionLevel] is `view_only`, `standard` or `full`;
  /// [maxExpenseAmount] null means no spending ceiling. [budgetPkr] sets the
  /// parcel's budget (the live one, or a new one for the current season — the
  /// server decides which).
  ///
  /// A parcel has one manager. If it already has one, the server refuses with
  /// code `PARCEL_HAS_MANAGER` unless [replace] is set, in which case the current
  /// manager's access is closed in the same step.
  Future<ManagerModel> assign({
    required String parcelId,
    required String managerId,
    String permissionLevel = 'standard',
    double? maxExpenseAmount,
    bool canCreateTasks = true,
    double? budgetPkr,
    bool replace = false,
    double? monthlySalaryPkr,
  }) async {
    final res = await _api.authPost(ApiConfig.managerAssignments, {
      'parcelId': parcelId,
      'managerId': managerId,
      'permissionLevel': permissionLevel,
      if (maxExpenseAmount != null) 'maxExpenseAmount': maxExpenseAmount,
      'canCreateTasks': canCreateTasks,
      if (budgetPkr != null) 'budgetPkr': budgetPkr,
      if (replace) 'replace': true,
      if (monthlySalaryPkr != null) 'monthlySalaryPkr': monthlySalaryPkr,
    });
    final data = res['data'] as Map<String, dynamic>;
    return ManagerModel.fromJson(data['assignment'] as Map<String, dynamic>);
  }

  /// Change a manager's limits.
  ///
  /// [clearExpenseCeiling] exists because the server distinguishes "leave the
  /// ceiling alone" from "remove it", and an omitted field cannot say the latter.
  Future<ManagerModel> updateAssignment(
    String assignmentId, {
    String? permissionLevel,
    double? maxExpenseAmount,
    bool clearExpenseCeiling = false,
    bool? canCreateTasks,
  }) async {
    final res = await _api.authPatch(ApiConfig.managerAssignment(assignmentId), {
      if (permissionLevel != null) 'permissionLevel': permissionLevel,
      if (clearExpenseCeiling) 'maxExpenseAmount': null
      else if (maxExpenseAmount != null) 'maxExpenseAmount': maxExpenseAmount,
      if (canCreateTasks != null) 'canCreateTasks': canCreateTasks,
    });
    final data = res['data'] as Map<String, dynamic>;
    return ManagerModel.fromJson(data['assignment'] as Map<String, dynamic>);
  }

  /// Remove a manager from a parcel. A soft close on the server, so who was
  /// responsible for past work stays answerable.
  Future<void> revokeAssignment(String assignmentId) =>
      _api.authDelete(ApiConfig.managerAssignment(assignmentId));

  /// Invite somebody who is not on Cropsify yet.
  ///
  /// The returned token is shown exactly once, so the landowner can pass the
  /// link on themselves if the email never arrives. It cannot be read back.
  /// Creates an invitation and returns the single-use link.
  ///
  /// [link] is built by the server, not here: the app has no way to know the web
  /// app's origin, and rebuilding the URL client-side would drift the first time
  /// the web app moves.
  Future<({String invitationId, String token, String link})> invite({
    required String parcelId,
    String? email,
    String? phone,
    double? maxExpenseAmount,
    double? budgetPkr,
    double? monthlySalaryPkr,
  }) async {
    // No permission level: the server's default ('standard') applies to every
    // manager, invited or assigned.
    final res = await _api.authPost(ApiConfig.managerInvitations, {
      'parcelId': parcelId,
      if (email != null && email.trim().isNotEmpty) 'email': email.trim(),
      if (phone != null && phone.trim().isNotEmpty) 'phone': phone.trim(),
      if (maxExpenseAmount != null) 'maxExpenseAmount': maxExpenseAmount,
      if (budgetPkr != null) 'budgetPkr': budgetPkr,
      if (monthlySalaryPkr != null) 'monthlySalaryPkr': monthlySalaryPkr,
    });
    final data = res['data'] as Map<String, dynamic>;
    final invitation = data['invitation'] as Map<String, dynamic>;
    return (
      invitationId: '${invitation['id']}',
      token: '${data['token']}',
      link: '${data['link'] ?? ''}',
    );
  }

  Future<List<Map<String, dynamic>>> invitations() async {
    final res = await _api.authGet(ApiConfig.managerInvitations);
    final list = (res['data'] as Map<String, dynamic>)['invitations'] as List? ?? const [];
    return list.cast<Map<String, dynamic>>();
  }

  Future<void> revokeInvitation(String invitationId) =>
      _api.authDelete(ApiConfig.managerInvitation(invitationId));

  /// The manager's own service area and experience — shown to landowners
  /// deciding whom to hire; the area is also part of the region workers are
  /// suggested from. A null field is left as it is.
  Future<({String? location, int? yearsExperience})> updateMyProfile(
      {String? location, int? yearsExperience}) async {
    final res = await _api.authPut(ApiConfig.managerMyProfile, {
      if (location != null) 'location': location.trim(),
      if (yearsExperience != null) 'yearsExperience': yearsExperience,
    });
    final profile = (res['data'] as Map<String, dynamic>)['profile'] as Map<String, dynamic>? ?? const {};
    return (
      location: profile['location'] as String?,
      yearsExperience: int.tryParse('${profile['years_experience'] ?? ''}'),
    );
  }

  /// The manager's own parcels.
  Future<List<AssignedParcel>> myParcels() async {
    final res = await _api.authGet(ApiConfig.managerMyParcels);
    final list = (res['data'] as Map<String, dynamic>)['parcels'] as List? ?? const [];
    return list
        .map((p) => AssignedParcel.fromJson(p as Map<String, dynamic>))
        .toList();
  }

  /// The scorecard. Read `isPartial` before presenting the headline number.
  Future<ManagerPerformance> performance(String managerId, {String? parcelId}) async {
    final url = parcelId == null
        ? ApiConfig.managerPerformance(managerId)
        : '${ApiConfig.managerPerformance(managerId)}?parcelId=$parcelId';
    final res = await _api.authGet(url);
    return ManagerPerformance.fromJson(res['data'] as Map<String, dynamic>);
  }

  /// One monthly 1–5 star rating per manager, per parcel. Re-rating the same
  /// month replaces rather than stacks.
  Future<void> rate({
    required String managerId,
    required String parcelId,
    required int stars,
    String? note,
  }) =>
      _api.authPost(ApiConfig.managerRatings(managerId), {
        'parcelId': parcelId,
        'stars': stars,
        if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
      });

  /// Monthly star ratings, newest first, optionally for one parcel.
  Future<List<ManagerReview>> reviews(String managerId, {String? parcelId}) async {
    final url = parcelId == null
        ? ApiConfig.managerRatings(managerId)
        : '${ApiConfig.managerRatings(managerId)}?parcelId=$parcelId';
    final res = await _api.authGet(url);
    final list = (res['data'] as Map<String, dynamic>)['ratings'] as List? ?? const [];
    return list.map((r) => ManagerReview.fromJson(r as Map<String, dynamic>)).toList();
  }

  // -- Salary ------------------------------------------------------------------
  // Every money figure comes back from the server; nothing is computed here.

  Future<ManagerPay> pay(String assignmentId) async {
    final res = await _api.authGet(ApiConfig.managerPay(assignmentId));
    return ManagerPay.fromJson(res['data'] as Map<String, dynamic>);
  }

  Future<MyPay> myPay() async {
    final res = await _api.authGet(ApiConfig.managerMyPay);
    return MyPay.fromJson(res['data'] as Map<String, dynamic>);
  }

  /// What the admin's scale pays for a parcel's measured area.
  Future<SalarySuggestion> salarySuggestion(String parcelId) async {
    final res = await _api.authGet('${ApiConfig.managerSalarySuggestion}?parcelId=$parcelId');
    return SalarySuggestion.fromJson(res['data'] as Map<String, dynamic>);
  }

  /// Propose a new salary, with the reason the manager will see - or, with
  /// [followScale], a return to the admin's scale. Nothing changes until the
  /// manager accepts it.
  Future<SalaryProposal> proposeSalary(String assignmentId,
      {double? monthlySalaryPkr, String? reason, bool followScale = false}) async {
    final res = await _api.authPut(ApiConfig.managerSalary(assignmentId), {
      if (followScale) 'followScale': true,
      if (monthlySalaryPkr != null) 'monthlySalaryPkr': monthlySalaryPkr,
      if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
    });
    return SalaryProposal.fromJson((res['data'] as Map<String, dynamic>)['proposal'] as Map<String, dynamic>);
  }

  /// The landowner takes back a proposal the manager has not answered.
  Future<void> withdrawSalaryProposal(String assignmentId) =>
      _api.authDelete(ApiConfig.managerSalaryProposal(assignmentId));

  /// The manager accepts or declines the pending proposal.
  Future<void> answerSalaryProposal(String assignmentId, {required bool accept, String? note}) =>
      _api.authPost('${ApiConfig.managerSalaryProposal(assignmentId)}/${accept ? 'accept' : 'decline'}', {
        if (!accept && note != null && note.trim().isNotEmpty) 'note': note.trim(),
      });

  /// Upload a photo of a salary receipt; returns the attachment id.
  Future<String> uploadSalaryReceipt(String filePath) async {
    final upload = await _api.authPostFile(ApiConfig.attachments, filePath,
        fieldName: 'file', fields: {'kind': 'salary_receipt'});
    final attachment = (upload['data'] as Map<String, dynamic>)['attachment'] as Map<String, dynamic>;
    return '${attachment['id']}';
  }

  Future<void> recordPayment(String assignmentId, {
    required double amountPkr,
    required String method,
    String? paidOn,
    String? note,
    String? receiptAttachmentId,
  }) =>
      _api.authPost(ApiConfig.managerPayments(assignmentId), {
        'amountPkr': amountPkr,
        'method': method,
        if (paidOn != null) 'paidOn': paidOn,
        if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
        if (receiptAttachmentId != null) 'receiptAttachmentId': receiptAttachmentId,
      });

  Future<void> voidPayment(String assignmentId, String paymentId, String reason) =>
      _api.authPost(ApiConfig.managerPaymentVoid(assignmentId, paymentId), {'reason': reason.trim()});

  /// Pay exactly what is owed (the server's figure) and remove the manager.
  Future<void> settle(String assignmentId, {
    required String method,
    String? note,
    String? receiptAttachmentId,
  }) =>
      _api.authPost(ApiConfig.managerSettle(assignmentId), {
        'method': method,
        if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
        if (receiptAttachmentId != null) 'receiptAttachmentId': receiptAttachmentId,
      });

  List<ManagerModel> _managers(Map<String, dynamic> res, String key) {
    final list = (res['data'] as Map<String, dynamic>)[key] as List? ?? const [];
    return list
        .map((m) => ManagerModel.fromJson(m as Map<String, dynamic>))
        .toList();
  }
}
