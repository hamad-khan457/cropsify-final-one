import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../data/api/app_exception.dart';
import '../manager_theme.dart';
import '../screens/agent_inbox_screen.dart';
import '../state/app_state.dart';
import 'common.dart' show showToast;
import 'manager_ui.dart';

/// The AI farm agent for one parcel: "Run agent now" and the parcel's Agent
/// inbox with how many approvals wait. Used on the landowner's parcel detail and
/// on the manager's AI farm agent screen. Give it `ValueKey(parcelId)` where the
/// parcel can change, so the count is loaded again for the new one.
class AgentPanel extends StatefulWidget {
  final String parcelId;
  final String parcelName;
  const AgentPanel({super.key, required this.parcelId, required this.parcelName});

  @override
  State<AgentPanel> createState() => _AgentPanelState();
}

class _AgentPanelState extends State<AgentPanel> {
  /// Approvals waiting for this parcel; null until loaded.
  int? _waiting;
  bool _running = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadWaiting());
  }

  Future<void> _loadWaiting() async {
    try {
      final inbox = await context.read<AppState>().loadAgentInbox(parcelId: widget.parcelId);
      if (mounted) setState(() => _waiting = inbox.decidable);
    } on AppException {
      // The inbox button still opens the inbox, which reports the failure itself.
    }
  }

  /// The server queues one check of the parcel. Off, or asked in the last ten
  /// minutes, the server says so and that message is shown.
  Future<void> _run() async {
    setState(() => _running = true);
    try {
      final started = await context.read<AppState>().runAgentNow(widget.parcelId);
      if (!mounted) return;
      showToast(
          context,
          started.live
              ? 'The agent is checking this parcel. What it does, and anything it needs approved, '
                  'will appear in the Agent inbox.'
              : 'The agent is checking this parcel in practice mode: the Agent inbox will show what it '
                  'would have done, and nothing is changed.');
    } on AppException catch (e) {
      if (mounted) showToast(context, e.errorFor('parcelId') ?? e.message);
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  Future<void> _openInbox() async {
    await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => AgentInboxScreen(parcelId: widget.parcelId, parcelName: widget.parcelName)));
    if (mounted) _loadWaiting();
  }

  @override
  Widget build(BuildContext context) {
    final waiting = _waiting ?? 0;
    return MCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const MIconBadge(Icons.auto_awesome, size: 40),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('AI farm agent', style: MText.cardTitle()),
              Text('Checks tasks, weather, satellite and budget, and adjusts the plan.',
                  style: MText.secondary()),
            ]),
          ),
        ]),
        const SizedBox(height: 12),
        MPrimaryButton(label: 'Run agent now', icon: Icons.play_arrow_rounded, loading: _running, onTap: _run),
        const SizedBox(height: 10),
        MSecondaryButton(
          label: waiting > 0 ? 'Agent inbox · $waiting waiting' : 'Agent inbox',
          icon: Icons.inbox_outlined,
          color: waiting > 0 ? MColors.forest : MColors.ink,
          onTap: _openInbox,
        ),
      ]),
    );
  }
}
