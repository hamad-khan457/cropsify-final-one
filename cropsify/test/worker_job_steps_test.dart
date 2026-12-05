import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:cropsify/data/models/auth_user.dart';
import 'package:cropsify/data/models/task_model.dart';
import 'package:cropsify/l10n/l10n.dart';
import 'package:cropsify/models.dart';
import 'package:cropsify/screens/worker_task_detail_screen.dart';
import 'package:cropsify/state/app_state.dart';
import 'package:cropsify/theme.dart';
import 'package:cropsify/widgets/manager_ui.dart';

/// The worker finishing a job (FR5.18, FR5.20, FR5.21): steps unlock in order,
/// the photo comes after the last one, and "Mark done" waits for both.
Future<void> _pump(WidgetTester tester, AppState app, WorkerTaskModel task) async {
  tester.view.physicalSize = const Size(390, 2000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ChangeNotifierProvider.value(
      value: app,
      child: MaterialApp(
        theme: buildAppTheme(),
        locale: appLocale(role: app.role, lang: app.lang),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: WorkerTaskDetailScreen(task: task),
      ),
    ),
  );
  await tester.pump();
}

AppState _worker({String lang = 'en'}) => AppState()
  ..role = 'worker'
  ..lang = lang
  ..user = const AuthUser(id: 'u1', fullName: 'Asif', email: 'a@example.test', role: 'worker');

WorkerTaskModel _job({int stepsDone = 0, bool hasProof = false, bool? within}) => WorkerJobModel.fromJson({
      'id': 's1',
      'task_id': 't1',
      'title': 'Water the north block',
      'details': 'Open the canal gate. Water rows 1 to 4. Close the gate.',
      'is_done': false,
      'task_title': 'Irrigate',
      'task_status': 'in_progress',
      'priority': 'medium',
      'parcel_name': 'Alipur01',
      'steps': ['Open the canal gate.', 'Water rows 1 to 4.', 'Close the gate.'],
      'steps_done': stepsDone,
      'has_proof': hasProof,
      'proof_within_parcel': within,
    }).toWorkerTask();

void main() {
  test('a job carries the server’s steps and photo state', () {
    final t = _job(stepsDone: 3, hasProof: true, within: false);
    expect(t.steps, hasLength(3));
    expect(t.stepsDone, 3);
    expect(t.proofWithinParcel, isFalse);
    expect(t.readyToComplete, isTrue);
    expect(_job(stepsDone: 3).readyToComplete, isFalse);
    expect(_job(hasProof: true).readyToComplete, isFalse);
  });

  testWidgets('only the next step can be ticked; the rest wait, and so do the photo and "done"',
      (tester) async {
    final task = _job(stepsDone: 1);
    await _pump(tester, _worker(), task);

    expect(find.text('1 of 3 steps done'), findsOneWidget);
    expect(find.byKey(const ValueKey('step-done-1')), findsNothing);
    expect(find.byKey(const ValueKey('step-done-2')), findsOneWidget);
    expect(find.byKey(const ValueKey('step-done-3')), findsNothing);
    expect(find.text('Finish the step above first'), findsOneWidget);
    expect(find.text('Finish every step, then take the photo'), findsOneWidget);
    expect(find.text('Do every step and take the photo to finish the job'), findsOneWidget);

    // "Mark done" is there but switched off until the steps and photo are done.
    final markDone = tester.widget<MPrimaryButton>(
        find.byWidgetPredicate((w) => w is MPrimaryButton && w.label == 'Mark done'));
    expect(markDone.onTap, isNull);
    expect(task.status, TaskStatus.assigned);
  });

  testWidgets('after the last step, the camera is offered', (tester) async {
    await _pump(tester, _worker(), _job(stepsDone: 3));
    expect(find.text('Take a photo of the finished work'), findsOneWidget);
    expect(find.text('Finish the step above first'), findsNothing);
    expect(find.byKey(const ValueKey('step-done-3')), findsNothing);
  });

  testWidgets('with every step and the photo, the job can be finished; an off-farm photo is flagged',
      (tester) async {
    await _pump(tester, _worker(), _job(stepsDone: 3, hasProof: true, within: false));
    expect(find.text('Photo sent with its location'), findsOneWidget);
    expect(find.text('This photo was taken outside the farm — your manager will see that'), findsOneWidget);
    expect(find.text('Do every step and take the photo to finish the job'), findsNothing);
    final markDone = tester.widget<MPrimaryButton>(
        find.byWidgetPredicate((w) => w is MPrimaryButton && w.label == 'Mark done'));
    expect(markDone.onTap, isNotNull);
  });

  testWidgets('a worker in Urdu gets the step button and progress in Urdu', (tester) async {
    await _pump(tester, _worker(lang: 'ur'), _job(stepsDone: 0));
    expect(find.text('ہو گیا'), findsOneWidget);
    expect(find.text('3 میں سے 0 مراحل مکمل'), findsOneWidget);
    expect(find.text('Done'), findsNothing);
  });
}
