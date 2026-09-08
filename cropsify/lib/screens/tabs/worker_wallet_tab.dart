import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../models.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';

class WorkerWalletTab extends StatelessWidget {
  const WorkerWalletTab({super.key});
  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final rtl = app.lang == 'ur';

    return Directionality(
      textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(22, 20, 22, 26),
        children: [
          Kicker(rtl ? 'اجرت' : 'Earnings'),
          const SizedBox(height: 9),
          Text(rtl ? 'بٹوہ' : 'Wallet', style: rtl ? AppText.urdu(size: 26) : AppText.serif(size: 31, height: 1.16)),
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.symmetric(vertical: 22),
            decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.ink), bottom: BorderSide(color: AppColors.line))),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text((rtl ? 'اس ہفتے کمائی' : 'EARNED THIS WEEK').toUpperCase(), style: AppText.kicker(size: 8.5)),
                const SizedBox(height: 10),
                Text(money(app.workerEarnedThisWeek), style: AppText.serif(size: 40, color: AppColors.forest, height: 1)),
                const SizedBox(height: 12),
                Text('${money(1400)} ${rtl ? 'یومیہ اجرت' : 'daily wage'}', style: AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400)),
              ],
            ),
          ),
          const SizedBox(height: 26),
          SectionHeaderRow(title: rtl ? 'حالیہ ادائیگیاں' : 'Recent payments'),
          ...app.payments.map((p) => Container(
                padding: const EdgeInsets.symmetric(vertical: 16),
                decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(rtl ? p.labelUr : p.labelEn, style: rtl ? AppText.urdu(size: 15) : AppText.sans(size: 13, weight: FontWeight.w600)),
                          const SizedBox(height: 3),
                          Text(p.date, style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400)),
                        ],
                      ),
                    ),
                    Text('${p.credit ? '+' : '-'}${money(p.amount)}', style: AppText.serif(size: 17, color: p.credit ? AppColors.moss : AppColors.clay)),
                  ],
                ),
              )),
        ],
      ),
    );
  }
}
