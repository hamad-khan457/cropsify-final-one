import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../manager_theme.dart';
import '../state/app_state.dart';
import '../widgets/agent_panel.dart';
import '../widgets/manager_ui.dart';
import 'agent_inbox_screen.dart';

/// The AI farm agent, from the manager's Home: pick one of your parcels, then
/// "Run agent now" or open its Agent inbox. The manager has no parcel detail
/// screen, so this is where they reach the agent; the landowner has the same
/// panel on each parcel's Overview.
class AgentScreen extends StatefulWidget {
  const AgentScreen({super.key});

  @override
  State<AgentScreen> createState() => _AgentScreenState();
}

class _AgentScreenState extends State<AgentScreen> {
  String? _parcelId;

  @override
  Widget build(BuildContext context) {
    final parcels = context.watch<AppState>().parcelChoices;
    final selected = parcels.where((p) => p.id == _parcelId).firstOrNull ?? parcels.firstOrNull;

    return Scaffold(
      backgroundColor: MColors.page,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(MShape.gutter, 8, MShape.gutter, 8),
              child: Row(children: [
                MIconButton(
                  icon: Icons.arrow_back_rounded,
                  tooltip: 'Back',
                  onTap: () => Navigator.of(context).maybePop(),
                ),
                const SizedBox(width: 12),
                Expanded(child: Text('AI farm agent', style: MText.pageTitle())),
              ]),
            ),
            Expanded(
              child: ListView(
                padding: mPagePadding,
                children: [
                  if (selected == null)
                    const MEmptyState(
                      icon: Icons.eco_outlined,
                      compact: true,
                      message: 'No parcels assigned to you yet. Your landowner will add you to one.',
                    )
                  else ...[
                    if (parcels.length > 1)
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(children: [
                          for (final p in parcels) ...[
                            MChoiceChip(
                              label: p.name,
                              icon: Icons.eco_outlined,
                              selected: p.id == selected.id,
                              onTap: () => setState(() => _parcelId = p.id),
                            ),
                            const SizedBox(width: 8),
                          ],
                        ]),
                      ),
                    AgentPanel(key: ValueKey(selected.id), parcelId: selected.id, parcelName: selected.name),
                    MSecondaryButton(
                      label: 'All parcels\' inbox',
                      icon: Icons.all_inbox_outlined,
                      onTap: () => Navigator.of(context)
                          .push(MaterialPageRoute(builder: (_) => const AgentInboxScreen())),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
