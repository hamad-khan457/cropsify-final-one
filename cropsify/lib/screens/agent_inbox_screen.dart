import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/agent_model.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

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
        title: const Text('Reject this proposal?'),
        content: TextField(
          controller: controller,
          maxLength: 500,
          decoration: const InputDecoration(hintText: 'Why (optional)'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Keep it')),
          TextButton(onPressed: () => Navigator.pop(c, controller.text), child: const Text('Reject')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final inbox = _inbox;
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            SubScreenHeader(title: 'Agent inbox', subtitle: widget.parcelName ?? 'All parcels'),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _load,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(22, 4, 22, 32),
                  children: [
                    if (_error != null && inbox == null) ...[
                      _note(_error!),
                      const SizedBox(height: 12),
                      OutlineActionButton(label: 'Try again', icon: Icons.refresh, height: 44, onTap: _load),
                    ] else if (inbox == null)
                      const Padding(
                        padding: EdgeInsets.only(top: 60),
                        child: Center(child: CircularProgressIndicator()),
                      )
                    else ...[
                      const Kicker('WAITING FOR YOU'),
                      const SizedBox(height: 10),
                      if (inbox.pending.isEmpty)
                        _note('Nothing waits for your decision.')
                      else
                        for (final a in inbox.pending) _PendingCard(
                          action: a,
                          busy: _busy.contains(a.id),
                          onApprove: () => _decide(a, approve: true),
                          onReject: () => _decide(a, approve: false),
                        ),
                      const SizedBox(height: 22),
                      const Kicker('WHAT THE AGENT DID'),
                      const SizedBox(height: 10),
                      if (inbox.recent.isEmpty)
                        _note('The agent has not acted on this yet. It checks every morning, and when rain, '
                            'an alert, the satellite, an overdue task or the budget gives it a reason.')
                      else ...[
                        for (final a in inbox.recent) _TimelineEntry(action: a),
                        const SizedBox(height: 8),
                        _note('A task the agent made is on the Tasks tab, marked AI agent; you can cancel it there.'),
                      ],
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _note(String text) => Text(text,
      style: AppText.sans(size: 12.5, color: AppColors.muted, weight: FontWeight.w400, height: 1.5));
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
    return Text(words.join(' · ').toUpperCase(),
        style: AppText.sans(size: 9.5, color: AppColors.brassDeep, weight: FontWeight.w600, letterSpacing: 1.2));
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
    final muted = AppText.sans(size: 12.5, color: AppColors.body, weight: FontWeight.w400, height: 1.5);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      decoration: BoxDecoration(
        color: AppColors.card,
        border: const Border(left: BorderSide(color: AppColors.brass, width: 3)),
        borderRadius: context.corners.br,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Triggers(action: a),
          const SizedBox(height: 6),
          Text(a.summary, style: AppText.serif(size: 18, height: 1.25)),
          const SizedBox(height: 6),
          Text(a.reason, style: muted),
          if (a.message != null && a.message!.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text('To the manager: ${a.message}', style: muted),
          ],
          const SizedBox(height: 8),
          Wrap(spacing: 14, runSpacing: 4, children: [
            if (a.parcelName != null) _fact(Icons.landscape_outlined, a.parcelName!),
            if (a.taskTitle != null) _fact(Icons.assignment_outlined, a.taskTitle!),
            if (a.dueDate != null) _fact(Icons.event_outlined, agentDay(a.dueDate)),
            if (a.expiresAt != null)
              _fact(Icons.timer_outlined, expired ? 'Expired' : 'Answer by ${agentWhen(a.expiresAt)}'),
          ]),
          const SizedBox(height: 12),
          if (!a.canDecide)
            Text('Waiting for the landowner\'s decision.',
                style: AppText.sans(size: 11.5, color: AppColors.faint, weight: FontWeight.w500))
          else if (expired)
            Text('This proposal expired. The agent will look again at its next check.',
                style: AppText.sans(size: 11.5, color: AppColors.faint, weight: FontWeight.w500))
          else
            Row(children: [
              Expanded(
                child: PrimaryButton(
                  label: busy ? 'Working...' : 'Approve', height: 44, fontSize: 10,
                  onTap: busy ? null : onApprove,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlineActionButton(
                  label: 'Reject', height: 44, fontSize: 10, color: AppColors.clay,
                  onTap: busy ? null : onReject,
                ),
              ),
            ]),
        ],
      ),
    );
  }

  Widget _fact(IconData icon, String text) => Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 14, color: AppColors.faint),
        const SizedBox(width: 4),
        Text(text, style: AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w500)),
      ]);
}

class _TimelineEntry extends StatelessWidget {
  final AgentAction action;
  const _TimelineEntry({required this.action});

  Color get _tone => switch (action.status) {
        'done' || 'approved' => AppColors.forest,
        'shadow' => AppColors.slate,
        'rejected' || 'failed' => AppColors.clay,
        _ => AppColors.faint,
      };

  @override
  Widget build(BuildContext context) {
    final a = action;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(width: 3, height: 54, color: _tone, margin: const EdgeInsets.only(right: 12, top: 2)),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Text(a.statusLabel.toUpperCase(),
                      style: AppText.sans(size: 9.5, color: _tone, weight: FontWeight.w700, letterSpacing: 1.2)),
                  const Spacer(),
                  Text(agentWhen(a.createdAt), style: AppText.sans(size: 10.5, color: AppColors.faint)),
                ]),
                const SizedBox(height: 3),
                Text(a.summary, style: AppText.serif(size: 15.5, height: 1.25)),
                const SizedBox(height: 3),
                Text(a.reason,
                    style: AppText.sans(size: 12, color: AppColors.body, weight: FontWeight.w400, height: 1.45)),
                if (a.isShadow) ...[
                  const SizedBox(height: 3),
                  Text('Shadow mode: recorded only, nothing was changed.',
                      style: AppText.sans(size: 11, color: AppColors.slate, weight: FontWeight.w500)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
