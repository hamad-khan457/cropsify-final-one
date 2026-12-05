import 'package:cropsify/manager_theme.dart';
import 'package:cropsify/models.dart';
import 'package:cropsify/screens/tabs/tasks_tab.dart';
import 'package:cropsify/screens/task_review_screen.dart';
import 'package:cropsify/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

/// The landowner's Tasks tab and task review fit a small phone, at normal and
/// large text, without overflowing.
void main() {
  Future<void> pump(WidgetTester tester, Widget home, double scale) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ChangeNotifierProvider(
      create: (_) => AppState(),
      child: MaterialApp(
        theme: buildManagerTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: home,
      ),
    ));
    await tester.pump();
  }

  for (final scale in [1.0, 1.3]) {
    testWidgets('tasks tab fits at text x$scale', (tester) async {
      await pump(tester, const Scaffold(body: TasksTab()), scale);
      expect(find.text('Tasks'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('every sample task opens a review screen that fits at text x$scale', (tester) async {
      for (final task in AppState().tasks) {
        await pump(tester, TaskReviewScreen(task: task), scale);
        expect(find.byType(TaskReviewScreen), findsOneWidget);
        expect(tester.takeException(), isNull, reason: task.title);
      }
    });
  }

  testWidgets('a task waiting for review offers approve and redo', (tester) async {
    final waiting = AppState().tasks.where((t) => t.status == TaskStatus.pendingReview).firstOrNull;
    if (waiting == null) return;
    await pump(tester, TaskReviewScreen(task: waiting), 1.0);
    expect(find.text('Approve task'), findsOneWidget);
    expect(find.text('Needs redo'), findsOneWidget);
    await tester.tap(find.text('Needs redo'));
    await tester.pump();
    // The box opens at the end of the page.
    await tester.scrollUntilVisible(find.text('What needs redoing (required)'), 300,
        scrollable: find.byType(Scrollable).first);
    expect(find.text('What needs redoing (required)'), findsOneWidget);
    expect(find.text('Send back'), findsOneWidget);
  });
}
