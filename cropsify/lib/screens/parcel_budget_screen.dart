import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import '../widgets/manager_ui.dart';
import 'budget_editor_screen.dart';

/// Budget detail for one parcel: its physical facts, how much of the cap is
/// committed, and every expense booked against it this season.
///
/// The parcel and the expense list used to be looked up in `SampleData` by
/// parcel *name*, so this screen showed invented spending under a real budget's
/// heading. Both now come from [AppState], joined on `parcelId` — two parcels can
/// share a name, and a name match would file one owner's money against the wrong
/// field.
class ParcelBudgetScreen extends StatelessWidget {
  final BudgetLine budget;
  const ParcelBudgetScreen({super.key, required this.budget});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    // The live row when there is one, so an edit made from here shows on return.
    final budget = (this.budget.budgetId.isEmpty
            ? null
            : app.budgetById(this.budget.budgetId)?.toBudgetLine()) ??
        this.budget;

    final matches = app.parcels.where((p) =>
        budget.parcelId.isNotEmpty ? p.id == budget.parcelId : p.name == budget.name);
    final parcel = matches.isEmpty ? null : matches.first;

    // Expenses carry a parcel name, not an id, so this matches on the parcel the
    // budget resolved to rather than on the budget's own label.
    final parcelName = parcel?.name ?? budget.name;
    final expenses = app.expenses.where((e) => e.parcel == parcelName).toList();

    // Only the landowner allocates money; the server would refuse anyone else.
    final editable = app.role == 'landowner' && budget.budgetId.isNotEmpty
        ? app.budgetById(budget.budgetId)
        : null;
    final over = budget.spent > budget.cap;
    return MPage(
      title: budget.name,
      actions: [
        if (editable != null)
          MIconButton(
            icon: Icons.edit_rounded,
            tooltip: 'Edit budget',
            tone: MTone.leaf,
            onTap: () => Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => BudgetEditorScreen(budget: editable))),
          ),
      ],
      children: [
        if (parcel != null)
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _fact(Icons.crop_free_rounded, 'Acres', '${parcel.acres}'),
            const SizedBox(width: 10),
            _fact(Icons.grass_rounded, 'Soil', parcel.soil),
            const SizedBox(width: 10),
            _fact(Icons.flag_rounded, 'Status', parcel.status.label),
          ]),

        // Spent against the cap, on the green card.
        MCard(
          color: MColors.hero,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              const MPill('Spent', tone: MTone(Color(0x24FFFFFF), Colors.white), icon: Icons.payments_outlined),
              const SizedBox(width: 8),
              Expanded(
                child: Text('${budget.pct}% of ${money(budget.cap)}',
                    textAlign: TextAlign.end,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MText.secondary(color: MColors.heroText, weight: FontWeight.w600)),
              ),
            ]),
            const SizedBox(height: 12),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(money(budget.spent), style: MText.figure(size: 34, color: Colors.white)),
            ),
            const SizedBox(height: 14),
            ClipRRect(
              borderRadius: MShape.r(999),
              child: LinearProgressIndicator(
                value: (budget.pct / 100).clamp(0.0, 1.0),
                minHeight: 8,
                backgroundColor: const Color(0x24FFFFFF),
                color: over || budget.pct > 90 ? const Color(0xFFF2A68F) : const Color(0xFF9FE0B5),
              ),
            ),
            const SizedBox(height: 10),
            Text(
                over
                    ? '${money(budget.spent - budget.cap)} over budget'
                    : '${money(budget.cap - budget.spent)} remaining',
                style: MText.body(color: Colors.white, weight: FontWeight.w600)),
          ]),
        ),

        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          MSectionLabel('Expenses · ${expenses.length}', strong: true),
          const SizedBox(height: 8),
          if (expenses.isEmpty)
            const MEmptyState(
              icon: Icons.receipt_long_outlined,
              compact: true,
              message: 'No expenses booked against this parcel yet.',
            ),
          for (final x in expenses) ...[
            MCard(
              radius: MShape.tile,
              padding: const EdgeInsets.all(14),
              child: Row(children: [
                const MIconBadge(Icons.receipt_long_outlined, size: 40, tone: MTone.brass),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(x.title, style: MText.body(weight: FontWeight.w600).copyWith(fontSize: 15)),
                    const SizedBox(height: 6),
                    Wrap(spacing: 6, runSpacing: 6, children: [
                      MPill(x.cat, tone: MTone.neutral),
                      MPill(x.status, tone: x.status == 'Approved' ? MTone.leaf : MTone.amber),
                    ]),
                    const SizedBox(height: 4),
                    Text(x.date, style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
                  ]),
                ),
                const SizedBox(width: 8),
                Text(money(x.amount), style: MText.body(weight: FontWeight.w700)),
              ]),
            ),
            const SizedBox(height: 10),
          ],
        ]),
      ],
    );
  }

  Widget _fact(IconData icon, String label, String value) {
    return Expanded(
      child: MCard(
        radius: MShape.tile,
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          MIconBadge(icon, size: 32),
          const SizedBox(height: 8),
          Text(label, style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
          Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: MText.body(weight: FontWeight.w700)),
        ]),
      ),
    );
  }
}
