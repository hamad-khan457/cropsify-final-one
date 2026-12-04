import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/manager_pay_model.dart';
import '../data/models/payout_model.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/transfer_tile.dart';
import 'payout_account_screen.dart';

/// The manager's own salary, on every parcel they manage or have managed —
/// the same figures the landowner sees, from the same endpoint's arithmetic.
///
/// Salary is earned day by day and a day counts once it is over, so "owed" is
/// what the landowner should have paid up to yesterday. Every payment the
/// landowner recorded is listed, including any they voided and why.
///
/// A salary change the landowner proposes shows at the top until the manager
/// accepts it (it then applies from that day) or declines it.
///
/// Payments through Cropsify are listed with where they stand — paid by the
/// landowner, sent to the payout account, received — and the manager confirms
/// each one arrived, or reports that it did not (which goes to Cropsify
/// support). Where the money goes is set in Payout details.
class MyPayScreen extends StatefulWidget {
  const MyPayScreen({super.key});

  @override
  State<MyPayScreen> createState() => _MyPayScreenState();
}

class _MyPayScreenState extends State<MyPayScreen> {
  MyPay? pay;
  String? error;
  bool loading = true;

  /// The assignment whose salary offer is being answered.
  String? _answering;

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
                      decoration: BoxDecoration(color: AppColors.forest, borderRadius: context.corners.br),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('OWED TO YOU', style: AppText.kicker(color: AppColors.brass, size: 9)),
                        const SizedBox(height: 8),
                        Text(money(p.totalOwedPkr.round()),
                            style: AppText.serif(size: 38, color: AppColors.cream, height: 1)),
                        const SizedBox(height: 10),
                        Text('Earned ${money(p.earnedPkr.round())} · paid ${money(p.paidPkr.round())}'
                            '${p.reimbursementOwedPkr > 0 ? '\nExpenses you paid, to repay: ${money(p.reimbursementOwedPkr.round())}' : ''}',
                            style: AppText.sans(size: 11.5, color: const Color(0xFFC7CFC3), weight: FontWeight.w400, height: 1.45)),
                      ]),
                    ),
                    const SizedBox(height: 8),
                    Text('A day is paid once it is over: earned runs up to yesterday.',
                        style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400)),
                    for (final a in p.assignments)
                      if (a.salaryProposal != null && a.isActive) ...[
                        const SizedBox(height: 16),
                        _offerCard(a, a.salaryProposal!),
                      ],
                    const SizedBox(height: 16),
                    _accountRow(p.payoutAccount),
                    if (p.transfers.isNotEmpty) ...[
                      const SizedBox(height: 26),
                      const SectionHeaderRow(title: 'Paid through Cropsify', titleSize: 20),
                      for (final t in p.transfers) _transfer(t),
                    ],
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
        if (a.reimbursements.owedPkr > 0) _line('Expenses', '${money(a.reimbursements.owedPkr.round())} to repay'),
        if (a.payments.isNotEmpty) ...[
          const SizedBox(height: 10),
          const Kicker('Payments', size: 8.5),
          for (final pm in a.payments) _payment(pm),
        ],
      ];

  /// A salary change the landowner proposed. Nothing changes until it is
  /// accepted; it then applies from today.
  Widget _offerCard(ManagerPay a, SalaryProposal o) {
    final busy = _answering == a.assignmentId;
    final current = a.salary;
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      decoration: BoxDecoration(
        color: AppColors.amberWash,
        border: Border.all(color: AppColors.amber.withOpacity(.4)),
        borderRadius: context.corners.br,
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Kicker('New salary offered · ${a.parcelName}', size: 8.5, color: AppColors.amber),
        const SizedBox(height: 8),
        Text('${money(o.monthlyPkr.round())} a month', style: AppText.serif(size: 26, height: 1.1)),
        const SizedBox(height: 4),
        Text(
          [
            if (current != null) 'Now ${money(current.monthlyPkr.round())}',
            if (o.fromScale) 'the admin scale',
          ].join(' · '),
          style: AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400),
        ),
        if (o.reason != null && o.reason!.trim().isNotEmpty) ...[
          const SizedBox(height: 8),
          Text('“${o.reason}”', style: AppText.sans(size: 12.5, color: AppColors.body, weight: FontWeight.w500, height: 1.4)),
        ],
        const SizedBox(height: 6),
        Text('If you accept, it applies from today. Days already worked stay at the current salary.',
            style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400, height: 1.4)),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(
            child: OutlineActionButton(
              label: 'Decline',
              height: 46,
              color: AppColors.clay,
              borderColor: AppColors.clay.withOpacity(.45),
              onTap: busy ? null : () => _decline(a),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: PrimaryButton(
              label: 'Accept',
              height: 46,
              loading: busy,
              onTap: busy ? null : () => _answer(a, accept: true),
            ),
          ),
        ]),
      ]),
    );
  }

  Future<void> _decline(ManagerPay a) async {
    final note = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Decline the new salary?'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Your salary stays as it is. The landowner is told.'),
          TextField(controller: note, decoration: const InputDecoration(hintText: 'Why? (optional, they see it)')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Decline')),
        ],
      ),
    );
    final text = note.text;
    note.dispose();
    if (ok == true && mounted) await _answer(a, accept: false, note: text);
  }

  Future<void> _answer(ManagerPay a, {required bool accept, String? note}) async {
    setState(() => _answering = a.assignmentId);
    try {
      await context.read<AppState>().answerSalaryProposal(a.assignmentId, accept: accept, note: note);
      if (mounted) {
        showToast(context, accept ? 'Accepted — your new salary applies from today' : 'Declined — your salary stays as it is');
      }
    } on AppException catch (e) {
      // Withdrawn by the landowner meanwhile: the reload shows it has gone.
      if (mounted) showToast(context, e.isNetwork ? 'No connection — try again when you are online' : e.message);
    } finally {
      if (mounted) setState(() => _answering = null);
    }
    _load();
  }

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

  Widget _accountRow(PayoutAccount? a) => InkWell(
        onTap: () => Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => const PayoutAccountScreen()))
            .then((_) => _load()),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: a == null ? AppColors.amberWash : AppColors.card,
            border: Border.all(color: a == null ? AppColors.amber : AppColors.line),
            borderRadius: context.corners.br,
          ),
          child: Row(children: [
            Icon(Icons.account_balance_wallet_outlined, size: 20, color: a == null ? AppColors.amber : AppColors.forest),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(a == null ? 'Add payout details' : 'Paid to ${a.summary}',
                    style: AppText.sans(size: 13, weight: FontWeight.w600)),
                Text(
                  a == null
                      ? 'Your Easypaisa, JazzCash, Raast ID or bank — so landowners can pay you through Cropsify.'
                      : a.onHold
                          ? 'New details — in their safety hold'
                          : a.accountTitle,
                  style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400, height: 1.4),
                ),
              ]),
            ),
            const Icon(Icons.chevron_right, color: AppColors.faint),
          ]),
        ),
      );

  Widget _transfer(ManagerTransfer t) => TransferTile(
        transfer: t,
        counterpart: [if (t.ownerName != null) 'from ${t.ownerName}', if (t.parcelName != null) t.parcelName!].join(', '),
        actions: [
          if (t.canConfirm)
            FilledButton.tonal(onPressed: () => _confirm(t), child: const Text('Received')),
          if (t.canDispute)
            TextButton(onPressed: () => _dispute(t), child: const Text('Not received')),
        ],
      );

  Future<void> _confirm(ManagerTransfer t) async {
    try {
      await context.read<AppState>().confirmTransferReceived(t.id);
      if (mounted) showToast(context, 'Thanks — marked as received');
      _load();
    } on AppException catch (e) {
      if (mounted) showToast(context, e.message);
    }
  }

  Future<void> _dispute(ManagerTransfer t) async {
    final note = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('${money(t.amountPkr.round())} not received?'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Check your ${t.accountSummary ?? 'account'} first — transfers can take a few minutes. '
              'If it still has not arrived, Cropsify support will check with the payout network.'),
          TextField(controller: note, decoration: const InputDecoration(hintText: 'Anything support should know (optional)')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Report')),
        ],
      ),
    );
    if (ok != true || !mounted) {
      note.dispose();
      return;
    }
    try {
      await context.read<AppState>().reportTransferNotReceived(t.id, note: note.text);
      if (mounted) showToast(context, 'Reported — Cropsify support will look into it');
      _load();
    } on AppException catch (e) {
      if (mounted) showToast(context, e.message);
    } finally {
      note.dispose();
    }
  }

  Widget _note(String text, {Color color = AppColors.faint}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 18),
        child: Text(text, style: AppText.sans(size: 12, color: color, weight: FontWeight.w400, height: 1.5)),
      );
}
