import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:cropsify/data/models/auth_user.dart';
import 'package:cropsify/data/models/manager_model.dart';
import 'package:cropsify/data/models/parcel_model.dart';
import 'package:cropsify/data/models/task_template_model.dart';
import 'package:cropsify/data/repositories/manager_repository.dart';
import 'package:cropsify/data/repositories/parcel_repository.dart';
import 'package:cropsify/data/repositories/task_repository.dart';
import 'package:cropsify/models.dart';
import 'package:cropsify/screens/new_task_screen.dart';
import 'package:cropsify/state/app_state.dart';
import 'package:cropsify/theme.dart';

/// M5 FE-6: a task form saved as a template, and a template filling the form.
class _FakeTasks extends TaskRepository {
  final saved = <Map<String, String?>>[];
  final deleted = <String>[];
  final rows = <TaskTemplate>[
    const TaskTemplate(
      id: 'tpl1',
      title: 'Aphid spray',
      instructions: 'Spray early morning, mask and gloves.',
      successCriteria: 'Every row covered, photo uploaded',
      priority: Priority.high,
    ),
  ];

  @override
  Future<List<TaskTemplate>> templates() async => List.of(rows);

  @override
  Future<TaskTemplate> saveTemplate({
    required String title,
    String? instructions,
    String? successCriteria,
    String priority = 'medium',
  }) async {
    saved.add({'title': title, 'instructions': instructions, 'successCriteria': successCriteria,
               'priority': priority});
    return TaskTemplate(id: 'tpl-new', title: title, instructions: instructions);
  }

  @override
  Future<void> deleteTemplate(String id) async => deleted.add(id);
}

class _FakeParcels extends ParcelRepository {
  @override
  Future<List<ParcelModel>> getMyParcels() async => [const ParcelModel(id: 'p1', name: 'East block')];
}

class _FakeManagers extends ManagerRepository {
  @override
  Future<List<ManagerModel>> assignmentsFor(String parcelId) async => const [];
}

Future<(AppState, _FakeTasks)> _pump(WidgetTester tester) async {
  tester.view.physicalSize = const Size(400, 2200);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final tasks = _FakeTasks();
  final app = AppState(tasks: tasks, parcels: _FakeParcels(), managers: _FakeManagers())
    ..role = 'landowner'
    ..user = const AuthUser(id: 'u1', fullName: 'Owner', email: 'o@x.test', role: 'landowner');
  await app.loadParcels();
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: app,
    child: MaterialApp(theme: buildAppTheme(), home: const NewTaskScreen()),
  ));
  await tester.pumpAndSettle();
  return (app, tasks);
}

void main() {
  test('a template reads the server row, priority included', () {
    final t = TaskTemplate.fromJson({
      'id': 'x', 'title': 'Irrigate', 'instructions': 'Two hours', 'success_criteria': null,
      'priority': 'low', 'owner_id': 'u1', 'created_at': '2026-11-29T05:00:00Z',
    });
    expect((t.title, t.instructions, t.successCriteria, t.priority),
        ('Irrigate', 'Two hours', null, Priority.low));
    expect(TaskTemplate.fromJson({'id': 'y', 'title': 'T', 'priority': 'odd'}).priority, Priority.medium);
  });

  testWidgets('using a template fills the form, and leaves parcel and person to choose', (tester) async {
    await _pump(tester);
    await tester.tap(find.text('Use a template'));
    await tester.pumpAndSettle();
    expect(find.text('Your task templates'), findsOneWidget);

    await tester.tap(find.text('Aphid spray'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Aphid spray'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Spray early morning, mask and gloves.'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Every row covered, photo uploaded'), findsOneWidget);
  });

  testWidgets('the form is saved as a template with its words and priority', (tester) async {
    final (app, tasks) = await _pump(tester);
    await tester.enterText(find.byType(TextField).first, 'Weekly motor check');
    await tester.tap(find.text('High'));
    await tester.tap(find.text('Save as template'));
    await tester.pumpAndSettle();
    expect(tasks.saved.single['title'], 'Weekly motor check');
    expect(tasks.saved.single['priority'], 'high');
    expect(app.taskTemplates!.first.title, 'Weekly motor check');
  });

  testWidgets('saving needs a title first', (tester) async {
    final (_, tasks) = await _pump(tester);
    await tester.tap(find.text('Save as template'));
    await tester.pumpAndSettle();
    expect(tasks.saved, isEmpty);
    expect(find.text('Enter a task title before saving it as a template'), findsOneWidget);
  });

  testWidgets('a template can be deleted from the list', (tester) async {
    final (app, tasks) = await _pump(tester);
    await tester.tap(find.text('Use a template'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Delete template'));
    await tester.pumpAndSettle();
    expect(tasks.deleted, ['tpl1']);
    expect(app.taskTemplates, isEmpty);
    expect(find.textContaining('No templates yet'), findsOneWidget);
  });
}
