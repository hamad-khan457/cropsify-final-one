import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/app_state.dart';
import 'agent_inbox_screen.dart';
import 'crop_plan_screen.dart';
import 'health_map_screen.dart';
import 'managers_screen.dart';
import 'messages_screen.dart';
import 'moderation_notices_screen.dart';
import 'support/support_ticket_screen.dart';
import 'support/support_tickets_screen.dart';
import 'thread_screen.dart';
import 'weather_screen.dart';
import 'worker_wages_screen.dart';

/// Where tapping a notification goes: a tab of the role's shell, or a screen.
sealed class NotificationTarget {
  const NotificationTarget();
}

class TabTarget extends NotificationTarget {
  final int index;
  const TabTarget(this.index);
}

enum ScreenKind { messages, weather, healthMap, managers, support, moderation, agentInbox, wages }

class ScreenTarget extends NotificationTarget {
  final ScreenKind screen;
  const ScreenTarget(this.screen);
}

/// Stay where you are — the notification itself said everything.
class NoTarget extends NotificationTarget {
  const NoTarget();
}

/// The destination for a notification [type] in a [role]'s app.
///
/// Keyed on the server's type (`task_assigned`, `weather_alert`…), never on the
/// display tag: the tags are for reading, and matching on them is how every tap
/// once fell through to "go back". Pure, so it is tested on its own.
///
/// Tabs, per shell:
///   landowner  0 Home · 1 Land · 2 Tasks · 3 Managers · 4 Ledger (the advisor is a header button)
///   manager    0 Today · 1 Tasks · 2 Workers · 3 Ledger · 4 Field
///   worker     0 Today · 1 Tasks · 2 Attendance · 3 Wallet
NotificationTarget targetFor(String? type, String role) {
  final t = type ?? '';
  final manager = role == 'manager';
  final worker = role == 'worker';

  // A worker finishing a job (FR5.21) is news about the manager's task.
  if (t.startsWith('task_') || t == 'job_completed') return TabTarget(worker || manager ? 1 : 2);
  if (t.startsWith('expense_') || t == 'budget_threshold') {
    return worker ? const NoTarget() : TabTarget(manager ? 3 : 4);
  }
  return switch (t) {
    'message_received' => const ScreenTarget(ScreenKind.messages),
    'weather_alert' => const ScreenTarget(ScreenKind.weather),
    'satellite_anomaly' => const ScreenTarget(ScreenKind.healthMap),
    // The recovery agent's verdict on a patch someone marked fixed.
    'satellite_verified' => worker ? const NoTarget() : const ScreenTarget(ScreenKind.healthMap),
    'disease_detected' => TabTarget(manager ? 4 : 1),
    'manager_assigned' || 'manager_invited' || 'manager_unassigned' => TabTarget(manager ? 4 : 3),
    // Salary news: the manager's Ledger tab, where My pay sits.
    'salary_paid' || 'salary_changed' || 'salary_change_proposed' || 'salary_change_withdrawn' =>
      manager ? const TabTarget(3) : const NoTarget(),
    // The manager's answer to a salary change: the landowner's Managers tab.
    'salary_change_accepted' || 'salary_change_declined' =>
      worker || manager ? const NoTarget() : const TabTarget(3),
    // Paying a manager through Cropsify: the manager's My pay (Ledger tab), the
    // landowner's Managers tab, where the manager's Payments show it.
    'payout_collected' || 'payout_incoming' || 'payout_sent' || 'payout_issue' || 'payout_resolved' ||
    'payout_payment_failed' || 'payout_account_changed' =>
      worker ? const NoTarget() : const TabTarget(3),
    // Workers' wages: the worker's Wallet tab; the landowner and manager's requests.
    'wage_request' || 'wage_incoming' || 'wage_sent' || 'wage_issue' || 'wage_resolved' =>
      worker ? const TabTarget(3) : const ScreenTarget(ScreenKind.wages),
    'calendar_activity_due' || 'calendar_rescheduled' || 'plan_started' => TabTarget(manager ? 4 : 0),
    // A season waiting for its manager: the landowner's next step is to pick one.
    'plan_awaiting_manager' => const ScreenTarget(ScreenKind.managers),
    // A next-crop suggestion without its id: the Land tab, where the parcel is.
    'crop_suggestion' => worker ? const NoTarget() : const TabTarget(1),
    'daily_briefing' => const TabTarget(0),
    // The AI farm agent: an approval to give, or what it did, in its inbox.
    'agent_approval' || 'agent_action' => worker ? const NoTarget() : const ScreenTarget(ScreenKind.agentInbox),
    'support_reply' || 'support_resolved' => const ScreenTarget(ScreenKind.support),
    // A moderator's decision about the user's own content, where they can appeal.
    'moderation_warning' || 'moderation_hidden' || 'moderation_appeal_decided' =>
      const ScreenTarget(ScreenKind.moderation),
    // The banner on the home tab carries the announcement itself.
    'announcement' => const TabTarget(0),
    _ => const NoTarget(),
  };
}

/// Open what a notification is about, and mark it read.
///
/// Works from the notification list and from a tapped phone notification
/// (push_service.dart), which is why it takes a [NavigatorState] rather than
/// relying on the caller's place in the tree.
void openNotification(
  NavigatorState navigator, {
  required AppState app,
  String? id,
  String? type,
  String? entityId,
}) {
  if (id != null && id.isNotEmpty) app.markNotifRead(id);

  // A message opens its conversation, when the app knows it; otherwise the list.
  if (type == 'message_received' && entityId != null && entityId.isNotEmpty) {
    final thread = app.threads.where((t) => t.id == entityId).firstOrNull;
    if (thread != null) {
      navigator.push(MaterialPageRoute(builder: (_) => ThreadScreen(thread: thread)));
      return;
    }
  }

  // A next-crop suggestion (FR2.14) opens that suggestion, as it was made.
  if (type == 'crop_suggestion' && entityId != null && entityId.isNotEmpty && app.role == 'landowner') {
    navigator.push(MaterialPageRoute(builder: (_) => CropPlanScreen(recommendationId: entityId)));
    return;
  }

  // A reply from support opens that request; without an id, the list.
  if ((type == 'support_reply' || type == 'support_resolved') && entityId != null && entityId.isNotEmpty) {
    navigator.push(MaterialPageRoute(builder: (_) => SupportTicketScreen(ticketId: entityId)));
    return;
  }

  // The agent's news is about one parcel (its entity): that parcel's inbox.
  if ((type == 'agent_approval' || type == 'agent_action') && app.role != 'worker'
      && entityId != null && entityId.isNotEmpty) {
    navigator.push(MaterialPageRoute(builder: (_) => AgentInboxScreen(parcelId: entityId)));
    return;
  }

  // A wage request to approve opens that request.
  if (type == 'wage_request' && app.role == 'landowner' && entityId != null && entityId.isNotEmpty) {
    navigator.push(MaterialPageRoute(builder: (_) => WageRequestScreen(requestId: entityId)));
    return;
  }

  final target = targetFor(type, app.role);
  switch (target) {
    case TabTarget(:final index):
      switch (app.role) {
        case 'manager':
          app.setManagerTab(index);
        case 'worker':
          app.setWorkerTab(index);
        default:
          app.setLandownerTab(index);
      }
      navigator.popUntil((r) => r.isFirst);
    case ScreenTarget(:final screen):
      navigator.push(MaterialPageRoute(
        builder: (_) => switch (screen) {
          ScreenKind.messages => const MessagesScreen(),
          ScreenKind.weather => const WeatherScreen(),
          ScreenKind.healthMap => const HealthMapScreen(),
          ScreenKind.managers => const ManagersScreen(),
          ScreenKind.support => const SupportTicketsScreen(),
          ScreenKind.moderation => const ModerationNoticesScreen(),
          ScreenKind.agentInbox => const AgentInboxScreen(),
          ScreenKind.wages => const WageRequestsScreen(),
        },
      ));
    case NoTarget():
      break;
  }
}

/// The notification list's tap: the same routing, from a widget's context.
void openNotificationFrom(BuildContext context, {String? id, String? type, String? entityId}) {
  openNotification(Navigator.of(context),
      app: context.read<AppState>(), id: id, type: type, entityId: entityId);
}
