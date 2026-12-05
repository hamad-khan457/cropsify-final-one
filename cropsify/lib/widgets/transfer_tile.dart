import 'package:flutter/material.dart';

import '../data/models/payout_model.dart';
import '../models.dart';
import '../manager_theme.dart';
import 'manager_ui.dart';

/// One payment through Cropsify, as the landowner or the manager sees it: the
/// amount, where it stands (a step track: paid → sent → received), where it
/// went, and — passed in by the screen — what this person can do about it.
class TransferTile extends StatelessWidget {
  final ManagerTransfer transfer;

  /// The other party's name, shown under the amount.
  final String? counterpart;
  final List<Widget> actions;

  const TransferTile({super.key, required this.transfer, this.counterpart, this.actions = const []});

  static Color colorFor(String status) => toneFor(status).fg;

  static MTone toneFor(String status) => switch (status) {
        'received' || 'sent' => MTone.leaf,
        'payment_failed' || 'needs_attention' || 'disputed' => MTone.clay,
        'needs_account' || 'on_hold' || 'awaiting_payment' => MTone.amber,
        _ => MTone.slate,
      };

  @override
  Widget build(BuildContext context) {
    final t = transfer;
    final paid = !t.isAwaitingPayment && !t.isPaymentFailed;
    final sent = t.isDone || t.status == 'disputed';
    final received = t.status == 'received';
    // No frame of its own: the screen puts it in a card with its actions.
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(money(t.amountPkr.round()), style: MText.figure(size: 20)),
              const SizedBox(height: 2),
              Text(
                [
                  if (t.createdAt != null) _day(t.createdAt!),
                  if (counterpart != null) counterpart!,
                  if (t.kind == 'settlement') 'final settlement',
                ].join(' · '),
                style: MText.pill(color: MColors.muted, weight: FontWeight.w400),
              ),
              if (t.reimbursementPkr > 0)
                Text(
                  'Salary ${money(t.salaryPkr.round())} + expenses ${money(t.reimbursementPkr.round())}',
                  style: MText.pill(color: MColors.muted, weight: FontWeight.w400),
                ),
            ]),
          ),
          const SizedBox(width: 8),
          MPill(_short(t.status), tone: toneFor(t.status)),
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
            style: MText.secondary(color: MColors.body, weight: FontWeight.w500)),
        if (t.accountSummary != null && (sent || t.isInFlight))
          Text('To ${t.accountSummary}${t.payoutRef != null ? ' · ref ${t.payoutRef}' : ''}'
              '${t.manualReference != null ? ' · ref ${t.manualReference}' : ''}',
              style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
        if (!t.issueOpen && t.resolutionNote != null)
          Text('Support: ${t.resolutionNote}',
              style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
        if (actions.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: actions),
        ],
      ]),
    );
  }

  Widget _step(String label, bool done) => Column(children: [
        Icon(done ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
            size: 18, color: done ? MColors.forest : MColors.line),
        const SizedBox(height: 3),
        Text(label, style: MText.pill(color: done ? MColors.ink : MColors.muted).copyWith(fontSize: 11)),
      ]);

  Widget _bar(bool done) => Expanded(
        child: Container(
          height: 3,
          margin: const EdgeInsets.only(bottom: 16, left: 4, right: 4),
          decoration: BoxDecoration(color: done ? MColors.forest : MColors.track, borderRadius: MShape.r(2)),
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
