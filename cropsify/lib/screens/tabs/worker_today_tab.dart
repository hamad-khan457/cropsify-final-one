import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../../models.dart';
import '../../data/api/app_exception.dart';
import '../../l10n/l10n.dart';
import '../../state/app_state.dart';
import '../../manager_theme.dart';
import '../../widgets/announcement_banner.dart';
import '../../widgets/common.dart';
import '../../widgets/manager_ui.dart';
import '../../widgets/worker_ui.dart';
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
    final today = app.workerTasks.where((t) => t.status != TaskStatus.approved).take(3).toList();

    final signedIn = app.isAuthenticated;
    final record = app.myWorkerRecord;
    final name = app.workerFirstName;
    final gps = _gpsLine(app, l);
    final checkedOutAt = app.workerCheckedOutAt;
    final greeting = name.isEmpty ? l.todayGreetingPlain : l.todayGreeting(name);
    final state = inShift ? l.todayCheckedIn : l.todayYouAreCheckedOut;
    final action = inShift ? l.todayCheckOut : l.todayCheckIn;

    return RefreshIndicator(
      color: MColors.forest,
      onRefresh: () async {
        try {
          await context.read<AppState>().loadMyWork();
        } on AppException catch (e) {
          if (context.mounted) showToast(context, e.isNetwork ? l.todayNoConnection : e.message);
        }
      },
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: mTabPadding(context),
        children: [
          const AnnouncementBanner(),
          WPageTitle(
            title: greeting,
            subtitle: app.workerRoleLine(urdu: rtl),
            spoken: () => WorkerTodayTab.spokenSummary(l, app),
          ),
          // Signed in but on nobody's roster: there is nothing to check in to,
          // and the one thing that fixes it is the manager registering them.
          if (signedIn && record == null && app.myWorkerId == null) ...[
            const SizedBox(height: 14),
            MBanner(l.todayNoManagerHasAdded, kind: MBannerKind.warning, icon: Icons.person_search_outlined),
          ],
          mGap,
          // GPS attendance: the dark green card, with a white button that is
          // always plainly visible on it.
          MCard(
            color: MColors.hero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Flexible(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(color: const Color(0x24FFFFFF), borderRadius: MShape.r(999)),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(Icons.my_location_rounded, size: 15, color: Colors.white),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(l.todayGpsAttendance,
                              style: wStyle(l.todayGpsAttendance, MText.pill(color: Colors.white)).copyWith(height: 1.5)),
                        ),
                      ]),
                    ),
                  ),
                  const SizedBox(width: 8),
                  const _LiveClock(),
                ]),
                const SizedBox(height: 12),
                Text(state, style: wStyle(state, MText.pageTitle(color: Colors.white).copyWith(fontSize: 22))),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(shape: BoxShape.circle, color: gps.dot),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(gps.text,
                          style: wStyle(gps.text, MText.body(color: MColors.heroText).copyWith(fontSize: 14))),
                    ),
                  ],
                ),
                if (inShift) ...[
                  const SizedBox(height: 4),
                  Text('${l.todaySince}: ${app.workerSince}',
                      style: wStyle(l.todaySince, MText.secondary(color: MColors.heroText))),
                ] else if (checkedOutAt != null && app.workerSince != '—') ...[
                  const SizedBox(height: 4),
                  Text(l.todayInOut(app.workerSince, checkedOutAt),
                      style: wStyle(l.todaySince, MText.secondary(color: MColors.heroText))),
                ],
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  height: 56,
                  child: FilledButton(
                    onPressed: () async {
                      final app = context.read<AppState>();
                      try {
                        final outcome = await app.toggleCheckIn();
                        if (!context.mounted) return;
                        if (outcome != CheckInOutcome.notRegistered) {
                          // A tap the worker can feel, and a tick they can see.
                          HapticFeedback.mediumImpact();
                          final out = outcome == CheckInOutcome.checkedOut || outcome == CheckInOutcome.queuedOut;
                          await _celebrate(context, checkedOut: out, label: out ? l.todayYouAreCheckedOut : l.todayCheckedIn);
                          if (!context.mounted) return;
                        }
                        showToast(context, _checkInMessage(outcome, l));
                      } on AppException catch (e) {
                        if (context.mounted) showToast(context, e.message);
                      }
                    },
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: inShift ? MColors.clay : MColors.forest,
                      shape: RoundedRectangleBorder(borderRadius: MShape.r(MShape.button)),
                    ),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(inShift ? Icons.logout_rounded : Icons.login_rounded, size: 22),
                      const SizedBox(width: 10),
                      Text(action,
                          style: wStyle(
                              action,
                              MText.button(color: inShift ? MColors.clay : MColors.forest, size: 16)
                                  .copyWith(fontWeight: FontWeight.w700))),
                    ]),
                  ),
                ),
              ],
            ),
          ),
          mGap,
          Row(
            children: [
              Expanded(
                child: Text(l.todayTodaysTasks,
                    style: wStyle(l.todayTodaysTasks, MText.cardTitle(color: MColors.forest).copyWith(fontWeight: FontWeight.w700))),
              ),
              TextButton(
                onPressed: onViewAllTasks,
                child: Text(l.todayViewAll,
                    style: wStyle(l.todayViewAll, MText.secondary(color: MColors.forest, weight: FontWeight.w700))),
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (today.isEmpty && app.workLoading)
            ...wSkeletons()
          else if (today.isEmpty)
            MEmptyState(icon: Icons.task_alt_rounded, compact: true, message: l.todayNoJobsGivenYet),
          for (final t in today) ...[
            _JobCard(task: t, rtl: rtl),
            const SizedBox(height: 10),
          ],
          mGap,
          MCard(
            color: MColors.leafWash,
            child: Row(
              children: [
                const MIconBadge(Icons.account_balance_wallet_rounded, tone: MTone(MColors.card, MColors.forest)),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(l.todayEarnedMonth,
                          style: wStyle(l.todayEarnedMonth, MText.secondary(color: MColors.forest, weight: FontWeight.w600))),
                      Text('${app.workerDaysWorked} ${l.todayDaysWorked}',
                          style: wStyle(l.todayDaysWorked, MText.secondary())),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(money(app.workerEarnedThisMonth), style: MText.figure(size: 22, color: MColors.forest)),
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

/// One of today's jobs: what kind of work, its name and field, and where it
/// stands, as a card that opens the job.
class _JobCard extends StatelessWidget {
  final WorkerTaskModel task;
  final bool rtl;
  const _JobCard({required this.task, required this.rtl});

  @override
  Widget build(BuildContext context) {
    final t = task;
    final title = rtl ? t.titleUr : t.titleEn;
    final parcel = rtl ? t.parcelUr : t.parcelEn;
    return MCard(
      radius: MShape.tile,
      padding: const EdgeInsets.all(14),
      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => WorkerTaskDetailScreen(task: t))),
      child: Row(
        children: [
          MIconBadge(taskTypeIcon('${t.titleEn} ${t.titleUr}')),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: wStyle(title, MText.body(weight: FontWeight.w600).copyWith(fontSize: 16))),
                if (parcel.isNotEmpty)
                  Text(parcel, style: wStyle(parcel, MText.secondary())),
                const SizedBox(height: 6),
                Wrap(spacing: 10, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  WStatusPill(t.status),
                  WPriority(t.priority),
                ]),
                // How far a real, open job has got.
                if (t.live && t.steps.isNotEmpty && t.status == TaskStatus.assigned) ...[
                  const SizedBox(height: 10),
                  WStepsBar(done: t.stepsDone, total: t.steps.length),
                ],
              ],
            ),
          ),
          const SizedBox(width: 6),
          Icon(rtl ? Icons.chevron_left_rounded : Icons.chevron_right_rounded, color: MColors.forest),
        ],
      ),
    );
  }
}

/// The time now, in the corner of the GPS card, updated every few seconds:
/// the worker sees the clock their check-in will be stamped with.
class _LiveClock extends StatefulWidget {
  const _LiveClock();

  @override
  State<_LiveClock> createState() => _LiveClockState();
}

class _LiveClockState extends State<_LiveClock> {
  late DateTime _now = DateTime.now();
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final h = _now.hour % 12 == 0 ? 12 : _now.hour % 12;
    final m = _now.minute.toString().padLeft(2, '0');
    return Row(mainAxisSize: MainAxisSize.min, children: [
      const Icon(Icons.schedule_rounded, size: 16, color: MColors.heroText),
      const SizedBox(width: 4),
      // Digits and AM/PM stay left to right inside an Urdu line.
      Text('$h:$m ${_now.hour < 12 ? 'AM' : 'PM'}',
          textDirection: TextDirection.ltr,
          style: MText.body(color: Colors.white, weight: FontWeight.w700).copyWith(fontSize: 15)),
    ]);
  }
}

/// A big tick that pops up for a moment after checking in (green) or out
/// (red), then fades away by itself.
Future<void> _celebrate(BuildContext context, {required bool checkedOut, required String label}) async {
  final colour = checkedOut ? MColors.clay : MColors.forest;
  final nav = Navigator.of(context);
  var open = true;
  Future<void>.delayed(const Duration(milliseconds: 1300), () {
    if (open && nav.mounted) nav.pop();
  });
  await showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: label,
    barrierColor: const Color(0x66101A14),
    transitionDuration: const Duration(milliseconds: 260),
    pageBuilder: (_, __, ___) => Center(
      child: Material(
        color: Colors.transparent,
        child: Container(
          width: 220,
          padding: const EdgeInsets.fromLTRB(20, 28, 20, 24),
          decoration: BoxDecoration(
            color: MColors.card,
            borderRadius: MShape.r(MShape.card),
            boxShadow: const [BoxShadow(color: Color(0x33101A14), blurRadius: 30, offset: Offset(0, 12))],
          ),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 84,
              height: 84,
              decoration: BoxDecoration(color: colour, shape: BoxShape.circle),
              child: Icon(checkedOut ? Icons.logout_rounded : Icons.check_rounded, color: Colors.white, size: 48),
            ),
            const SizedBox(height: 16),
            Text(label,
                textAlign: TextAlign.center,
                style: wStyle(label, MText.cardTitle(color: colour).copyWith(fontWeight: FontWeight.w700))),
          ]),
        ),
      ),
    ),
    transitionBuilder: (_, anim, __, child) => FadeTransition(
      opacity: anim,
      child: ScaleTransition(scale: CurvedAnimation(parent: anim, curve: Curves.easeOutBack), child: child),
    ),
  );
  open = false;
}
