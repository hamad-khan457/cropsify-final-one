import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/manager_pay_model.dart';
import '../data/models/payout_model.dart';
import '../manager_theme.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../widgets/common.dart' show showToast;
import '../widgets/manager_ui.dart';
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

  static const _onHero = MTone(Color(0x24FFFFFF), Colors.white);

  @override
  Widget build(BuildContext context) {
    final p = pay;
    return MPage(
      title: 'My pay',
      onRefresh: _load,
      children: [
        if (error != null) MBanner(error!, kind: MBannerKind.error, actionLabel: 'Retry', onAction: _load),
        if (loading && p == null) const MBanner('Loading…', icon: Icons.hourglass_empty),
        if (p != null) ...[
          MCard(
            color: MColors.hero,
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Owed to you', style: MText.secondary(color: MColors.heroText).copyWith(fontSize: 14)),
                const SizedBox(height: 4),
                Text(money(p.totalOwedPkr.round()), style: MText.figure(size: 38, color: Colors.white)),
                const SizedBox(height: 12),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  MPill('Earned ${money(p.earnedPkr.round())}', tone: _onHero),
                  MPill('Paid ${money(p.paidPkr.round())}', tone: _onHero),
                  if (p.reimbursementOwedPkr > 0)
                    MPill('Expenses to repay ${money(p.reimbursementOwedPkr.round())}', tone: _onHero),
                ]),
                const SizedBox(height: 10),
                Text('A day is paid once it is over: earned runs up to yesterday.',
                    style: MText.pill(color: MColors.heroText, weight: FontWeight.w400)),
              ],
            ),
          ),
          for (final a in p.assignments)
            if (a.salaryProposal != null && a.isActive) _offerCard(a, a.salaryProposal!),
          if (p.transfers.isNotEmpty) ...[
            const MSectionLabel('Paid through Cropsify'),
            for (final t in p.transfers) _transfer(t),
          ],
          if (p.assignments.isEmpty)
            const MEmptyState(
              icon: Icons.account_balance_wallet_outlined,
              tone: MTone.brass,
              message: 'You have no parcels yet, so no salary.',
            ),
          for (final a in p.assignments) _parcel(a),
          _accountCard(p.payoutAccount),
        ],
      ],
    );
  }

  Widget _parcel(ManagerPay a) => MCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text(a.parcelName, style: MText.cardTitle())),
                MPill(a.isActive ? 'Current' : 'Ended', tone: a.isActive ? MTone.leaf : MTone.neutral),
              ],
            ),
            const SizedBox(height: 10),
            _line('Salary', a.salary == null ? 'Not set yet' : '${money(a.salary!.monthlyPkr.round())} a month'),
            if (a.salary?.reason != null) _line('Why', a.salary!.reason!),
            _line('Earned', money(a.earnedPkr.round())),
            _line('Paid', money(a.paidPkr.round())),
            _line('Owed', money(a.owedPkr.round()), strong: true),
            if (a.reimbursements.owedPkr > 0)
              _line('Expenses', '${money(a.reimbursements.owedPkr.round())} to repay'),
            if (a.payments.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text('Payments', style: MText.label()),
              for (var i = 0; i < a.payments.length; i++) _payment(a.payments[i], first: i == 0),
            ],
          ],
        ),
      );

  /// A salary change the landowner proposed. Nothing changes until it is
  /// accepted; it then applies from today.
  Widget _offerCard(ManagerPay a, SalaryProposal o) {
    final busy = _answering == a.assignmentId;
    final current = a.salary;
    return MCard(
      color: MColors.amberWash,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        MPill('New salary offered · ${a.parcelName}', tone: MTone.amber),
        const SizedBox(height: 10),
        Text('${money(o.monthlyPkr.round())} a month', style: MText.figure(size: 26)),
        if (current != null || o.fromScale) ...[
          const SizedBox(height: 4),
          Text(
            [
              if (current != null) 'Now ${money(current.monthlyPkr.round())}',
              if (o.fromScale) 'the admin scale',
            ].join(' · '),
            style: MText.secondary(),
          ),
        ],
        if (o.reason != null && o.reason!.trim().isNotEmpty) ...[
          const SizedBox(height: 8),
          Text('“${o.reason}”', style: MText.body(weight: FontWeight.w500)),
        ],
        const SizedBox(height: 6),
        Text('If you accept, it applies from today. Days already worked stay at the current salary.',
            style: MText.secondary()),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(
            child: MSecondaryButton(
              label: 'Decline',
              color: MColors.clay,
              onTap: busy ? null : () => _decline(a),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: MPrimaryButton(
              label: 'Accept',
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
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          SizedBox(width: 84, child: Text(label, style: MText.secondary())),
          Expanded(
            child: Text(value, style: MText.body(weight: strong ? FontWeight.w600 : FontWeight.w400).copyWith(fontSize: 14)),
          ),
        ]),
      );

  Widget _payment(SalaryPayment pm, {required bool first}) {
    final struck = pm.isVoided ? TextDecoration.lineThrough : null;
    final date = pm.paidOn == null ? null : '${pm.paidOn!.day}/${pm.paidOn!.month}/${pm.paidOn!.year}';
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: first
          ? null
          : const BoxDecoration(border: Border(top: BorderSide(color: MColors.skeleton))),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Flexible(
                child: Text(
                  pm.isSettlement ? 'Final settlement' : pm.methodLabel,
                  style: MText.body(
                    color: pm.isVoided ? MColors.muted : MColors.ink,
                    weight: FontWeight.w500,
                  ).copyWith(decoration: struck),
                ),
              ),
              if (pm.isVoided) ...[const SizedBox(width: 8), const MPill('Voided', tone: MTone.neutral)],
            ]),
            Text(
              pm.isVoided
                  ? 'Landowner: "${pm.voidReason ?? ''}"'
                  : [if (date != null) date, if (pm.isSettlement) pm.methodLabel].join(' · '),
              style: MText.pill(color: MColors.muted, weight: FontWeight.w400),
            ),
          ]),
        ),
        Text(money(pm.amountPkr.round()),
            style: MText.body(color: pm.isVoided ? MColors.muted : MColors.ink, weight: FontWeight.w600)
                .copyWith(decoration: struck)),
      ]),
    );
  }

  Widget _accountCard(PayoutAccount? a) => MCard(
        color: a == null ? MColors.warnBannerBg : MColors.card,
        onTap: () => Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => const PayoutAccountScreen()))
            .then((_) => _load()),
        child: Row(children: [
          const MIconBadge(Icons.account_balance_outlined, tone: MTone.brass, size: 40),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(a == null ? 'Add payout details' : 'Payout details', style: MText.body(weight: FontWeight.w600)),
              Text(
                a == null
                    ? 'Your Easypaisa, JazzCash, Raast ID or bank — so landowners can pay you through Cropsify.'
                    : a.onHold
                        ? '${a.summary} · new details, in their safety hold'
                        : a.summary,
                style: MText.pill(color: MColors.muted, weight: FontWeight.w400),
              ),
            ]),
          ),
          const Icon(Icons.chevron_right, color: MColors.ink),
        ]),
      );

  Widget _transfer(ManagerTransfer t) => MCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TransferTile(
              transfer: t,
              counterpart:
                  [if (t.ownerName != null) 'from ${t.ownerName}', if (t.parcelName != null) t.parcelName!].join(', '),
              actions: const [],
            ),
            if (t.canConfirm || t.canDispute) ...[
              const SizedBox(height: 8),
              Text('Did this reach you?', style: MText.secondary()),
              const SizedBox(height: 8),
              Row(children: [
                if (t.canConfirm)
                  Expanded(
                    child: MPrimaryButton(label: 'Received', icon: Icons.check, onTap: () => _confirm(t)),
                  ),
                if (t.canConfirm && t.canDispute) const SizedBox(width: 10),
                if (t.canDispute)
                  Expanded(
                    child: MSecondaryButton(label: 'Not received', color: MColors.clay, onTap: () => _dispute(t)),
                  ),
              ]),
            ],
          ],
        ),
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
        title: Text('Mark ${money(t.amountPkr.round())} as not received?'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Check your ${t.accountSummary ?? 'account'} first — transfers can take a few minutes. '
              'If it still has not arrived, Cropsify support will check with the payout network.'),
          const SizedBox(height: 12),
          TextField(controller: note, decoration: const InputDecoration(hintText: 'Anything support should know (optional)')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: MColors.clay, minimumSize: const Size(0, 44)),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Not received'),
          ),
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
}
