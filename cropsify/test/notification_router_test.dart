import 'package:cropsify/screens/notification_router.dart';
import 'package:flutter_test/flutter_test.dart';

/// Where a tapped notification goes, per role. The taps once matched on display
/// tags ('WEATHER') against title-case keys ('Weather') and every one fell
/// through to "go back" — so the mapping is keyed on the server's type and
/// pinned down here.
void main() {
  int? tab(NotificationTarget t) => t is TabTarget ? t.index : null;
  ScreenKind? screen(NotificationTarget t) => t is ScreenTarget ? t.screen : null;

  group('landowner (Home · Land · Tasks · Managers · Ledger)', () {
    test('tasks open the Tasks tab, money opens the Ledger', () {
      expect(tab(targetFor('task_submitted', 'landowner')), 2);
      expect(tab(targetFor('task_escalated', 'landowner')), 2);
      expect(tab(targetFor('expense_submitted', 'landowner')), 4);
      expect(tab(targetFor('budget_threshold', 'landowner')), 4);
    });

    test('alerts open their own screen', () {
      expect(screen(targetFor('weather_alert', 'landowner')), ScreenKind.weather);
      expect(screen(targetFor('satellite_anomaly', 'landowner')), ScreenKind.healthMap);
      // The recovery agent's verdict opens the same map as the anomaly it checks.
      expect(screen(targetFor('satellite_verified', 'landowner')), ScreenKind.healthMap);
      expect(screen(targetFor('satellite_verified', 'manager')), ScreenKind.healthMap);
      expect(screen(targetFor('message_received', 'landowner')), ScreenKind.messages);
    });

    test('the briefing opens Home', () {
      expect(tab(targetFor('daily_briefing', 'landowner')), 0);
    });

    test('manager news opens the Managers tab', () {
      expect(tab(targetFor('manager_assigned', 'landowner')), 3);
      expect(tab(targetFor('salary_change_accepted', 'landowner')), 3);
      expect(tab(targetFor('salary_change_declined', 'landowner')), 3);
      expect(tab(targetFor('payout_sent', 'landowner')), 3);
      // Picking a manager for a season still opens the directory.
      expect(screen(targetFor('plan_awaiting_manager', 'landowner')), ScreenKind.managers);
    });
  });

  test('a salary offer opens the manager\'s Ledger, where My pay is', () {
    expect(tab(targetFor('salary_change_proposed', 'manager')), 3);
    expect(tab(targetFor('salary_change_withdrawn', 'manager')), 3);
    expect(targetFor('salary_change_accepted', 'manager'), isA<NoTarget>());
  });

  group('manager (Today · Tasks · Workers · Ledger · Field)', () {
    test('tasks and money', () {
      expect(tab(targetFor('task_assigned', 'manager')), 1);
      expect(tab(targetFor('expense_approved', 'manager')), 3);
    });

    test('a worker finishing a job opens the Tasks tab', () {
      expect(tab(targetFor('job_completed', 'manager')), 1);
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

  test('the AI farm agent opens its inbox; a worker has none', () {
    for (final type in ['agent_approval', 'agent_action']) {
      expect(screen(targetFor(type, 'landowner')), ScreenKind.agentInbox);
      expect(screen(targetFor(type, 'manager')), ScreenKind.agentInbox);
      expect(targetFor(type, 'worker'), isA<NoTarget>());
    }
  });

  test('workers\' wages open the requests; a worker\'s own pay opens their Wallet', () {
    for (final type in ['wage_request', 'wage_incoming', 'wage_sent', 'wage_issue', 'wage_resolved']) {
      expect(screen(targetFor(type, 'landowner')), ScreenKind.wages);
      expect(screen(targetFor(type, 'manager')), ScreenKind.wages);
      expect(tab(targetFor(type, 'worker')), 3);
    }
  });

  test('a reply from support opens the requests, for every role', () {
    for (final role in ['landowner', 'manager', 'worker']) {
      expect(screen(targetFor('support_reply', role)), ScreenKind.support);
      expect(screen(targetFor('support_resolved', role)), ScreenKind.support);
    }
  });

  test('a moderation decision opens the notices, where it can be appealed', () {
    for (final role in ['landowner', 'manager', 'worker']) {
      for (final type in ['moderation_warning', 'moderation_hidden', 'moderation_appeal_decided']) {
        expect(screen(targetFor(type, role)), ScreenKind.moderation);
      }
    }
  });

  test('an announcement opens Home, where its banner is', () {
    for (final role in ['landowner', 'manager', 'worker']) {
      expect(tab(targetFor('announcement', role)), 0);
    }
  });

  test('a next-crop suggestion goes to the landowner’s land, never to a worker (FR2.14)', () {
    expect(tab(targetFor('crop_suggestion', 'landowner')), 1);
    expect(targetFor('crop_suggestion', 'worker'), isA<NoTarget>());
  });

  test('an unknown or missing type stays on the list', () {
    expect(targetFor('security_alert', 'landowner'), isA<NoTarget>());
    expect(targetFor(null, 'landowner'), isA<NoTarget>());
    // A display tag is not a type.
    expect(targetFor('WEATHER', 'landowner'), isA<NoTarget>());
  });
}
