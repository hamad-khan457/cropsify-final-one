import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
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
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            SubScreenHeader(
              title: budget.name,
              subtitle: parcel == null ? null : '${parcel.loc} — ${parcel.crop}',
              trailing: editable == null
                  ? null
                  : IconButton(
                      tooltip: 'Edit budget',
                      icon: const Icon(Icons.edit_outlined, size: 18, color: AppColors.forest),
                      onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => BudgetEditorScreen(budget: editable))),
                    ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                children: [
                  if (parcel != null)
                    // `grid-template-columns:1fr 1fr 1fr;gap:1px;background:line;
                    // border:1px solid line` — the padding draws the outer rule.
                    Container(
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(color: AppColors.line, borderRadius: context.corners.br),
                      padding: const EdgeInsets.all(1),
                      child: IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(child: _fact('Acres', '${parcel.acres}')),
                            const SizedBox(width: 1),
                            Expanded(child: _fact('Soil', parcel.soil)),
                            const SizedBox(width: 1),
                            Expanded(child: _fact('Status', parcel.status.label)),
                          ],
                        ),
                      ),
                    ),
                  Container(
                    padding: const EdgeInsets.symmetric(vertical: 20),
                    margin: const EdgeInsets.only(top: 18),
                    decoration: const BoxDecoration(
                      border: Border(
                        top: BorderSide(color: AppColors.ink),
                        bottom: BorderSide(color: AppColors.line),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('SPENT OF ${money(budget.cap).toUpperCase()}',
                            style: AppText.kicker(size: 8.5, letterSpacing: .18)),
                        const SizedBox(height: 8),
                        Text(money(budget.spent),
                            style: AppText.serif(size: 36, color: AppColors.forest, height: 1)),
                        const SizedBox(height: 16),
                        Row(
                          children: [
                            Expanded(
                              child: ProgressLine(
                                pct: budget.pct / 100,
                                color: budget.color,
                                track: const Color(0xFFE7E1D3),
                                thickness: 2,
                              ),
                            ),
                            const SizedBox(width: 14),
                            Text('${budget.pct}%', style: AppText.serif(size: 16, color: budget.color)),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Text('${money(budget.cap - budget.spent)} remaining',
                            style: AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400)),
                      ],
                    ),
                  ),
                  const SizedBox(height: 22),
                  const SectionHeaderRow(title: 'Expenses'),
                  const SizedBox(height: 4),
                  ...expenses.map((x) => Container(
                        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 2),
                        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(x.cat.toUpperCase(),
                                      style: AppText.kicker(
                                          color: AppColors.brass, size: 8.5, letterSpacing: .18)),
                                  const SizedBox(height: 5),
                                  Text(x.title, style: AppText.serif(size: 18, height: 1.25)),
                                  const SizedBox(height: 6),
                                  Text('${x.status} — ${x.date}'.toUpperCase(),
                                      style: AppText.kicker(
                                          color: x.status == 'Approved' ? AppColors.moss : AppColors.amber,
                                          size: 8.5,
                                          letterSpacing: .14)),
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            Text(money(x.amount), style: AppText.serif(size: 17)),
                          ],
                        ),
                      )),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _fact(String label, String value) {
    return Container(
      color: AppColors.card,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Kicker(label, size: 8, track: .14),
          const SizedBox(height: 4),
          Text(value, style: AppText.serif(size: 20, height: 1.2)),
        ],
      ),
    );
  }
}
