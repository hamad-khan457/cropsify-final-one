import '../api/api_config.dart';
import '../api/api_service.dart';
import '../models/manager_model.dart';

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
  }) async {
    final params = <String>[
      if (query != null && query.trim().isNotEmpty) 'q=${Uri.encodeComponent(query.trim())}',
      if (location != null && location.trim().isNotEmpty)
        'location=${Uri.encodeComponent(location.trim())}',
      if (crop != null && crop.trim().isNotEmpty) 'crop=${Uri.encodeComponent(crop.trim())}',
      if (minRating != null) 'minRating=$minRating',
      'limit=$limit',
    ];
    final res = await _api.authGet('${ApiConfig.managerSearch}?${params.join('&')}');
    return _managers(res, 'managers');
  }

  /// Who is currently on a parcel, with the limits set for each of them.
  Future<List<ManagerModel>> assignmentsFor(String parcelId) async {
    final res = await _api.authGet('${ApiConfig.managerAssignments}?parcelId=$parcelId');
    return _managers(res, 'assignments');
  }

  /// Give a manager access to a parcel.
  ///
  /// [permissionLevel] is `view_only`, `standard` or `full`;
  /// [maxExpenseAmount] null means no spending ceiling.
  Future<ManagerModel> assign({
    required String parcelId,
    required String managerId,
    String permissionLevel = 'standard',
    double? maxExpenseAmount,
    bool canCreateTasks = true,
  }) async {
    final res = await _api.authPost(ApiConfig.managerAssignments, {
      'parcelId': parcelId,
      'managerId': managerId,
      'permissionLevel': permissionLevel,
      if (maxExpenseAmount != null) 'maxExpenseAmount': maxExpenseAmount,
      'canCreateTasks': canCreateTasks,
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
  Future<({String invitationId, String token})> invite({
    required String parcelId,
    String? email,
    String? phone,
    String permissionLevel = 'standard',
  }) async {
    final res = await _api.authPost(ApiConfig.managerInvitations, {
      'parcelId': parcelId,
      if (email != null && email.trim().isNotEmpty) 'email': email.trim(),
      if (phone != null && phone.trim().isNotEmpty) 'phone': phone.trim(),
      'permissionLevel': permissionLevel,
    });
    final data = res['data'] as Map<String, dynamic>;
    final invitation = data['invitation'] as Map<String, dynamic>;
    return (invitationId: '${invitation['id']}', token: '${data['token']}');
  }

  Future<List<Map<String, dynamic>>> invitations() async {
    final res = await _api.authGet(ApiConfig.managerInvitations);
    final list = (res['data'] as Map<String, dynamic>)['invitations'] as List? ?? const [];
    return list.cast<Map<String, dynamic>>();
  }

  Future<void> revokeInvitation(String invitationId) =>
      _api.authDelete(ApiConfig.managerInvitation(invitationId));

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

  List<ManagerModel> _managers(Map<String, dynamic> res, String key) {
    final list = (res['data'] as Map<String, dynamic>)[key] as List? ?? const [];
    return list
        .map((m) => ManagerModel.fromJson(m as Map<String, dynamic>))
        .toList();
  }
}
