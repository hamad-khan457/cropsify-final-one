import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/agent_model.dart';
import '../manager_theme.dart';
import '../state/app_state.dart';
import '../widgets/common.dart' show showToast;
import '../widgets/manager_ui.dart';

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "Tue 8 Dec" from "2026-12-08": the weekday matters more than the year here.
String agentDay(String? isoDate) {
  final d = DateTime.tryParse(isoDate ?? '');
  if (d == null) return '';
  return '${_weekdays[d.weekday - 1]} ${d.day} ${_months[d.month - 1]}';
}

/// "5 Dec, 6:02 AM" in the phone's time.
String agentWhen(DateTime? d) {
  if (d == null) return '';
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  return '${d.day} ${_months[d.month - 1]}, $h:${d.minute.toString().padLeft(2, '0')} ${d.hour < 12 ? 'AM' : 'PM'}';
}

/// The AI farm agent's inbox (docs/AGENT-PLAN.md): what waits for the
/// landowner's decision, and everything the agent did, each with its reason.
/// In shadow mode the agent only records what it would do, and says so.
class AgentInboxScreen extends StatefulWidget {
  final String? parcelId;
  final String? parcelName;
  const AgentInboxScreen({super.key, this.parcelId, this.parcelName});

  @override
  State<AgentInboxScreen> createState() => _AgentInboxScreenState();
}

class _AgentInboxScreenState extends State<AgentInboxScreen> {
  AgentInbox? _inbox;
  String? _error;
  final Set<String> _busy = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final inbox = await context.read<AppState>().loadAgentInbox(parcelId: widget.parcelId);
      if (mounted) setState(() { _inbox = inbox; _error = null; });
    } on AppException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'The agent inbox could not be loaded.');
    }
  }

  Future<void> _decide(AgentAction a, {required bool approve}) async {
    String? note;
    if (!approve) {
      note = await _askNote();
      if (note == null || !mounted) return; // dismissed
    }
    setState(() => _busy.add(a.id));
    final app = context.read<AppState>();
    try {
      if (approve) {
        await app.approveAgentAction(a.id);
      } else {
        await app.rejectAgentAction(a.id, note: note);
      }
      if (mounted) showToast(context, approve ? 'Done: ${a.summary}' : 'Rejected');
    } on AppException catch (e) {
      if (mounted) showToast(context, e.errorFor('id') ?? e.message);
    } finally {
      if (mounted) setState(() => _busy.remove(a.id));
      await _load();
    }
  }

  /// The optional note with a rejection; null when the dialog is dismissed.
  Future<String?> _askNote() {
    final controller = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: MColors.card,
        shape: RoundedRectangleBorder(borderRadius: MShape.r(MShape.card)),
        title: Text('Reject this proposal?', style: MText.cardTitle()),
        content: TextField(
          controller: controller,
          maxLength: 500,
          style: MText.body(),
          cursorColor: MColors.forest,
          decoration: const InputDecoration(hintText: 'Why (optional)'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: Text('Keep it', style: MText.button(color: MColors.forest, size: 14)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(c, controller.text),
            child: Text('Reject', style: MText.button(color: MColors.clay, size: 14)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final inbox = _inbox;
    final List<Widget> children;
    if (_error != null && inbox == null) {
      children = [
        MEmptyState(
          icon: Icons.cloud_off_rounded,
          tone: MTone.clay,
          message: _error!,
          actions: [MPrimaryButton(label: 'Try again', icon: Icons.refresh, compact: true, onTap: _load)],
        ),
      ];
    } else if (inbox == null) {
      children = const [
        Padding(
          padding: EdgeInsets.only(top: 60),
          child: Center(child: CircularProgressIndicator(color: MColors.forest)),
        ),
      ];
    } else {
      children = [
        _Intro(parcelName: widget.parcelName, pending: inbox.pending.length, recent: inbox.recent.length),
        MSectionLabel('Waiting for you',
            strong: true,
            trailing: inbox.pending.isEmpty ? null : MPill('${inbox.pending.length}', tone: MTone.amber)),
        if (inbox.pending.isEmpty)
          const MEmptyState(
            compact: true,
            icon: Icons.check_rounded,
            message: 'Nothing waits for your decision.',
          )
        else
          for (final a in inbox.pending)
            _PendingCard(
              action: a,
              busy: _busy.contains(a.id),
              onApprove: () => _decide(a, approve: true),
              onReject: () => _decide(a, approve: false),
            ),
        const SizedBox(height: 4),
        const MSectionLabel('What the agent did', strong: true),
        if (inbox.recent.isEmpty)
          const MEmptyState(
            icon: Icons.auto_awesome,
            tone: MTone.brass,
            message: 'The agent has not acted on this yet. It checks every morning, and when rain, '
                'an alert, the satellite, an overdue task or the budget gives it a reason.',
          )
        else ...[
          MCard(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
            child: Column(
              children: [
                for (var i = 0; i < inbox.recent.length; i++)
                  _TimelineEntry(action: inbox.recent[i], last: i == inbox.recent.length - 1),
              ],
            ),
          ),
          const MBanner('A task the agent made is on the Tasks tab, marked AI agent; you can cancel it there.'),
        ],
      ];
    }
    return MPage(title: 'Agent inbox', onRefresh: _load, children: children);
  }
}

/// The page's opening card: which parcels this covers and what is in it.
class _Intro extends StatelessWidget {
  final String? parcelName;
  final int pending;
  final int recent;
  const _Intro({required this.parcelName, required this.pending, required this.recent});

  @override
  Widget build(BuildContext context) {
    return MCard(
      child: Row(
        children: [
          const MIconBadge(Icons.auto_awesome, tone: MTone.brass, size: 48),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(parcelName ?? 'All parcels',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: MText.cardTitle()),
                const SizedBox(height: 2),
                Text('The AI farm agent watches this land and asks before it acts.',
                    style: MText.secondary()),
                const SizedBox(height: 10),
                Wrap(spacing: 8, runSpacing: 6, children: [
                  MPill(pending == 0 ? 'Nothing to decide' : '$pending to decide',
                      tone: pending == 0 ? MTone.leaf : MTone.amber,
                      icon: pending == 0 ? Icons.check_rounded : Icons.pending_actions_rounded),
                  MPill('$recent recent', tone: MTone.neutral, icon: Icons.history_rounded),
                ]),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Triggers extends StatelessWidget {
  final AgentAction action;
  const _Triggers({required this.action});

  @override
  Widget build(BuildContext context) {
    final words = [
      ...action.triggers.map(AgentAction.triggerLabel),
      if (action.simulated) 'Simulated',
    ];
    if (words.isEmpty) return const SizedBox.shrink();
    return Wrap(spacing: 6, runSpacing: 6, children: [
      for (final w in words) MPill(w, tone: w == 'Simulated' ? MTone.slate : MTone.brass),
    ]);
  }
}

class _PendingCard extends StatelessWidget {
  final AgentAction action;
  final bool busy;
  final VoidCallback onApprove;
  final VoidCallback onReject;
  const _PendingCard({required this.action, required this.busy, required this.onApprove, required this.onReject});

  @override
  Widget build(BuildContext context) {
    final a = action;
    final expired = a.isExpiredAt(DateTime.now());
    return MCard(
      highlight: expired ? null : MColors.brass,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Triggers(action: a),
          const SizedBox(height: 10),
          Text(a.summary, style: MText.cardTitle()),
          const SizedBox(height: 6),
          Text(a.reason, style: MText.secondary(color: MColors.body)),
          if (a.message != null && a.message!.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: MColors.quiet, borderRadius: MShape.r(MShape.field)),
              child: Text('To the manager: ${a.message}', style: MText.secondary(color: MColors.body)),
            ),
          ],
          const SizedBox(height: 12),
          Wrap(spacing: 14, runSpacing: 6, children: [
            if (a.parcelName != null) MMeta(Icons.landscape_outlined, a.parcelName!),
            if (a.taskTitle != null) MMeta(Icons.assignment_outlined, a.taskTitle!),
            if (a.dueDate != null) MMeta(Icons.event_outlined, agentDay(a.dueDate)),
            if (a.expiresAt != null)
              MMeta(Icons.timer_outlined, expired ? 'Expired' : 'Answer by ${agentWhen(a.expiresAt)}',
                  color: expired ? MColors.clay : MColors.muted),
          ]),
          const SizedBox(height: 14),
          if (!a.canDecide)
            const MBanner('Waiting for the landowner\'s decision.')
          else if (expired)
            const MBanner('This proposal expired. The agent will look again at its next check.',
                kind: MBannerKind.warning)
          else
            Row(children: [
              Expanded(
                child: MPrimaryButton(
                  label: 'Approve', icon: Icons.check_rounded, compact: true, loading: busy,
                  onTap: onApprove,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: MSecondaryButton(
                  label: 'Reject', icon: Icons.close_rounded, compact: true, color: MColors.clay,
                  onTap: busy ? null : onReject,
                ),
              ),
            ]),
        ],
      ),
    );
  }
}

/// One thing the agent did, as a step on a timeline: a coloured dot and line,
/// the status pill and time, then what and why.
class _TimelineEntry extends StatelessWidget {
  final AgentAction action;
  final bool last;
  const _TimelineEntry({required this.action, required this.last});

  MTone get _tone => switch (action.status) {
        'done' || 'approved' => MTone.leaf,
        'shadow' => MTone.slate,
        'rejected' || 'failed' => MTone.clay,
        _ => MTone.neutral,
      };

  @override
  Widget build(BuildContext context) {
    final a = action;
    final tone = _tone;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 20,
            child: Column(children: [
              const SizedBox(height: 16),
              Container(width: 12, height: 12, decoration: BoxDecoration(color: tone.fg, shape: BoxShape.circle)),
              if (!last) Expanded(child: Container(width: 2, color: MColors.line)),
            ]),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Padding(
              padding: EdgeInsets.fromLTRB(0, 12, 0, last ? 12 : 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Wraps the time under the status on a narrow phone or with large text.
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    alignment: WrapAlignment.spaceBetween,
                    children: [
                      MPill(a.statusLabel, tone: tone),
                      Text(agentWhen(a.createdAt),
                          style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(a.summary, style: MText.body(weight: FontWeight.w600)),
                  const SizedBox(height: 3),
                  Text(a.reason, style: MText.secondary()),
                  if (a.isShadow) ...[
                    const SizedBox(height: 6),
                    Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Padding(
                        padding: EdgeInsets.only(top: 2),
                        child: Icon(Icons.visibility_outlined, size: 15, color: MColors.slate),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text('Shadow mode: recorded only, nothing was changed.',
                            style: MText.secondary(color: MColors.slate)),
                      ),
                    ]),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
