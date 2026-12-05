import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/finance_model.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import '../widgets/common.dart' show showToast;
import '../widgets/manager_ui.dart';

/// Allocate a season's budget to a parcel, or change one (FR7.3).
///
/// Before this screen a budget could only be set as a side effect of assigning a
/// manager. Spend, pending and utilisation are never computed here: after saving
/// the screen shows the budget exactly as `GET /finance/budgets` derives it from
/// approved expenses.
///
/// Editing changes the amount and the alert threshold only. Parcel and season
/// are what expenses are already counted against, and the API does not move them.
class BudgetEditorScreen extends StatefulWidget {
  /// The budget to edit, or null to allocate a new one.
  final BudgetModel? budget;

  /// Preselects the parcel when allocating from a parcel's own screen.
  final String? parcelId;

  const BudgetEditorScreen({super.key, this.budget, this.parcelId});

  @override
  State<BudgetEditorScreen> createState() => _BudgetEditorScreenState();
}

/// The cropping season today, as the server names it (`currentSeason` in
/// finance.service.js): Rabi spans October to March, Kharif April to September,
/// in Pakistan time. Only a suggestion — the field stays free text.
String suggestedSeason([DateTime? now]) {
  final pk = (now ?? DateTime.now()).toUtc().add(const Duration(hours: 5));
  if (pk.month >= 4 && pk.month <= 9) return 'Kharif ${pk.year}';
  final start = pk.month >= 10 ? pk.year : pk.year - 1;
  return 'Rabi $start-${'${start + 1}'.substring(2)}';
}

class _BudgetEditorScreenState extends State<BudgetEditorScreen> {
  late final season = TextEditingController(text: widget.budget?.season ?? suggestedSeason());
  late final amount = TextEditingController(
      text: widget.budget == null ? '' : '${widget.budget!.amountPkr.round()}');
  late final threshold =
      TextEditingController(text: '${widget.budget?.alertThresholdPct ?? 80}');

  late String? parcelId = widget.budget?.parcelId ?? widget.parcelId;

  bool _saving = false;
  String? _error;
  Map<String, String> _fieldErrors = const {};

  /// The existing budget the server named when this one clashed with it (409).
  String? _clashingBudgetId;

  /// The budget as the server reports it after the last save.
  BudgetModel? _saved;

  bool get _editing => widget.budget != null;

  @override
  void initState() {
    super.initState();
    final choices = context.read<AppState>().parcelChoices;
    parcelId ??= choices.length == 1 ? choices.first.id : null;
  }

  @override
  void dispose() {
    season.dispose();
    amount.dispose();
    threshold.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final app = context.read<AppState>();
    final value = double.tryParse(amount.text.trim().replaceAll(',', ''));
    final pct = int.tryParse(threshold.text.trim());
    final errors = <String, String>{
      if (!_editing && parcelId == null) 'parcelId': 'Pick the parcel this budget is for',
      if (!_editing && season.text.trim().isEmpty) 'season': 'Name the season, e.g. Rabi 2026-27',
      if (value == null || value <= 0) 'amountPkr': 'Enter the budget in rupees',
      if (pct == null || pct < 1 || pct > 100) 'alertThresholdPct': 'Between 1 and 100',
    };
    if (errors.isNotEmpty) {
      setState(() { _fieldErrors = errors; _error = null; });
      return;
    }

    setState(() { _saving = true; _error = null; _fieldErrors = const {}; _clashingBudgetId = null; });
    try {
      final saved = _editing
          ? await app.updateBudget(widget.budget!.id, amountPkr: value, alertThresholdPct: pct)
          : await app.setBudget(
              parcelId: parcelId!,
              season: season.text.trim(),
              amountPkr: value!,
              alertThresholdPct: pct!,
            );
      if (!mounted) return;
      setState(() => _saved = saved);
      showToast(context, _editing ? 'Budget updated' : 'Budget allocated');
    } on AppException catch (e) {
      if (!mounted) return;
      final fields = <String, String>{
        for (final f in ['parcelId', 'season', 'amountPkr', 'alertThresholdPct'])
          if (e.errorFor(f) != null) f: e.errorFor(f)!,
      };
      setState(() {
        _fieldErrors = fields;
        _error = fields.isEmpty ? e.message : null;
        _clashingBudgetId = e.statusCode == 409 ? e.details['budgetId'] as String? : null;
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _editClashing() {
    final existing = context.read<AppState>().budgetById(_clashingBudgetId!);
    if (existing == null) return;
    Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => BudgetEditorScreen(budget: existing)));
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final choices = app.parcelChoices;
    final b = widget.budget;

    return MPage(
      title: _editing ? 'Edit budget' : 'New budget',
      bottom: MPrimaryButton(
        label: _editing ? 'Save changes' : 'Allocate budget',
        icon: Icons.check_rounded,
        loading: _saving,
        onTap: _saving ? null : _save,
      ),
      children: [
        if (_editing)
          MCard(
            color: MColors.leafWash,
            child: Row(children: [
              const MIconBadge(Icons.layers_rounded, tone: MTone(MColors.card, MColors.forest)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(b!.parcelName ?? 'Parcel', style: MText.cardTitle()),
                  Text(b.season, style: MText.secondary(color: MColors.forest, weight: FontWeight.w500)),
                ]),
              ),
            ]),
          ),
        if (!_editing)
          MFormSection(
            number: 1,
            title: 'Parcel and season',
            children: [
              if (choices.isEmpty)
                const MBanner('Add a parcel first — a budget belongs to one.', icon: Icons.layers_outlined)
              else
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const MFieldLabel('Parcel', required: true),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final c in choices)
                        MChoiceChip(
                          label: c.name,
                          icon: Icons.layers_outlined,
                          selected: parcelId == c.id,
                          onTap: () => setState(() => parcelId = c.id),
                        ),
                    ],
                  ),
                  if (_fieldErrors['parcelId'] != null) ...[
                    const SizedBox(height: 6),
                    Text(_fieldErrors['parcelId']!, style: MText.secondary(color: MColors.clay)),
                  ],
                ]),
              MTextField(
                label: 'Season',
                hint: 'Rabi 2026-27',
                controller: season,
                error: _fieldErrors['season'],
              ),
            ],
          ),
        MFormSection(
          number: _editing ? null : 2,
          title: 'Amount and alert',
          children: [
            MTextField(
              label: 'Budget (PKR)',
              hint: '250000',
              controller: amount,
              keyboardType: TextInputType.number,
              error: _fieldErrors['amountPkr'],
            ),
            MTextField(
              label: 'Alert at (% used)',
              hint: '80',
              controller: threshold,
              keyboardType: TextInputType.number,
              error: _fieldErrors['alertThresholdPct'],
            ),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Icon(Icons.notifications_active_outlined, size: 18, color: MColors.brassDeep),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                    'You are warned, and asked to confirm, on the approval that takes '
                    'spending past this share of the budget.',
                    style: MText.secondary()),
              ),
            ]),
          ],
        ),
        if (_error != null)
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            MBanner(_error!, kind: MBannerKind.error),
            if (_clashingBudgetId != null && app.budgetById(_clashingBudgetId!) != null) ...[
              const SizedBox(height: 10),
              MSecondaryButton(
                label: 'Edit that budget',
                icon: Icons.edit_rounded,
                color: MColors.forest,
                onTap: _editClashing,
              ),
            ],
          ]),
        if (_saved != null) _Figures(budget: _saved!),
      ],
    );
  }
}

/// The saved budget as the server reports it. Every figure here is the API's.
class _Figures extends StatelessWidget {
  final BudgetModel budget;
  const _Figures({required this.budget});

  @override
  Widget build(BuildContext context) {
    Widget row(IconData icon, String label, String value) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            children: [
              Icon(icon, size: 18, color: MColors.forest),
              const SizedBox(width: 10),
              Expanded(child: Text(label, style: MText.secondary())),
              Text(value, style: MText.body(weight: FontWeight.w700)),
            ],
          ),
        );

    return MCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MPill('Saved · ${budget.season}', tone: MTone.leaf, icon: Icons.check_rounded),
          const SizedBox(height: 10),
          row(Icons.account_balance_wallet_outlined, 'Allocated', money(budget.amountPkr.round())),
          row(Icons.payments_outlined, 'Spent (approved)', money(budget.spentPkr.round())),
          row(Icons.schedule_rounded, 'Awaiting approval', money(budget.pendingPkr.round())),
          row(Icons.savings_outlined, 'Remaining', money(budget.remainingPkr.round())),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(child: MProgressBar(budget.utilisationPct / 100, budget: true)),
              const SizedBox(width: 12),
              Text('${budget.utilisationPct}%', style: MText.body(color: MColors.forest, weight: FontWeight.w700)),
            ],
          ),
          const SizedBox(height: 8),
          Text(
              'Alert at ${budget.alertThresholdPct}%'
              '${budget.projectedPct > budget.utilisationPct ? ' — ${budget.projectedPct}% if everything pending is approved' : ''}',
              style: MText.secondary()),
        ],
      ),
    );
  }
}
