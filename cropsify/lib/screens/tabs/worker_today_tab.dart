import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../models.dart';
import '../../data/api/app_exception.dart';
import '../../l10n/l10n.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/announcement_banner.dart';
import '../../widgets/common.dart';
import '../worker_task_detail_screen.dart';

class WorkerTodayTab extends StatelessWidget {
  final VoidCallback? onViewAllTasks;
  const WorkerTodayTab({super.key, this.onViewAllTasks});

  /// What the listen button reads on this tab: attendance, then today's jobs.
  static String spokenSummary(AppLocalizations l, AppState app) {
    if (app.isAuthenticated && app.myWorkerRecord == null && app.myWorkerId == null) {
      return l.todayNoManagerHasAdded;
    }
    final open = app.workerTasks.where((t) => t.status != TaskStatus.approved).toList();
    return l.sentences([
      app.workerCheckedIn ? l.todayCheckedIn : l.todayYouAreCheckedOut,
      l.speakTodayJobs(open.length),
      ...open.take(3).map((t) => l.pick(en: t.titleEn, ur: t.titleUr)),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final l = AppLocalizations.of(context);
    final rtl = app.lang == 'ur';
    final inShift = app.workerCheckedIn;
    // Everything not yet signed off by the landowner.
    final today = app.workerTasks
        .where((t) => t.status != TaskStatus.approved)
        .take(3)
        .toList();

    // The mock keeps the same px size in both scripts, only swapping the face.
    TextStyle display(double size) => rtl
        ? AppText.urdu(size: size, height: 2.1)
        : AppText.serif(size: size, height: 1.2);
    TextStyle body(double size, {Color color = AppColors.muted}) => rtl
        ? AppText.urdu(size: size, color: color, height: 2)
        : AppText.sans(size: size, color: color, weight: FontWeight.w400);

    final signedIn = app.isAuthenticated;
    final record = app.myWorkerRecord;
    final name = app.workerFirstName;
    final gps = _gpsLine(app, l);
    final checkedOutAt = app.workerCheckedOutAt;

    return RefreshIndicator(
      color: AppColors.forest,
      onRefresh: () async {
        try {
          await context.read<AppState>().loadMyWork();
        } on AppException catch (e) {
          if (context.mounted) {
            showToast(context,
                e.isNetwork ? l.todayNoConnection : e.message);
          }
        }
      },
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(22, 20, 22, 26),
        children: [
          const AnnouncementBanner(),
          Text(name.isEmpty ? l.todayGreetingPlain : l.todayGreeting(name), style: display(30)),
          const SizedBox(height: 6),
          Text(app.workerRoleLine(urdu: rtl), style: body(11)),
          // Signed in but on nobody's roster: there is nothing to check in to,
          // and the one thing that fixes it is the manager registering them.
          if (signedIn && record == null && app.myWorkerId == null) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                  border: Border.all(color: AppColors.brass), borderRadius: context.corners.br),
              child: Text(
                l.todayNoManagerHasAdded,
                style: body(11.5, color: AppColors.body),
              ),
            ),
          ],
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(color: AppColors.forest, borderRadius: context.corners.br),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l.todayGpsAttendance,
                    style: rtl
                        ? AppText.urdu(size: 10, color: AppColors.brass, height: 1.4)
                        : AppText.kicker(
                            color: AppColors.brass, size: 9, letterSpacing: .18)),
                const SizedBox(height: 10),
                Text(
                  inShift
                      ? l.todayCheckedIn
                      : l.todayYouAreCheckedOut,
                  style: rtl
                      ? AppText.urdu(
                          size: 24, color: AppColors.cream, height: 2.1)
                      : AppText.serif(
                          size: 24, color: AppColors.cream, height: 1.2),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                          shape: BoxShape.circle, color: gps.dot),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(gps.text,
                          style: body(11, color: const Color(0xFFC7CFC3))),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                if (inShift)
                  Text('${l.todaySince}: ${app.workerSince}',
                      style: body(10.5, color: const Color(0xFF8F9C90)))
                else if (checkedOutAt != null && app.workerSince != '—')
                  Text(
                      l.todayInOut(app.workerSince, checkedOutAt),
                      style: body(10.5, color: const Color(0xFF8F9C90))),
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: Material(
                    color: inShift ? AppColors.clay : AppColors.forest,
                    borderRadius: context.corners.br,
                    child: InkWell(
                      borderRadius: context.corners.br,
                      onTap: () async {
                        final app = context.read<AppState>();
                        try {
                          final outcome = await app.toggleCheckIn();
                          if (!context.mounted) return;
                          showToast(context, _checkInMessage(outcome, l));
                        } on AppException catch (e) {
                          if (context.mounted) showToast(context, e.message);
                        }
                      },
                      child: Center(
                        child: Text(
                          inShift
                              ? l.todayCheckOut
                              : l.todayCheckIn,
                          style: rtl
                              ? AppText.urdu(
                                  size: 11,
                                  color: AppColors.cream,
                                  height: 1.4)
                              : AppText.sans(
                                  size: 11,
                                  color: AppColors.cream,
                                  weight: FontWeight.w600,
                                  letterSpacing: 11 * .14),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 28),
          Container(
            padding: const EdgeInsets.only(bottom: 12),
            decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(color: AppColors.ink))),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                    child: Text(l.todayTodaysTasks, style: display(22))),
                InkWell(
                  onTap: onViewAllTasks,
                  child: Text(
                    l.todayViewAll,
                    style: rtl
                        ? AppText.urdu(
                            size: 9, color: AppColors.brass, height: 1.4)
                        : AppText.kicker(
                            color: AppColors.brass,
                            size: 9,
                            letterSpacing: .14),
                  ),
                ),
              ],
            ),
          ),
          if (today.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Text(
                  l.todayNoJobsGivenYet,
                  style: body(12)),
            ),
          ...today.map((t) => InkWell(
                onTap: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => WorkerTaskDetailScreen(task: t))),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(vertical: 16, horizontal: 2),
                  decoration: const BoxDecoration(
                      border:
                          Border(bottom: BorderSide(color: AppColors.line))),
                  child: Row(
                    children: [
                      Container(
                        width: 9,
                        height: 9,
                        decoration: BoxDecoration(
                            shape: BoxShape.circle, color: t.priority.color),
                      ),
                      const SizedBox(width: 12),
                      Icon(taskTypeIcon('${t.titleEn} ${t.titleUr}'),
                          size: 19, color: AppColors.brassDeep),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(rtl ? t.titleUr : t.titleEn,
                                style: display(18)),
                            const SizedBox(height: 3),
                            Row(
                              children: [
                                Icon(taskStatusIcon(t.status), size: 12, color: t.status.color),
                                const SizedBox(width: 5),
                                Flexible(
                                  child: Text(
                                      '${rtl ? t.parcelUr : t.parcelEn} · ${taskStatusLabel(l, t.status)}',
                                      style: body(10, color: AppColors.faint)),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 14),
                      const Icon(Icons.chevron_right,
                          size: 14, color: Color(0xFFC3CBC4)),
                    ],
                  ),
                ),
              )),
          const SizedBox(height: 22),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
            decoration:
                BoxDecoration(color: const Color(0xFFEFEADF), borderRadius: context.corners.br),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(l.todayEarnedMonth,
                          style: rtl
                              ? AppText.urdu(
                                  size: 9,
                                  color: AppColors.label,
                                  height: 1.4)
                              : AppText.kicker(
                                  color: AppColors.label,
                                  size: 9,
                                  letterSpacing: .14)),
                      const SizedBox(height: 4),
                      Text(
                          '${app.workerDaysWorked} ${l.todayDaysWorked}',
                          style: body(10.5)),
                    ],
                  ),
                ),
                Text(money(app.workerEarnedThisMonth),
                    style: AppText.serif(size: 26, color: AppColors.forest)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Where today's check-in put the worker, from the server's verdict — never
  /// the demo's fixed "On-site · Chak 12 North".
  static ({String text, Color dot}) _gpsLine(AppState app, AppLocalizations l) {
    const green = Color(0xFF7FB08C);
    const amber = Color(0xFFD9B26A);
    const grey = Color(0xFF8F9C90);
    if (!app.workerCheckedIn) {
      return (text: l.todayNotCheckedIn, dot: grey);
    }
    if (!app.isAuthenticated) {
      return (
        text: l.todayOnSiteSample,
        dot: green
      );
    }
    if (app.workerCheckInQueued) {
      return (
        text: l.todaySavedPhoneSentWhen,
        dot: amber,
      );
    }
    final parcel = app.myWorkerRecord?.parcelName;
    final at = parcel == null ? '' : ' · $parcel';
    return switch (app.myWorkerRecord?.todayWithinGeofence) {
      true => (text: '${l.todayOnSite}$at', dot: green),
      false => (
          text:
              '${l.todayOutsideFarmBoundaryManager}$at',
          dot: amber,
        ),
      // Not "failed": the parcel has no boundary drawn, or there was no GPS fix.
      _ => (
          text:
              '${l.todayLocationNotVerified}$at',
          dot: grey
        ),
    };
  }
}

/// What to tell the worker after a check-in tap.
///
/// Outside the boundary is deliberately *not* phrased as a failure: the record
/// exists and their pay depends on it. What they need to know is that their
/// manager will see the mismatch, so they can explain it now rather than argue
/// about it at the end of the month.
String _checkInMessage(CheckInOutcome outcome, AppLocalizations l) => switch (outcome) {
      CheckInOutcome.verified => l.todayCheckedInVerified,
      CheckInOutcome.outsideBoundary => l.todayCheckedInOutside,
      CheckInOutcome.unverified => l.todayCheckedInNoGps,
      CheckInOutcome.queuedIn => l.todayQueuedIn,
      CheckInOutcome.queuedOut => l.todayQueuedOut,
      CheckInOutcome.checkedOut => l.todayCheckedOutToast,
      CheckInOutcome.sample => l.todayCheckedIn,
      CheckInOutcome.notRegistered => l.todayNotRegistered,
    };
