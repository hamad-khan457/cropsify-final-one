import 'package:cropsify/l10n/l10n.dart';
import 'package:cropsify/screens/worker_shell.dart';
import 'package:cropsify/screens/worker_task_detail_screen.dart';
import 'package:cropsify/state/app_state.dart';
import 'package:cropsify/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

/// Every worker tab and the job page fit a small phone, in English and in
/// Urdu (whose Nastaliq lines are much taller), at normal and large text.
/// Signed out, so everything draws from the sample work and nothing reaches
/// a network.
void main() {
  Future<AppState> pump(WidgetTester tester, String lang, double scale, Widget Function(AppState) home) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final app = AppState()
      ..role = 'worker'
      ..lang = lang;
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: app,
      child: MaterialApp(
        theme: buildAppTheme(),
        locale: appLocale(role: app.role, lang: app.lang),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: home(app),
      ),
    ));
    await tester.pump();
    return app;
  }

  for (final lang in ['en', 'ur']) {
    for (final scale in [1.0, 1.3]) {
      testWidgets('every worker tab fits, $lang at text x$scale', (tester) async {
        final app = await pump(tester, lang, scale, (_) => const WorkerShell());
        for (var tab = 0; tab < 5; tab++) {
          app.setWorkerTab(tab);
          await tester.pump();
          expect(tester.takeException(), isNull, reason: 'tab $tab');
        }
      });

      testWidgets('a job fits, $lang at text x$scale', (tester) async {
        await pump(tester, lang, scale, (app) => WorkerTaskDetailScreen(task: app.workerTasks.first));
        expect(tester.takeException(), isNull);
      });
    }
  }
}
