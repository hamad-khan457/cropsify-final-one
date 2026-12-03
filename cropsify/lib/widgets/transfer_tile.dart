import 'package:flutter/material.dart';

import '../data/models/payout_model.dart';
import '../models.dart';
import '../theme.dart';

/// One payment through Cropsify, as the landowner or the manager sees it: the
/// amount, where it stands (a step track: paid → sent → received), where it
/// went, and — passed in by the screen — what this person can do about it.
class TransferTile extends StatelessWidget {
  final ManagerTransfer transfer;

  /// The other party's name, shown under the amount.
  final String? counterpart;
  final List<Widget> actions;

  const TransferTile({super.key, required this.transfer, this.counterpart, this.actions = const []});

  static Color colorFor(String status) => switch (status) {
        'received' || 'sent' => AppColors.moss,
        'payment_failed' || 'needs_attention' || 'disputed' => AppColors.clay,
        'needs_account' || 'on_hold' || 'awaiting_payment' => AppColors.amber,
        _ => AppColors.slate,
      };

  @override
  Widget build(BuildContext context) {
    final t = transfer;
    final color = colorFor(t.status);
    final paid = !t.isAwaitingPayment && !t.isPaymentFailed;
    final sent = t.isDone || t.status == 'disputed';
    final received = t.status == 'received';
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(money(t.amountPkr.round()), style: AppText.serif(size: 20)),
              const SizedBox(height: 2),
              Text(
                [
                  if (t.createdAt != null) _day(t.createdAt!),
                  if (counterpart != null) counterpart!,
                  if (t.kind == 'settlement') 'final settlement',
                ].join(' · '),
                style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400),
              ),
              if (t.reimbursementPkr > 0)
                Text(
                  'Salary ${money(t.salaryPkr.round())} + expenses ${money(t.reimbursementPkr.round())}',
                  style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400),
                ),
            ]),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(color: color.withOpacity(.1), borderRadius: context.corners.brSmall),
            child: Text(_short(t.status).toUpperCase(),
                style: AppText.kicker(color: color, size: 8, letterSpacing: .1)),
          ),
        ]),
        if (!t.isPaymentFailed) ...[
          const SizedBox(height: 12),
          Row(children: [
            _step('Paid', paid),
            _bar(sent),
            _step('Sent', sent),
            _bar(received),
            _step('Received', received),
          ]),
        ],
        const SizedBox(height: 10),
        Text(t.statusLabel,
            style: AppText.sans(size: 12, color: AppColors.body, weight: FontWeight.w500, height: 1.4)),
        if (t.accountSummary != null && (sent || t.isInFlight))
          Text('To ${t.accountSummary}${t.payoutRef != null ? ' · ref ${t.payoutRef}' : ''}'
              '${t.manualReference != null ? ' · ref ${t.manualReference}' : ''}',
              style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400, height: 1.4)),
        if (!t.issueOpen && t.resolutionNote != null)
          Text('Support: ${t.resolutionNote}',
              style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400, height: 1.4)),
        if (actions.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: actions),
        ],
      ]),
    );
  }

  Widget _step(String label, bool done) => Column(children: [
        Icon(done ? Icons.check_circle : Icons.radio_button_unchecked,
            size: 16, color: done ? AppColors.moss : AppColors.faint),
        const SizedBox(height: 3),
        Text(label, style: AppText.sans(size: 9.5, color: done ? AppColors.ink : AppColors.faint)),
      ]);

  Widget _bar(bool done) => Expanded(
        child: Container(
          height: 2,
          margin: const EdgeInsets.only(bottom: 14, left: 4, right: 4),
          color: done ? AppColors.moss : AppColors.line,
        ),
      );

  static String _short(String status) => switch (status) {
        'awaiting_payment' => 'Awaiting payment',
        'payment_failed' => 'Not paid',
        'sending' => 'Sending',
        'needs_account' => 'Needs details',
        'on_hold' => 'On hold',
        'needs_attention' => 'With support',
        'sent' => 'Sent',
        'received' => 'Received',
        'disputed' => 'Disputed',
        _ => status,
      };

  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  static String _day(DateTime d) => '${d.day} ${_months[d.month - 1]} ${d.year}';
}
