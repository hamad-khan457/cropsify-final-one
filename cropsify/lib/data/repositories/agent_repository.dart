import '../api/api_config.dart';
import '../api/api_service.dart';
import '../models/agent_model.dart';
import '../offline/local_store.dart' show newUuid;

/// Wraps `/agents`: the AI farm agent's inbox, the landowner's decisions on
/// what it proposed, and "Run agent now". The policy and every change live on
/// the server; the app shows what it is told and sends the landowner's answer.
class AgentRepository {
  final ApiService _api;
  AgentRepository([ApiService? api]) : _api = api ?? ApiService();

  Map<String, dynamic> _data(Map<String, dynamic> res) => (res['data'] as Map).cast<String, dynamic>();

  Future<AgentInbox> inbox({String? parcelId}) async =>
      AgentInbox.fromJson(_data(await _api.authGet(ApiConfig.agentInbox(parcelId: parcelId))));

  /// Carry a proposal out. One key per tap, so a retried request acts once.
  Future<AgentAction> approve(String actionId, {String? idempotencyKey}) async {
    final res = await _api.authPost(ApiConfig.agentApprove(actionId), const {},
        idempotencyKey: idempotencyKey ?? newUuid());
    return AgentAction.fromJson((_data(res)['action'] as Map).cast<String, dynamic>());
  }

  Future<AgentAction> reject(String actionId, {String? note}) async {
    final res = await _api.authPost(ApiConfig.agentReject(actionId), {
      if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
    }, idempotencyKey: newUuid());
    return AgentAction.fromJson((_data(res)['action'] as Map).cast<String, dynamic>());
  }

  Future<AgentRunStarted> runNow(String parcelId) async {
    final data = _data(await _api.authPost(ApiConfig.agentRun, {'parcelId': parcelId}));
    return AgentRunStarted(runId: '${data['runId']}', live: data['live'] == true);
  }
}
