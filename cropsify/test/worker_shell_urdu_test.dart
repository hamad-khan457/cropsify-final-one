import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:cropsify/data/models/auth_user.dart';
import 'package:cropsify/data/models/task_model.dart';
import 'package:cropsify/data/models/worker_model.dart';
import 'package:cropsify/data/repositories/task_repository.dart';
import 'package:cropsify/data/repositories/worker_repository.dart';
import 'package:cropsify/l10n/l10n.dart';
import 'package:cropsify/models.dart';
import 'package:cropsify/screens/worker_shell.dart';
import 'package:cropsify/screens/worker_task_detail_screen.dart';
import 'package:cropsify/state/app_state.dart';
import 'package:cropsify/theme.dart';
import 'package:cropsify/widgets/common.dart';

/// FR1.34: a worker using the app in Urdu sees no English label anywhere in
/// their shell — not on Today, Tasks, Attendance or Wallet, and not on a job.
///
/// The worker is signed in with real-shaped records (a job, a day of
/// attendance, a wage statement) so every label the server data drives is on
/// screen. What the manager typed is the manager's own text and is shown as
/// written, so it is in Urdu here: any Latin left on screen is the app's.

class _Tasks extends TaskRepository {
  @override
  Future<List<WorkerJobModel>> mySubtasks() async => const [
        WorkerJobModel(
          id: 's1',
          taskId: 't1',
          title: 'قطار ۴ کی گوڈی',
          details: 'ہاتھ سے جڑی بوٹیاں نکالیں۔ دستانے پہنیں۔',
          isDone: false,
          taskTitle: 'جڑی بوٹیوں کی صفائی',
          taskStatus: 'in_progress',
          priority: 'high',
          parcelName: 'علی پور',
        ),
        WorkerJobModel(
          id: 's2',
          taskId: 't2',
          title: 'نالی صاف کریں',
          isDone: true,
          taskTitle: 'آبپاشی',
          taskStatus: 'in_progress',
          priority: 'low',
          parcelName: 'علی پور',
        ),
      ];
}

class _Workers extends WorkerRepository {
  @override
  Future<List<WorkerModel>> list({String? parcelId, String? date}) async => [
        WorkerModel(
          id: 'w1',
          parcelId: 'p1',
          parcelName: 'علی پور',
          fullName: 'عبدالرحمٰن',
          dailyWagePkr: 900,
          skill: 'Sprayer',
          todayCheckIn: DateTime.now().copyWith(hour: 8, minute: 5),
          todayWithinGeofence: true,
        ),
      ];

  @override
  Future<List<AttendanceModel>> attendanceForMonth(String workerId, {String? month}) async => [
        AttendanceModel(
          id: 'a1',
          workerId: 'w1',
          parcelId: 'p1',
          workDate: '2026-10-21',
          status: 'present',
          checkInAt: DateTime(2026, 10, 21, 8),
          checkOutAt: DateTime(2026, 10, 21, 16, 30),
        ),
        AttendanceModel(
          id: 'a2',
          workerId: 'w1',
          parcelId: 'p1',
          workDate: '2026-10-22',
          status: 'present',
          checkInAt: DateTime(2026, 10, 22, 8, 5),
        ),
      ];

  @override
  Future<WageStatement> wages(String workerId, {String? month}) async => const WageStatement(
        workerId: 'w1',
        workerName: 'عبدالرحمٰن',
        month: '2026-10',
        dailyWagePkr: 900,
        lateDeductionPct: 25,
        lines: [
          WageLine(status: 'present', days: 14, perDayPkr: 900, totalPkr: 12600),
          WageLine(status: 'late', days: 2, perDayPkr: 675, totalPkr: 1350),
        ],
        daysWorked: 16,
        locationMismatches: 1,
        totalPkr: 13950,
      );
}

Future<AppState> _urduWorker() async {
  final app = AppState(tasks: _Tasks(), workers: _Workers())
    ..role = 'worker'
    ..lang = 'ur'
    ..user = const AuthUser(id: 'u1', fullName: 'عبدالرحمٰن', email: 'w@example.test', role: 'worker');
  await app.loadMyWork();
  return app;
}

Future<void> _pump(WidgetTester tester, AppState app, Widget home) async {
  tester.view.physicalSize = const Size(390, 2400);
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
        home: home,
      ),
    ),
  );
  await tester.pump();
}

/// Latin that may legitimately sit in an Urdu screen: the switch back to
/// English (labelled in English on purpose), the currency code on amounts,
/// and AM/PM on clock times, which Urdu (CLDR `ur`) writes in Latin too.
final _allowed = RegExp(r'^EN$|PKR|\b(AM|PM)\b');

List<String> _englishOnScreen(WidgetTester tester) {
  final texts = tester
      .widgetList<RichText>(find.byType(RichText))
      .map((t) => t.text.toPlainText().trim())
      .where((t) => t.isNotEmpty);
  return texts
      .map((t) => t.replaceAll(_allowed, ''))
      .where((t) => RegExp('[A-Za-z]').hasMatch(t))
      .toSet()
      .toList();
}

void main() {
  testWidgets('every worker tab is free of English labels in Urdu', (tester) async {
    final app = await _urduWorker();
    expect(app.workerTasks, hasLength(2), reason: 'the faked jobs loaded');
    expect(app.attendance, hasLength(2));
    await _pump(tester, app, const WorkerShell());

    for (var tab = 0; tab < 5; tab++) {
      app.setWorkerTab(tab);
      await tester.pump();
      expect(_englishOnScreen(tester), isEmpty, reason: 'worker tab $tab');
    }
  });

  testWidgets('the shell is laid out right to left from the locale', (tester) async {
    final app = await _urduWorker();
    await _pump(tester, app, const WorkerShell());

    expect(Directionality.of(tester.element(find.text('آج کے کام'))), TextDirection.rtl);
    expect(find.text('Today'), findsNothing);
    expect(find.text('EN'), findsOneWidget, reason: 'the way back to English');
  });

  testWidgets('a job, its steps and its status are in Urdu', (tester) async {
    final app = await _urduWorker();
    await _pump(tester, app, WorkerTaskDetailScreen(task: app.workerTasks.first));

    expect(_englishOnScreen(tester), isEmpty);
    expect(find.text('دیا گیا'), findsOneWidget, reason: 'status label in Urdu');
    // Each step of the instruction has its own listen button.
    expect(find.byKey(const ValueKey('listen-step-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('listen-step-3')), findsOneWidget);
  });

  testWidgets('the same worker in English gets English, left to right', (tester) async {
    final app = await _urduWorker();
    app.lang = 'en';
    await _pump(tester, app, const WorkerShell());

    expect(find.text("Today's tasks"), findsOneWidget);
    expect(find.text('اردو'), findsOneWidget, reason: 'the switch offers Urdu');
    expect(Directionality.of(tester.element(find.text("Today's tasks"))), TextDirection.ltr);
  });

  test('the instruction is split into the steps a worker follows', () {
    expect(instructionSteps('Apply urea evenly. Wear gloves.\n\nPhotograph each section.'),
        ['Apply urea evenly.', 'Wear gloves.', 'Photograph each section.']);
    expect(instructionSteps('یوریا ڈالیں۔ دستانے پہنیں۔'), ['یوریا ڈالیں۔', 'دستانے پہنیں۔']);
    expect(instructionSteps('Mix 1.5 kg per tank'), ['Mix 1.5 kg per tank']);
  });

  test('a worker is in Urdu unless they chose English; others stay English', () {
    final w = AppState();
    expect(appLocale(role: 'worker', lang: 'ur'), const Locale('ur'));
    expect(appLocale(role: 'landowner', lang: 'ur'), const Locale('en'));
    expect(appLocale(role: 'manager', lang: 'ur'), const Locale('en'));
    expect(w.lang, 'en', reason: 'signed out, before anyone is known');

    // After sign-in (FR1.34): Urdu by default for a worker, their own choice
    // whenever they have made one, on any phone.
    expect(AppState.langFor(chosen: null, role: 'worker'), 'ur');
    expect(AppState.langFor(chosen: 'en', role: 'worker'), 'en');
    expect(AppState.langFor(chosen: null, role: 'manager'), 'en');
    expect(AuthUser.fromJson({'id': 'u', 'role': 'worker', 'lang': 'ur'}).lang, 'ur');
    expect(AuthUser.fromJson({'id': 'u', 'role': 'worker', 'lang': null}).lang, isNull);
    expect(AuthUser.fromJson({'id': 'u', 'role': 'worker', 'lang': 'fr'}).lang, isNull);
  });

  test('every task status has its own icon', () {
    final icons = TaskStatus.values.map(taskStatusIcon).toSet();
    expect(icons, hasLength(TaskStatus.values.length));
  });
}
