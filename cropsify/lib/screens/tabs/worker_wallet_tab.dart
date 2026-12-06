import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../l10n/l10n.dart';
import '../../manager_theme.dart';
import '../../models.dart';
import '../../state/app_state.dart';
import '../../widgets/manager_ui.dart';
import '../../widgets/worker_ui.dart';
import '../worker_payout_account_screen.dart';

class WorkerWalletTab extends StatelessWidget {
  const WorkerWalletTab({super.key});

  /// What the listen button reads on this tab: the month's pay and its basis.
  static String spokenSummary(AppLocalizations l, AppState app) => l.sentences([
        l.speakEarned(app.workerEarnedThisMonth),
        l.speakDailyWage(app.workerWage),
        l.speakDaysWorked(app.workerDaysWorked),
      ]);

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final l = AppLocalizations.of(context);
    final rtl = app.lang == 'ur';
    TextStyle section(String t) => wStyle(t, MText.cardTitle(color: MColors.forest).copyWith(fontWeight: FontWeight.w700));

    return ListView(
      padding: mTabPadding(context),
      children: [
        WPageTitle(title: l.workerWallet, spoken: () => spokenSummary(l, app)),
        mGap,
        MCard(
          color: MColors.hero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(color: const Color(0x24FFFFFF), borderRadius: MShape.r(999)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.account_balance_wallet_rounded, size: 15, color: Colors.white),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(l.todayEarnedMonth,
                        style: wStyle(l.todayEarnedMonth, MText.pill(color: Colors.white)).copyWith(height: 1.5)),
                  ),
                ]),
              ),
              const SizedBox(height: 12),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: Text(money(app.workerEarnedThisMonth), style: MText.figure(size: 36, color: Colors.white)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _stat(Icons.payments_outlined, l.walletDailyWage, money(app.workerWage)),
            const SizedBox(width: 10),
            _stat(Icons.event_available_rounded, l.walletDaysWorked, '${app.workerDaysWorked}'),
          ],
        ),
        // Where wages paid through Cropsify go. Only a signed-in worker has an
        // account to show; the sample wallet before sign-in has none.
        if (app.isAuthenticated) ...[
          const SizedBox(height: 12),
          const WorkerPayoutCard(),
        ],
        // How the total was reached. A worker who can see the working does
        // not have to take the figure on trust (FR1.11), and a disputed month
        // has something concrete to point at.
        if (app.wageBreakdown.isNotEmpty) ...[
          mGap,
          Text(l.walletHowWasWorkedOut, style: section(l.walletHowWasWorkedOut)),
          const SizedBox(height: 8),
          MCard(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            child: Column(children: [
              for (final line in app.wageBreakdown.where((line) => line.days > 0))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Row(
                    children: [
                      // The rate sits under its label, so a long one never
                      // pushes the total off a narrow phone.
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(rtl ? line.labelUr : line.label,
                              style: wStyle(rtl ? line.labelUr : line.label, MText.body(weight: FontWeight.w500))),
                          Text('${line.days} × ${money(line.perDayPkr.round())}', style: MText.secondary()),
                        ]),
                      ),
                      const SizedBox(width: 12),
                      Text(money(line.totalPkr.round()), style: MText.body(weight: FontWeight.w700)),
                    ],
                  ),
                ),
            ]),
          ),
          // Only shown when there is something to explain. A clean month says
          // nothing rather than reassuring the worker about a problem they
          // did not have.
          if (app.wageLocationMismatches > 0) ...[
            const SizedBox(height: 10),
            MBanner(l.walletOutsideDays(app.wageLocationMismatches), kind: MBannerKind.warning, icon: Icons.wrong_location_outlined),
          ],
        ],
        mGap,
        Text(l.walletRecentPayments, style: section(l.walletRecentPayments)),
        const SizedBox(height: 8),
        if (app.payments.isEmpty && app.workLoading)
          ...wSkeletons()
        else if (app.payments.isEmpty)
          MEmptyState(icon: Icons.receipt_long_outlined, compact: true, message: l.walletNoPaymentsYet)
        else
          MCard(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            child: Column(children: [
              for (var i = 0; i < app.payments.length; i++)
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  decoration: BoxDecoration(
                    border: i == app.payments.length - 1 ? null : const Border(bottom: BorderSide(color: MColors.skeleton)),
                  ),
                  child: Row(
                    children: [
                      MIconBadge(app.payments[i].credit ? Icons.south_west_rounded : Icons.north_east_rounded,
                          size: 38, tone: app.payments[i].credit ? MTone.leaf : MTone.clay),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(rtl ? app.payments[i].labelUr : app.payments[i].labelEn,
                                style: wStyle(rtl ? app.payments[i].labelUr : app.payments[i].labelEn,
                                    MText.body(weight: FontWeight.w600))),
                            Text(app.payments[i].date,
                                style: wStyle(app.payments[i].date, MText.pill(color: MColors.muted, weight: FontWeight.w400))),

                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      // The amount, and under it whether it came in or went out —
                      // said in words as well as colour.
                      Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                        Text('${app.payments[i].credit ? '+' : '−'} ${money(app.payments[i].amount)}',
                            style: MText.body(
                                color: app.payments[i].credit ? MColors.forest : MColors.clay, weight: FontWeight.w700)),
                        const SizedBox(height: 4),
                        MPill(app.payments[i].credit ? l.walletReceived : l.walletDeducted,
                            tone: app.payments[i].credit ? MTone.leaf : MTone.clay),
                      ]),
                    ],
                  ),
                ),
            ]),
          ),
      ],
    );
  }

  Widget _stat(IconData icon, String title, String value) {
    return Expanded(
      child: MCard(
        radius: MShape.tile,
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            MIconBadge(icon, size: 36),
            const SizedBox(height: 8),
            Text(title, style: wStyle(title, MText.secondary())),
            Text(value, style: MText.figure(size: 20)),
          ],
        ),
      ),
    );
  }
}
