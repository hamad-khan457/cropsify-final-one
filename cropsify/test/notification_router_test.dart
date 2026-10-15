import 'package:cropsify/screens/notification_router.dart';
import 'package:flutter_test/flutter_test.dart';

/// Where a tapped notification goes, per role. The taps once matched on display
/// tags ('WEATHER') against title-case keys ('Weather') and every one fell
/// through to "go back" — so the mapping is keyed on the server's type and
/// pinned down here.
void main() {
  int? tab(NotificationTarget t) => t is TabTarget ? t.index : null;
  ScreenKind? screen(NotificationTarget t) => t is ScreenTarget ? t.screen : null;

  group('landowner (Home · Land · Tasks · Ledger · Advisor)', () {
    test('tasks open the Tasks tab, money opens the Ledger', () {
      expect(tab(targetFor('task_submitted', 'landowner')), 2);
      expect(tab(targetFor('task_escalated', 'landowner')), 2);
      expect(tab(targetFor('expense_submitted', 'landowner')), 3);
      expect(tab(targetFor('budget_threshold', 'landowner')), 3);
    });

    test('alerts open their own screen', () {
      expect(screen(targetFor('weather_alert', 'landowner')), ScreenKind.weather);
      expect(screen(targetFor('satellite_anomaly', 'landowner')), ScreenKind.healthMap);
      expect(screen(targetFor('message_received', 'landowner')), ScreenKind.messages);
      expect(screen(targetFor('manager_assigned', 'landowner')), ScreenKind.managers);
    });

    test('the briefing opens Home', () {
      expect(tab(targetFor('daily_briefing', 'landowner')), 0);
    });
  });

  group('manager (Today · Tasks · Workers · Ledger · Field)', () {
    test('tasks and money', () {
      expect(tab(targetFor('task_assigned', 'manager')), 1);
      expect(tab(targetFor('expense_approved', 'manager')), 3);
    });

    test('being given a parcel opens the Field tab, not the landowner screen', () {
      expect(tab(targetFor('manager_assigned', 'manager')), 4);
    });
  });

  group('worker (Today · Tasks · Attendance · Wallet)', () {
    test('tasks open Tasks; expenses have nowhere to go', () {
      expect(tab(targetFor('task_assigned', 'worker')), 1);
      expect(targetFor('expense_approved', 'worker'), isA<NoTarget>());
    });
  });

  test('a reply from support opens the requests, for every role', () {
    for (final role in ['landowner', 'manager', 'worker']) {
      expect(screen(targetFor('support_reply', role)), ScreenKind.support);
      expect(screen(targetFor('support_resolved', role)), ScreenKind.support);
    }
  });

  test('an unknown or missing type stays on the list', () {
    expect(targetFor('security_alert', 'landowner'), isA<NoTarget>());
    expect(targetFor(null, 'landowner'), isA<NoTarget>());
    // A display tag is not a type.
    expect(targetFor('WEATHER', 'landowner'), isA<NoTarget>());
  });
}
