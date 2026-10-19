import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../models.dart';
import '../../state/app_state.dart';
import '../../theme.dart';

class WorkerWalletTab extends StatelessWidget {
  const WorkerWalletTab({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final rtl = app.lang == 'ur';

    TextStyle display(double size) =>
        rtl ? AppText.urdu(size: size, height: 2.1) : AppText.serif(size: size, height: 1.2);
    TextStyle label(String text, double size) => rtl
        ? AppText.urdu(size: size, color: AppColors.faint, height: 1.4)
        : AppText.kicker(size: size, letterSpacing: .14);

    return Directionality(
      textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(22, 20, 22, 26),
        children: [
          Text(rtl ? 'بٹوہ' : 'Wallet', style: display(30)),
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.all(22),
            decoration: const BoxDecoration(color: AppColors.forest),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(rtl ? 'اس ماہ کمائی' : 'EARNED THIS MONTH',
                    style: rtl
                        ? AppText.urdu(size: 9, color: AppColors.brass, height: 1.4)
                        : AppText.kicker(color: AppColors.brass, size: 9, letterSpacing: .18)),
                const SizedBox(height: 8),
                Text(money(app.workerEarnedThisMonth),
                    style: AppText.serif(size: 38, color: AppColors.cream, height: 1)),
              ],
            ),
          ),
          Container(
            decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _stat(rtl ? 'یومیہ اجرت' : 'DAILY WAGE', money(app.workerWage), label),
                  _stat(rtl ? 'دن کام' : 'DAYS WORKED', '${app.workerDaysWorked}', label, left: true),
                ],
              ),
            ),
          ),
          // How the total was reached. A worker who can see the working does
          // not have to take the figure on trust (FR1.11), and a disputed month
          // has something concrete to point at.
          if (app.wageBreakdown.isNotEmpty) ...[
            const SizedBox(height: 22),
            Container(
              padding: const EdgeInsets.only(bottom: 10),
              decoration: const BoxDecoration(
                  border: Border(bottom: BorderSide(color: AppColors.ink))),
              child: Text(rtl ? 'حساب' : 'How this was worked out', style: display(20)),
            ),
            ...app.wageBreakdown.where((l) => l.days > 0).map((l) => Container(
                  padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 2),
                  decoration: const BoxDecoration(
                      border: Border(bottom: BorderSide(color: AppColors.line))),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          rtl ? l.labelUr : l.label,
                          style: rtl
                              ? AppText.urdu(size: 15, height: 2)
                              : AppText.sans(size: 13, weight: FontWeight.w500),
                        ),
                      ),
                      Text(
                        '${l.days} × ${money(l.perDayPkr.round())}',
                        style: AppText.sans(
                            size: 12, color: AppColors.muted, weight: FontWeight.w400),
                      ),
                      const SizedBox(width: 14),
                      Text(money(l.totalPkr.round()),
                          style: AppText.serif(size: 16)),
                    ],
                  ),
                )),

            // Only shown when there is something to explain. A clean month says
            // nothing rather than reassuring the worker about a problem they
            // did not have.
            if (app.wageLocationMismatches > 0)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  rtl
                      ? 'اس ماہ ${app.wageLocationMismatches} دن جی پی ایس نے کھیت سے باہر دکھایا۔'
                      : '${app.wageLocationMismatches} day(s) this month were recorded '
                          'outside the farm boundary.',
                  style: rtl
                      ? AppText.urdu(size: 11.5, color: AppColors.amber, height: 2)
                      : AppText.sans(
                          size: 11.5, color: AppColors.amber, weight: FontWeight.w400),
                ),
              ),
          ],

          const SizedBox(height: 24),
          Container(
            padding: const EdgeInsets.only(bottom: 12),
            decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.ink))),
            child: Text(rtl ? 'حالیہ ادائیگیاں' : 'Recent payments', style: display(22)),
          ),
          if (app.payments.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 22),
              child: Text(
                rtl ? 'ابھی کوئی ادائیگی نہیں۔' : 'No payments yet.',
                style: rtl
                    ? AppText.urdu(size: 12, color: AppColors.muted, height: 2)
                    : AppText.sans(size: 12, color: AppColors.muted, weight: FontWeight.w400),
              ),
            ),
          ...app.payments.map((p) => Container(
                padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 2),
                decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(rtl ? p.labelUr : p.labelEn, style: display(17)),
                          const SizedBox(height: 4),
                          Text(p.date.toUpperCase(),
                              style: rtl
                                  ? AppText.urdu(size: 9, color: const Color(0xFFA7ADA2), height: 1.4)
                                  : AppText.kicker(
                                      color: const Color(0xFFA7ADA2), size: 9, letterSpacing: .14)),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text('${p.credit ? '+' : '−'} ${money(p.amount)}',
                        style: AppText.serif(
                            size: 17, color: p.credit ? AppColors.moss : AppColors.clay)),
                  ],
                ),
              )),
        ],
      ),
    );
  }

  Widget _stat(String title, String value, TextStyle Function(String, double) label,
      {bool left = false}) {
    return Expanded(
      child: Container(
        padding: EdgeInsets.fromLTRB(left ? 14 : 0, 18, 0, 18),
        decoration:
            left ? const BoxDecoration(border: Border(left: BorderSide(color: AppColors.line))) : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: label(title, 8)),
            const SizedBox(height: 4),
            Text(value, style: AppText.serif(size: 20)),
          ],
        ),
      ),
    );
  }
}
