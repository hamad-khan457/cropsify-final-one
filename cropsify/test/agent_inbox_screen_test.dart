import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:cropsify/data/api/app_exception.dart';
import 'package:cropsify/data/models/agent_model.dart';
import 'package:cropsify/data/repositories/agent_repository.dart';
import 'package:cropsify/screens/agent_inbox_screen.dart';
import 'package:cropsify/state/app_state.dart';
import 'package:cropsify/theme.dart';

// Labels are written as they read ("Approve", "Heavy rain"), not in capitals.

/// One action as GET /agents/inbox returns it.
Map<String, dynamic> actionJson({
  String id = 'ac1',
  String status = 'awaiting_approval',
  String verdict = 'approval',
  String summary = 'Spray fungicide on Thu 10 Dec',
  bool canDecide = true,
  String? expiresAt,
}) =>
    {
      'id': id, 'parcelId': 'p1', 'parcelName': 'North field', 'kind': 'create_task', 'category': 'spray',
      'summary': summary, 'reason': 'Yellow rust risk is high after 18 mm of rain.',
      'message': null, 'taskId': null, 'taskTitle': null, 'dueDate': '2026-12-10',
      'verdict': verdict, 'why': 'a spray costs money', 'status': status, 'mode': 'live',
      'simulated': false, 'triggers': ['heavy_rain'],
      'createdAt': '2026-12-05T01:02:00Z',
      'expiresAt': expiresAt ?? DateTime.now().add(const Duration(hours: 12)).toUtc().toIso8601String(),
      'canDecide': canDecide,
    };

class _FakeAgents extends AgentRepository {
  List<Map<String, dynamic>> pending;
  List<Map<String, dynamic>> recent;
  AppException? approveError;
  final approved = <String>[];
  final rejected = <String>[];
  final inboxCalls = <String?>[];
  _FakeAgents({this.pending = const [], this.recent = const [], this.approveError});

  @override
  Future<AgentInbox> inbox({String? parcelId}) async {
    inboxCalls.add(parcelId);
    return AgentInbox.fromJson({'pending': pending, 'recent': recent});
  }

  @override
  Future<AgentAction> approve(String actionId, {String? idempotencyKey}) async {
    approved.add(actionId);
    if (approveError != null) throw approveError!;
    final done = actionJson(id: actionId, status: 'approved');
    pending = [];
    recent = [done];
    return AgentAction.fromJson(done);
  }

  @override
  Future<AgentAction> reject(String actionId, {String? note}) async {
    rejected.add(actionId);
    pending = [];
    return AgentAction.fromJson(actionJson(id: actionId, status: 'rejected'));
  }
}

Future<void> _pump(WidgetTester tester, _FakeAgents agents) async {
  tester.view.physicalSize = const Size(390, 1400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ChangeNotifierProvider(
      create: (_) => AppState(agents: agents),
      child: MaterialApp(
          theme: buildAppTheme(), home: const AgentInboxScreen(parcelId: 'p1', parcelName: 'North field')),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test('an action parses with its triggers and labels', () {
    final a = AgentAction.fromJson(actionJson());
    expect(a.isPending, isTrue);
    expect(a.triggers, ['heavy_rain']);
    expect(AgentAction.triggerLabel(a.triggers.single), 'Heavy rain');
    expect(AgentAction.fromJson(actionJson(status: 'shadow', verdict: 'auto')).statusLabel, 'Would have done');
    expect(agentDay('2026-12-10'), 'Thu 10 Dec');
  });

  testWidgets('a pending proposal is approved once, and moves to the timeline', (tester) async {
    final agents = _FakeAgents(pending: [actionJson()]);
    await _pump(tester, agents);

    expect(agents.inboxCalls.first, 'p1');
    expect(find.text('Spray fungicide on Thu 10 Dec'), findsOneWidget);
    expect(find.text('Heavy rain'), findsOneWidget);

    await tester.tap(find.text('Approve'));
    await tester.pumpAndSettle();
    expect(agents.approved, ['ac1']);
    expect(find.text('Approve'), findsNothing);
    expect(find.text('Nothing waits for your decision.'), findsOneWidget);
    expect(find.text('Approved'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4)); // let the toast go
  });

  testWidgets('an expired proposal has no buttons', (tester) async {
    final agents = _FakeAgents(pending: [
      actionJson(expiresAt: DateTime.now().subtract(const Duration(hours: 1)).toUtc().toIso8601String()),
    ]);
    await _pump(tester, agents);
    expect(find.text('Approve'), findsNothing);
    expect(find.textContaining('This proposal expired'), findsOneWidget);
  });

  testWidgets('a manager sees the proposal but cannot decide it', (tester) async {
    final agents = _FakeAgents(pending: [actionJson(canDecide: false)]);
    await _pump(tester, agents);
    expect(find.text('Approve'), findsNothing);
    expect(find.textContaining('Waiting for the landowner'), findsOneWidget);
  });

  testWidgets('a refused approval shows the server\'s field message', (tester) async {
    final agents = _FakeAgents(
      pending: [actionJson()],
      approveError: const AppException('Validation failed', statusCode: 409, code: 'ACTION_STALE', fieldErrors: [
        {'field': 'id', 'message': 'The task changed since the agent proposed this.'},
      ]),
    );
    await _pump(tester, agents);
    await tester.tap(find.text('Approve'));
    await tester.pump();
    expect(find.text('The task changed since the agent proposed this.'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 4));
  });

  testWidgets('a rejection asks for a note, and can be kept instead', (tester) async {
    final agents = _FakeAgents(pending: [actionJson()]);
    await _pump(tester, agents);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Reject'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Keep it'));
    await tester.pumpAndSettle();
    expect(agents.rejected, isEmpty);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Reject'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Sprayed last week');
    await tester.tap(find.widgetWithText(TextButton, 'Reject'));
    await tester.pumpAndSettle();
    expect(agents.rejected, ['ac1']);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('a shadow entry says nothing was changed', (tester) async {
    final agents = _FakeAgents(recent: [actionJson(status: 'shadow', verdict: 'auto', summary: 'Check the field')]);
    await _pump(tester, agents);
    expect(find.text('Would have done'), findsOneWidget);
    expect(find.textContaining('Shadow mode'), findsOneWidget);
  });
}
