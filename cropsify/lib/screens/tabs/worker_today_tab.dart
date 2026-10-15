import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../models.dart';
import '../../data/api/app_exception.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../worker_task_detail_screen.dart';

class WorkerTodayTab extends StatelessWidget {
  final VoidCallback? onViewAllTasks;
  const WorkerTodayTab({super.key, this.onViewAllTasks});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final rtl = app.lang == 'ur';
    final inShift = app.workerCheckedIn;
    // Everything not yet signed off by the landowner.
    final today = app.workerTasks.where((t) => t.status != TaskStatus.approved).take(3).toList();

    // The mock keeps the same px size in both scripts, only swapping the face.
    TextStyle display(double size) =>
        rtl ? AppText.urdu(size: size, height: 2.1) : AppText.serif(size: size, height: 1.2);
    TextStyle body(double size, {Color color = AppColors.muted}) =>
        rtl ? AppText.urdu(size: size, color: color, height: 2) : AppText.sans(size: size, color: color, weight: FontWeight.w400);

    return Directionality(
      textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(22, 20, 22, 26),
        children: [
          Text(rtl ? 'السلام علیکم، امران' : 'Assalam-o-alaikum, Imran', style: display(30)),
          const SizedBox(height: 6),
          Text(rtl ? 'کھیت مزدور · چک ۱۲ شمالی' : 'Field hand · Chak 12 North', style: body(11)),
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.all(22),
            decoration: const BoxDecoration(color: AppColors.forest),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('GPS ATTENDANCE',
                    style: AppText.kicker(color: AppColors.brass, size: 9, letterSpacing: .18)),
                const SizedBox(height: 10),
                Text(
                  inShift
                      ? (rtl ? 'حاضری لگ گئی' : 'Checked in')
                      : (rtl ? 'آپ حاضر نہیں ہیں' : 'You are checked out'),
                  style: rtl
                      ? AppText.urdu(size: 24, color: AppColors.cream, height: 2.1)
                      : AppText.serif(size: 24, color: AppColors.cream, height: 1.2),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0xFF7FB08C)),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      inShift ? (rtl ? 'موقع پر · چک ۱۲ شمالی' : 'On-site · Chak 12 North') : '—',
                      style: body(11, color: const Color(0xFFC7CFC3)),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text('${rtl ? 'وقت' : 'Since'}: ${app.workerSince}',
                    style: body(10.5, color: const Color(0xFF8F9C90))),
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: Material(
                    color: inShift ? AppColors.clay : AppColors.forest,
                    borderRadius: BorderRadius.circular(3),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(3),
                      onTap: () async {
                        final app = context.read<AppState>();
                        try {
                          final outcome = await app.toggleCheckIn();
                          if (!context.mounted) return;
                          showToast(context, _checkInMessage(outcome, rtl));
                        } on AppException catch (e) {
                          if (context.mounted) showToast(context, e.message);
                        }
                      },
                      child: Center(
                        child: Text(
                          inShift
                              ? (rtl ? 'چھٹی کریں' : 'Check out')
                              : (rtl ? 'حاضری لگائیں' : 'Check in'),
                          style: rtl
                              ? AppText.urdu(size: 11, color: AppColors.cream, height: 1.4)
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
            decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.ink))),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(rtl ? 'آج کے کام' : "Today's tasks", style: display(22)),
                InkWell(
                  onTap: onViewAllTasks,
                  child: Text(
                    rtl ? 'سب دیکھیں' : 'VIEW ALL',
                    style: rtl
                        ? AppText.urdu(size: 9, color: AppColors.brass, height: 1.4)
                        : AppText.kicker(color: AppColors.brass, size: 9, letterSpacing: .14),
                  ),
                ),
              ],
            ),
          ),
          ...today.map((t) => InkWell(
                onTap: () => Navigator.of(context)
                    .push(MaterialPageRoute(builder: (_) => WorkerTaskDetailScreen(task: t))),
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 2),
                  decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
                  child: Row(
                    children: [
                      Container(
                        width: 9,
                        height: 9,
                        decoration: BoxDecoration(shape: BoxShape.circle, color: t.priority.color),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(rtl ? t.titleUr : t.titleEn, style: display(18)),
                            const SizedBox(height: 3),
                            Text('${rtl ? t.parcelUr : t.parcelEn} · ${t.status.label}',
                                style: body(10, color: AppColors.faint)),
                          ],
                        ),
                      ),
                      const SizedBox(width: 14),
                      const Icon(Icons.chevron_right, size: 14, color: Color(0xFFC3CBC4)),
                    ],
                  ),
                ),
              )),
          const SizedBox(height: 22),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
            decoration: const BoxDecoration(color: Color(0xFFEFEADF)),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(rtl ? 'اس ماہ کمائی' : 'EARNED THIS MONTH',
                          style: rtl
                              ? AppText.urdu(size: 9, color: AppColors.label, height: 1.4)
                              : AppText.kicker(color: AppColors.label, size: 9, letterSpacing: .14)),
                      const SizedBox(height: 4),
                      Text('${app.workerDaysWorked} ${rtl ? 'دن کام' : 'days worked'}',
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
}

/// What to tell the worker after a check-in tap.
///
/// Outside the boundary is deliberately *not* phrased as a failure: the record
/// exists and their pay depends on it. What they need to know is that their
/// manager will see the mismatch, so they can explain it now rather than argue
/// about it at the end of the month.
String _checkInMessage(CheckInOutcome outcome, bool rtl) => switch (outcome) {
      CheckInOutcome.verified =>
        rtl ? 'حاضری لگ گئی — مقام تصدیق شدہ' : 'Checked in — location verified',
      CheckInOutcome.outsideBoundary => rtl
          ? 'حاضری لگ گئی، مگر کھیت کی حد سے باہر — مینیجر کو اطلاع دے دی گئی'
          : 'Checked in, but outside the farm boundary — your manager has been told',
      CheckInOutcome.unverified => rtl
          ? 'حاضری لگ گئی — جی پی ایس دستیاب نہیں تھا'
          : 'Checked in — GPS was unavailable, so the location is unconfirmed',
      CheckInOutcome.queuedIn => rtl
          ? 'سگنل نہیں — حاضری فون میں محفوظ ہے، سگنل آتے ہی بھیج دی جائے گی'
          : 'No signal — check-in saved on the phone with this time, it will be sent when you are back online',
      CheckInOutcome.queuedOut => rtl
          ? 'سگنل نہیں — چھٹی کا وقت محفوظ ہے، بعد میں بھیج دیا جائے گا'
          : 'No signal — check-out saved with this time, it will be sent when you are back online',
      CheckInOutcome.checkedOut => rtl ? 'چھٹی ہو گئی' : 'Checked out',
      CheckInOutcome.sample => rtl ? 'حاضری لگ گئی' : 'Checked in',
      CheckInOutcome.notRegistered => rtl
          ? 'آپ ابھی کسی فارم پر رجسٹر نہیں — مینیجر سے کہیں کہ آپ کو اس فون نمبر سے رجسٹر کرے'
          : 'You are not on a farm’s roster yet — ask your manager to register you with this phone number',
    };
