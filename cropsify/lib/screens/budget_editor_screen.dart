import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/finance_model.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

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

    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            SubScreenHeader(
              title: _editing ? 'Edit budget' : 'New budget',
              subtitle: _editing ? '${b!.parcelName ?? ''} — ${b.season}' : null,
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 14, 22, 20),
                children: [
                  if (!_editing) ...[
                    const FieldLabel('Parcel'),
                    const SizedBox(height: 10),
                    if (choices.isEmpty)
                      Text('Add a parcel first — a budget belongs to one.',
                          style: AppText.sans(
                              size: 12, color: AppColors.faint, weight: FontWeight.w400))
                    else
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: choices
                            .map((c) => _chip(c.name, parcelId == c.id,
                                () => setState(() => parcelId = c.id)))
                            .toList(),
                      ),
                    if (_fieldErrors['parcelId'] != null) ...[
                      const SizedBox(height: 7),
                      Text(_fieldErrors['parcelId']!,
                          style: AppText.sans(
                              size: 11.5, color: AppColors.clay, weight: FontWeight.w500)),
                    ],
                    const SizedBox(height: 22),
                    UnderlineField(
                      label: 'Season',
                      hint: 'Rabi 2026-27',
                      controller: season,
                      error: _fieldErrors['season'],
                    ),
                    const SizedBox(height: 22),
                  ],
                  UnderlineField(
                    label: 'Budget (PKR)',
                    hint: '250000',
                    controller: amount,
                    keyboardType: TextInputType.number,
                    error: _fieldErrors['amountPkr'],
                  ),
                  const SizedBox(height: 22),
                  UnderlineField(
                    label: 'Alert at (% used)',
                    hint: '80',
                    controller: threshold,
                    keyboardType: TextInputType.number,
                    error: _fieldErrors['alertThresholdPct'],
                  ),
                  const SizedBox(height: 6),
                  Text(
                      'You are warned, and asked to confirm, on the approval that '
                      'takes spending past this share of the budget.',
                      style: AppText.sans(
                          size: 11, color: AppColors.faint, weight: FontWeight.w400, height: 1.5)),
                  if (_error != null) ...[
                    const SizedBox(height: 20),
                    _notice(_error!, AppColors.clay, AppColors.clayWash),
                    if (_clashingBudgetId != null &&
                        app.budgetById(_clashingBudgetId!) != null) ...[
                      const SizedBox(height: 10),
                      OutlineActionButton(
                        label: 'Edit that budget',
                        height: 46,
                        fontSize: 9.5,
                        color: AppColors.forest,
                        onTap: _editClashing,
                      ),
                    ],
                  ],
                  if (_saved != null) ...[
                    const SizedBox(height: 24),
                    _Figures(budget: _saved!),
                  ],
                  const SizedBox(height: 28),
                  PrimaryButton(
                    label: _editing ? 'Save changes' : 'Allocate budget',
                    height: 56,
                    loading: _saving,
                    onTap: _saving ? null : _save,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _notice(String text, Color ink, Color wash) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: wash,
        border: Border.all(color: ink.withOpacity(.35)),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Text(text,
          style: AppText.sans(size: 12, color: ink, weight: FontWeight.w500, height: 1.55)),
    );
  }

  Widget _chip(String label, bool on, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: on ? AppColors.brassWash : Colors.transparent,
          border: Border.all(color: on ? AppColors.brass : AppColors.line2),
          borderRadius: BorderRadius.circular(3),
        ),
        child: Text(label,
            style: AppText.sans(
                size: 12,
                color: on ? AppColors.brassDeep : AppColors.muted,
                weight: FontWeight.w600)),
      ),
    );
  }
}

/// The saved budget as the server reports it. Every figure here is the API's.
class _Figures extends StatelessWidget {
  final BudgetModel budget;
  const _Figures({required this.budget});

  @override
  Widget build(BuildContext context) {
    final line = budget.toBudgetLine();
    Widget row(String label, String value) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(label,
                  style: AppText.sans(size: 12, color: AppColors.muted, weight: FontWeight.w400)),
              Text(value, style: AppText.serif(size: 16)),
            ],
          ),
        );

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 18),
      decoration: const BoxDecoration(
        border: Border(
          top: BorderSide(color: AppColors.ink),
          bottom: BorderSide(color: AppColors.line),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Kicker('Saved — ${budget.season}', size: 8.5, track: .18),
          const SizedBox(height: 12),
          row('Allocated', money(budget.amountPkr.round())),
          row('Spent (approved)', money(budget.spentPkr.round())),
          row('Awaiting approval', money(budget.pendingPkr.round())),
          row('Remaining', money(budget.remainingPkr.round())),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: ProgressLine(
                    pct: budget.utilisationPct / 100,
                    color: line.color,
                    track: const Color(0xFFE7E1D3),
                    thickness: 2),
              ),
              const SizedBox(width: 14),
              Text('${budget.utilisationPct}%',
                  style: AppText.serif(size: 16, color: line.color)),
            ],
          ),
          const SizedBox(height: 8),
          Text(
              'Alert at ${budget.alertThresholdPct}%'
              '${budget.projectedPct > budget.utilisationPct ? ' — ${budget.projectedPct}% if everything pending is approved' : ''}',
              style: AppText.sans(size: 11, color: AppColors.faint, weight: FontWeight.w400)),
        ],
      ),
    );
  }
}
