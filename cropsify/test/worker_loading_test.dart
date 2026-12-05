import 'dart:async';

import 'package:cropsify/data/models/auth_user.dart';
import 'package:cropsify/data/models/task_model.dart';
import 'package:cropsify/data/models/worker_model.dart';
import 'package:cropsify/data/repositories/task_repository.dart';
import 'package:cropsify/data/repositories/worker_repository.dart';
import 'package:cropsify/l10n/l10n.dart';
import 'package:cropsify/screens/tabs/worker_tasks_tab.dart';
import 'package:cropsify/state/app_state.dart';
import 'package:cropsify/theme.dart';
import 'package:cropsify/widgets/worker_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

/// Jobs that arrive only when the test says so.
class _SlowTasks extends TaskRepository {
  final gate = Completer<List<WorkerJobModel>>();
  @override
  Future<List<WorkerJobModel>> mySubtasks() => gate.future;
}

/// A roster call that fails, as on a dead connection.
class _FailingWorkers extends WorkerRepository {
  @override
  Future<List<WorkerModel>> list({String? parcelId, String? date}) async => throw Exception('no signal');
}

void main() {
  testWidgets('placeholders show while jobs load, and go when the load ends — even when it fails',
      (tester) async {
    final tasks = _SlowTasks();
    final app = AppState(tasks: tasks, workers: _FailingWorkers())
      ..role = 'worker'
      ..lang = 'en'
      ..user = const AuthUser(id: 'u1', fullName: 'Abdul', email: 'w@example.test', role: 'worker');
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: app,
      child: MaterialApp(
        theme: buildAppTheme(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(body: WorkerTasksTab()),
      ),
    ));

    final load = app.loadMyWork().catchError((_) {});
    await tester.pump();
    expect(app.workLoading, isTrue);
    expect(find.byType(WSkeletonCard), findsWidgets);

    tasks.gate.complete(const []);
    await load;
    await tester.pump();
    expect(app.workLoading, isFalse);
    expect(find.byType(WSkeletonCard), findsNothing);
    // Loaded and truly empty: now it may say so.
    expect(find.textContaining('No jobs given to you yet'), findsOneWidget);
  });
}
