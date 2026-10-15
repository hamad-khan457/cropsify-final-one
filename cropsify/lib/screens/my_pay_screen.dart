import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/manager_pay_model.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// The manager's own salary, on every parcel they manage or have managed —
/// the same figures the landowner sees, from the same endpoint's arithmetic.
///
/// Salary is earned day by day and a day counts once it is over, so "owed" is
/// what the landowner should have paid up to yesterday. Every payment the
/// landowner recorded is listed, including any they voided and why.
class MyPayScreen extends StatefulWidget {
  const MyPayScreen({super.key});

  @override
  State<MyPayScreen> createState() => _MyPayScreenState();
}

class _MyPayScreenState extends State<MyPayScreen> {
  MyPay? pay;
  String? error;
  bool loading = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final p = await context.read<AppState>().myPay();
      if (mounted) setState(() => pay = p);
    } on AppException catch (e) {
      if (mounted) setState(() => error = e.message);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = pay;
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(children: [
          SubScreenHeader(title: 'My pay', onBack: () => Navigator.of(context).maybePop()),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _load,
              color: AppColors.forest,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                physics: const AlwaysScrollableScrollPhysics(),
                children: [
                  if (error != null) _note(error!, color: AppColors.clay),
                  if (loading && p == null) _note('Loading…'),
                  if (p != null) ...[
                    Container(
                      padding: const EdgeInsets.all(22),
                      color: AppColors.forest,
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('OWED TO YOU', style: AppText.kicker(color: AppColors.brass, size: 9)),
                        const SizedBox(height: 8),
                        Text(money(p.owedPkr.round()),
                            style: AppText.serif(size: 38, color: AppColors.cream, height: 1)),
                        const SizedBox(height: 10),
                        Text('Earned ${money(p.earnedPkr.round())} · paid ${money(p.paidPkr.round())}',
                            style: AppText.sans(size: 11.5, color: const Color(0xFFC7CFC3), weight: FontWeight.w400)),
                      ]),
                    ),
                    const SizedBox(height: 8),
                    Text('A day is paid once it is over: earned runs up to yesterday.',
                        style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400)),
                    if (p.assignments.isEmpty) _note('You have no parcels yet, so no salary.'),
                    for (final a in p.assignments) ..._parcel(a),
                  ],
                ],
              ),
            ),
          ),
        ]),
      ),
    );
  }

  List<Widget> _parcel(ManagerPay a) => [
        const SizedBox(height: 26),
        SectionHeaderRow(
          title: a.parcelName,
          titleSize: 20,
          trailing: Kicker(a.isActive ? 'CURRENT' : 'ENDED', size: 8.5,
              color: a.isActive ? AppColors.moss : AppColors.faint),
        ),
        const SizedBox(height: 10),
        _line('Salary', a.salary == null ? 'Not set yet' : '${money(a.salary!.monthlyPkr.round())} a month'),
        if (a.salary?.reason != null) _line('Why', a.salary!.reason!),
        _line('Earned', money(a.earnedPkr.round())),
        _line('Paid', money(a.paidPkr.round())),
        _line('Owed', money(a.owedPkr.round()), strong: true),
        if (a.payments.isNotEmpty) ...[
          const SizedBox(height: 10),
          const Kicker('Payments', size: 8.5),
          for (final pm in a.payments) _payment(pm),
        ],
      ];

  Widget _line(String label, String value, {bool strong = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          SizedBox(width: 80, child: Kicker(label.toUpperCase(), size: 8.5)),
          Expanded(
            child: Text(value,
                style: AppText.sans(size: 13, weight: strong ? FontWeight.w700 : FontWeight.w500)),
          ),
        ]),
      );

  Widget _payment(SalaryPayment pm) {
    final struck = pm.isVoided ? TextDecoration.lineThrough : null;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(
              [
                if (pm.paidOn != null) '${pm.paidOn!.day}/${pm.paidOn!.month}/${pm.paidOn!.year}',
                pm.methodLabel,
                if (pm.isSettlement) 'final settlement',
              ].join(' · '),
              style: AppText.sans(size: 12, weight: FontWeight.w600).copyWith(decoration: struck),
            ),
            if (pm.isVoided)
              Text('Voided by the landowner: ${pm.voidReason ?? ''}',
                  style: AppText.sans(size: 11, color: AppColors.clay, weight: FontWeight.w400)),
          ]),
        ),
        Text(money(pm.amountPkr.round()),
            style: AppText.serif(size: 16, color: pm.isVoided ? AppColors.faint : AppColors.ink)
                .copyWith(decoration: struck)),
      ]),
    );
  }

  Widget _note(String text, {Color color = AppColors.faint}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 18),
        child: Text(text, style: AppText.sans(size: 12, color: color, weight: FontWeight.w400, height: 1.5)),
      );
}
