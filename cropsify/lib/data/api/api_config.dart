/// Where the backend lives, and every endpoint the app talks to.
///
/// The host is chosen at build time so the same binary works on an emulator and
/// on a real handset:
///
///   flutter run                                   -> Android emulator (10.0.2.2)
///   flutter run --dart-define=BACKEND_HOST=192.168.1.20
///
/// The backend's CORS allows 192.168.*, 10.* and 172.16-31.* LAN ranges, so a
/// phone on the same Wi-Fi needs no server-side change.
library;

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb, TargetPlatform;

class ApiConfig {
  ApiConfig._();

  /// Supplied with --dart-define=BACKEND_HOST=<ip>. Empty when not provided.
  static const String _buildTimeHost = String.fromEnvironment('BACKEND_HOST');

  static const int port = 5000;

  /// This build's version, sent with support requests so the team knows which
  /// app the problem is in. Keep in step with `version:` in pubspec.yaml.
  static const String appVersion = '1.0.0+1';

  /// 10.0.2.2 is how the Android emulator reaches the host machine's loopback.
  /// iOS simulators share the host's network stack, so localhost is correct there.
  static String get _host {
    if (_buildTimeHost.isNotEmpty) return _buildTimeHost;
    // dart:io is unavailable on web, so platform detection goes through
    // foundation rather than Platform.isAndroid.
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      return '10.0.2.2';
    }
    return 'localhost';
  }

  static String get base => 'http://$_host:$port/api/v1';

  // ── Auth ────────────────────────────────────────────────────────────────────
  static String get register          => '$base/auth/register';
  static String get verifyOtp         => '$base/auth/verify-otp';
  static String get resendOtp         => '$base/auth/resend-otp';
  static String get login             => '$base/auth/login';
  static String get refresh           => '$base/auth/refresh';
  static String get logout            => '$base/auth/logout';
  // Security & devices
  static String get sessions                => '$base/auth/sessions';
  static String session(String id)          => '$base/auth/sessions/$id';
  static String get sessionsLogoutOthers    => '$base/auth/sessions/logout-others';
  static String get sessionLocation         => '$base/auth/sessions/current/location';
  static String get forgotPassword    => '$base/auth/forgot-password';
  static String get forgotPasswordMe  => '$base/auth/forgot-password/me';
  static String get forgotPasswordOtp => '$base/auth/forgot-password-otp';
  static String get resetPassword     => '$base/auth/reset-password';
  static String get resetPasswordOtp  => '$base/auth/reset-password-otp';

  // ── Users ───────────────────────────────────────────────────────────────────
  static String get me              => '$base/users/me';
  static String get changePassword  => '$base/users/me/password';
  static String get mePhoto         => '$base/users/me/photo';
  static String get meEmail         => '$base/users/me/email';
  static String get meEmailVerify   => '$base/users/me/email/verify';
  static String get notifications   => '$base/users/me/notifications';

  // ── Parcels ─────────────────────────────────────────────────────────────────
  static String get parcels               => '$base/parcels';
  static String parcel(String id)         => '$base/parcels/$id';
  static String parcelHistory(String id)  => '$base/parcels/$id/history';

  // ── Places (the parcel map's search) ────────────────────────────────────────
  static String get placesSearch          => '$base/places/search';
  // Billing & plan
  static String get billing               => '$base/billing';
  static String get billingCheckout       => '$base/billing/checkout';
  static String get billingRefresh        => '$base/billing/refresh';
  static String get support               => '$base/support';
  static String get supportTickets        => '$base/support/tickets';
  static String supportTicket(String id)  => '$base/support/tickets/$id';
  static String supportReply(String id)   => '$base/support/tickets/$id/messages';
  static String supportRating(String id)  => '$base/support/tickets/$id/rating';
  static String get placesReverse         => '$base/places/reverse';

  // ── Scan ────────────────────────────────────────────────────────────────────
  static String get scanPredict => '$base/scan/predict';
  static String get scanHistory => '$base/scan/history';
  static String get scanInsights => '$base/scan/insights';
  static String get scanPrevention => '$base/scan/prevention';
  static String scanById(String id) => '$base/scan/$id';
  static String scanTreatments(String scanId) => '$base/scan/$scanId/treatments';
  static String scanFollowUp(String treatmentId) => '$base/scan/treatments/$treatmentId/follow-up';

  // ── Crop recommendations (landowners) ───────────────────────────────────────
  static String get recommendations                => '$base/recommendations';
  static String recommendationAccept(String id)    => '$base/recommendations/$id/accept';
  static String recommendation(String id)          => '$base/recommendations/$id';

  // ── Tasks ───────────────────────────────────────────────────────────────────
  static String get tasks                   => '$base/tasks';
  static String task(String id)             => '$base/tasks/$id';
  static String taskStatus(String id)       => '$base/tasks/$id/status';
  static String taskSubmit(String id)       => '$base/tasks/$id/submit';
  static String taskApprove(String id)      => '$base/tasks/$id/approve';
  static String taskReject(String id)       => '$base/tasks/$id/reject';
  static String taskSubtasks(String id)     => '$base/tasks/$id/subtasks';
  static String taskComments(String id)     => '$base/tasks/$id/comments';
  static String get taskTemplates           => '$base/tasks/templates';
  static String taskTemplate(String id)     => '$base/tasks/templates/$id';
  static String taskAttachments(String id)  => '$base/tasks/$id/attachments';
  static String taskAttachment(String id, String attachmentId) =>
      '$base/tasks/$id/attachments/$attachmentId';
  static String subtask(String id)          => '$base/tasks/subtasks/$id';
  static String subtaskSteps(String id)     => '$base/tasks/subtasks/$id/steps';
  static String subtaskProof(String id)     => '$base/tasks/subtasks/$id/proof';
  static String get mySubtasks              => '$base/tasks/subtasks/mine';
  static String get taskReports             => '$base/tasks/reports';

  // ── Managers ────────────────────────────────────────────────────────────────
  static String get managerSearch                 => '$base/managers/search';
  static String get managerAssignments            => '$base/managers/assignments';
  static String managerAssignment(String id)      => '$base/managers/assignments/$id';
  static String get managerInvitations            => '$base/managers/invitations';
  static String managerInvitation(String id)      => '$base/managers/invitations/$id';
  static String get managerMyParcels              => '$base/managers/me/parcels';
  static String get managerMyProfile              => '$base/managers/me/profile';
  static String managerProfile(String id)         => '$base/managers/$id';
  static String managerPerformance(String id)     => '$base/managers/$id/performance';
  static String managerRatings(String id)         => '$base/managers/$id/ratings';
  // Salary (one assignment = one manager on one parcel)
  static String managerPay(String assignmentId)        => '$base/managers/assignments/$assignmentId/pay';
  static String managerSalary(String assignmentId)     => '$base/managers/assignments/$assignmentId/salary';
  static String managerSalaryProposal(String assignmentId) =>
      '$base/managers/assignments/$assignmentId/salary-proposal';
  static String managerPayments(String assignmentId)   => '$base/managers/assignments/$assignmentId/payments';
  static String managerPaymentVoid(String assignmentId, String paymentId) =>
      '$base/managers/assignments/$assignmentId/payments/$paymentId/void';
  static String managerSettle(String assignmentId)     => '$base/managers/assignments/$assignmentId/settle';
  static String get managerMyPay                       => '$base/managers/me/pay';
  static String get managerSalarySuggestion            => '$base/managers/salary-suggestion';
  // Paying a manager through Cropsify
  static String get payoutAccount                      => '$base/payouts/account';
  static String payoutCheckout(String assignmentId)    => '$base/payouts/assignments/$assignmentId/checkout';
  static String payoutTransferRefresh(String id)       => '$base/payouts/transfers/$id/refresh';
  static String payoutTransferCancel(String id)        => '$base/payouts/transfers/$id/cancel';
  static String payoutTransferReceived(String id)      => '$base/payouts/transfers/$id/received';
  static String payoutTransferNotReceived(String id)   => '$base/payouts/transfers/$id/not-received';
  static String get payoutAccountVerify                => '$base/payouts/account/verify';
  // Paying workers through Cropsify (wage requests)
  static String get wagePreview                        => '$base/wages/preview';
  static String get wageRequests                       => '$base/wages/requests';
  static String wageRequest(String id)                 => '$base/wages/requests/$id';
  static String wageApprove(String id)                 => '$base/wages/requests/$id/approve';
  static String wageReject(String id)                  => '$base/wages/requests/$id/reject';
  static String wageWithdraw(String id)                => '$base/wages/requests/$id/withdraw';
  static String wageRefresh(String id)                 => '$base/wages/requests/$id/refresh';
  static String wageCancelCheckout(String id)          => '$base/wages/requests/$id/cancel-checkout';
  static String wageCashPaid(String lineId)            => '$base/wages/lines/$lineId/cash-paid';
  static String workerOwed(String workerId)            => '$base/wages/workers/$workerId/owed';
  static String workerPay(String workerId)             => '$base/wages/workers/$workerId/pay';
  static String get wagesMine                          => '$base/wages/mine';
  static String wageReceived(String lineId)            => '$base/wages/lines/$lineId/received';
  static String wageNotReceived(String lineId)         => '$base/wages/lines/$lineId/not-received';

  // ── Attachments (task proof, expense receipts) ──────────────────────────────
  static String get attachments             => '$base/attachments';
  static String attachmentFile(String id)   => '$base/attachments/$id/file';

  // ── Finance: expenses, budgets, vendors ─────────────────────────────────────
  static String get expenses                 => '$base/finance/expenses';
  static String expense(String id)           => '$base/finance/expenses/$id';
  static String expenseApprove(String id)    => '$base/finance/expenses/$id/approve';
  static String expenseReject(String id)     => '$base/finance/expenses/$id/reject';
  static String get budgets                  => '$base/finance/budgets';
  static String budget(String id)            => '$base/finance/budgets/$id';
  static String get vendors                  => '$base/finance/vendors';
  static String vendor(String id)            => '$base/finance/vendors/$id';
  static String vendorExpenses(String id)    => '$base/finance/vendors/$id/expenses';
  static String get cropCycles               => '$base/finance/crop-cycles';
  static String cropCycleSales(String id)    => '$base/finance/crop-cycles/$id/sales';
  static String harvestSale(String id)       => '$base/finance/sales/$id';
  static String get financeSummary           => '$base/finance/summary';
  static String get financeExport            => '$base/finance/export';
  static String get financeExportEmail       => '$base/finance/export/email';

  // ── Workers, attendance, wages ──────────────────────────────────────────────
  static String get workers                  => '$base/workers';
  static String worker(String id)            => '$base/workers/$id';
  static String get workerCheckIn            => '$base/workers/attendance/check-in';
  static String get workerCheckOut           => '$base/workers/attendance/check-out';
  static String get attendance               => '$base/workers/attendance';
  static String attendanceRecord(String id)  => '$base/workers/attendance/$id';
  static String workerAttendance(String id)  => '$base/workers/$id/attendance';
  static String workerWages(String id)       => '$base/workers/$id/wages';
  static String workerRatings(String id)     => '$base/workers/$id/ratings';
  static String workerPerformance(String id) => '$base/workers/$id/performance';
  static String get workerDirectory          => '$base/workers/directory';
  static String get workerMyProfile          => '$base/workers/me/profile';

  // ── Messages ────────────────────────────────────────────────────────────────
  static String get threads                  => '$base/messages/threads';
  static String thread(String id)            => '$base/messages/threads/$id';
  static String threadRead(String id)        => '$base/messages/threads/$id/read';
  static String get messagesUnread           => '$base/messages/unread-count';
  static String get messageContacts          => '$base/messages/contacts';
  /// The live socket new messages arrive on (ws://, or wss:// behind https).
  static String get realtime => '${base.replaceFirst(RegExp('^http'), 'ws')}/realtime';

  // ── Weather ─────────────────────────────────────────────────────────────────
  static String get weatherParcels           => '$base/weather/parcels';
  static String parcelWeather(String id)     => '$base/weather/parcels/$id';
  static String sprayWindows(String id)      => '$base/weather/parcels/$id/spray-windows';
  static String weatherHistory(String id)    => '$base/weather/parcels/$id/history';
  static String weatherAdvisory(String id)   => '$base/weather/parcels/$id/advisory';
  /// M1 FE-9: the seven-day irrigation plan, and putting its watering on the calendar.
  static String weatherIrrigation(String id) => '$base/weather/parcels/$id/irrigation';
  static String weatherIrrigationSchedule(String id) =>
      '$base/weather/parcels/$id/irrigation/schedule';
  static String get weatherAlerts            => '$base/weather/alerts';
  static String weatherAck(String id)        => '$base/weather/alerts/$id/acknowledge';

  // ── Market prices (FR2.10) ─────────────────────────────────────────────────
  static String get prices                   => '$base/prices';

  // AI assistant (SRS M9): conversations; a message's answer streams as SSE
  static String get assistantSessions              => '$base/assistant/sessions';
  static String assistantMessages(String id)       => '$base/assistant/sessions/$id/messages';
  static String priceHistory(String cropId)  => '$base/prices/$cropId/history';
  static String priceMarkets(String cropId)  => '$base/prices/$cropId/markets';

  // ── Satellite monitoring (read-only: imagery is fetched by the agent) ───────
  static String satelliteHealth(String id)   => '$base/satellite/parcels/$id';
  static String satelliteHistory(String id)  => '$base/satellite/parcels/$id/history';
  static String satelliteZone(String id)     => '$base/satellite/zones/$id';

  // ── Seasonal plans & crop calendar ──────────────────────────────────────────
  static String get plans                    => '$base/plans';
  static String plan(String id)              => '$base/plans/$id';
  static String get cropCalendar             => '$base/plans/calendar';
  static String planActivity(String id)      => '$base/plans/activities/$id';
  static String planActivityStatus(String id) => '$base/plans/activities/$id/status';
  static String planActivityTask(String id)  => '$base/plans/activities/$id/task';
  static String planComplete(String id)      => '$base/plans/$id/complete';
  static String planAbandon(String id)       => '$base/plans/$id/abandon';
  static String planReplan(String id)        => '$base/plans/$id/replan';

  // ── Notifications feed ──────────────────────────────────────────────────────
  static String get notificationFeed         => '$base/notifications';
  static String notificationRead(String id)  => '$base/notifications/$id/read';
  static String get notificationsReadAll     => '$base/notifications/read-all';
  static String get notificationsUnread      => '$base/notifications/unread-count';
  static String get notificationDevices      => '$base/notifications/devices';

  // ── The AI farm agent: its inbox, approvals and "Run agent now" ─────────────
  static String agentInbox({String? parcelId}) =>
      '$base/agents/inbox${parcelId == null ? '' : '?parcelId=$parcelId'}';
  static String agentApprove(String id)      => '$base/agents/actions/$id/approve';
  static String agentReject(String id)       => '$base/agents/actions/$id/reject';
  static String get agentRun                 => '$base/agents/run';

  // ── Dashboard, briefing and the risk log ────────────────────────────────────
  static String get dashboard                => '$base/dashboard';
  static String get briefing                 => '$base/dashboard/briefing';
  static String get briefings                => '$base/dashboard/briefings';
  static String get risks                    => '$base/risks';
  static String risk(String id)              => '$base/risks/$id';
  static String riskResolve(String id)       => '$base/risks/$id/resolve';

  // ── Moderation, announcements and app settings (admin panel M10) ────────────
  static String get moderationReports        => '$base/moderation/reports';
  static String get moderationMine           => '$base/moderation/mine';
  static String moderationAppeal(String id)  => '$base/moderation/reports/$id/appeal';
  static String get announcementsActive      => '$base/announcements/active';
  static String announcementDismiss(String id) => '$base/announcements/$id/dismiss';
  static String get clientSettings           => '$base/settings/client';
}
