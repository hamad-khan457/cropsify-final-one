import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/manager_model.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import '../widgets/manager_ui.dart';
import '../widgets/form_fields.dart';
import '../widgets/manager_salary_field.dart';
import 'plan_limit_prompt.dart';

/// Give an existing manager access to one parcel (FR4.2), and set the budget
/// they will be working to.
///
/// Separate from an invitation: this person already has a Cropsify account, so
/// there is nothing to email them a registration link for.
///
/// Two things to decide: which parcel, and its budget. The budget is the
/// parcel's own (the one the Ledger shows, and that the manager's expenses are
/// counted against) — pre-filled when the parcel already has one, so handing it
/// to a new manager does not mean retyping it. Every manager gets the same working
/// rights, the server's default 'standard' level, so there are no permission
/// levels to understand.
///
/// A parcel has one manager; a manager may run several parcels. Picking a parcel
/// someone else manages says so, and the button becomes "Replace …" — taking a
/// parcel away from a person is never a side effect of tapping "Assign".
Future<bool> showAssignManagerSheet(BuildContext context, ManagerModel manager) async {
  final assigned = await showModalBottomSheet<bool>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (_) => _AssignSheet(manager: manager),
  );
  return assigned ?? false;
}

class _AssignSheet extends StatefulWidget {
  final ManagerModel manager;
  const _AssignSheet({required this.manager});

  @override
  State<_AssignSheet> createState() => _AssignSheetState();
}

class _AssignSheetState extends State<_AssignSheet> {
  final _budget = TextEditingController();
  final _salary = TextEditingController();
  final _salaryKey = GlobalKey<ManagerSalaryFieldState>();

  String? parcelId;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final app = context.read<AppState>();
    final choices = _available(app);
    if (choices.length == 1) _pick(app, choices.first.id);
  }

  @override
  void dispose() {
    _budget.dispose();
    _salary.dispose();
    super.dispose();
  }

  /// The landowner's parcels this manager is not on yet.
  List<ParcelChoice> _available(AppState app) {
    final held = app.myManagerEntry(widget.manager.id)?.parcelIds ?? const <String>[];
    return app.parcelChoices.where((c) => !held.contains(c.id)).toList();
  }

  void _pick(AppState app, String id) {
    parcelId = id;
    final existing = app.budgetForParcel(id);
    _budget.text = existing == null ? '' : PkrField.format(existing.amountPkr);
  }

  Future<void> _assign() async {
    if (parcelId == null) {
      setState(() => _error = 'Pick the parcel to give them');
      return;
    }
    final budget = PkrField.parse(_budget.text);
    if (budget == null) {
      setState(() => _error = 'Enter the parcel budget in rupees');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    final app = context.read<AppState>();
    try {
      await app.assignManager(
            parcelId: parcelId!,
            managerId: widget.manager.id,
            budgetPkr: budget,
            replace: app.managerOfParcel(parcelId!) != null,
            monthlySalaryPkr: ManagerSalaryField.salaryToSend(_salary, _salaryKey.suggestion),
          );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on AppException catch (e) {
      if (e.isPlanLimit && mounted) {
        await showPlanLimit(context, e);
        return;
      }
      if (e.code == 'PARCEL_HAS_MANAGER') {
        // Someone took the parcel since this list was loaded. Re-read it so the
        // sheet shows who, and the button offers the replacement explicitly.
        await app.loadMyManagers();
      }
      if (mounted) {
        setState(() => _error = e.errorFor('budgetPkr') ??
            e.errorFor('managerId') ??
            e.errorFor('parcelId') ??
            e.message);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final choices = _available(app);
    final existing = parcelId == null ? null : app.budgetForParcel(parcelId!);
    final holder = parcelId == null ? null : app.managerOfParcel(parcelId!);

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Container(
        decoration: const BoxDecoration(
          color: MColors.page,
          borderRadius: BorderRadius.vertical(top: Radius.circular(MShape.card)),
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(MShape.gutter, 12, MShape.gutter, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(color: MColors.line, borderRadius: MShape.r(2)),
                  ),
                ),
                const SizedBox(height: 14),
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const MIconBadge(Icons.add_task_rounded, size: 40),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Assign ${widget.manager.fullName}', style: MText.pageTitle()),
                      Text('A parcel has one manager; a manager can run several parcels.', style: MText.secondary()),
                    ]),
                  ),
                ]),
                mGap,
                MCard(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    const MFieldLabel('Parcel', required: true),
                    if (choices.isEmpty)
                      Text(
                          app.parcelChoices.isEmpty
                              ? 'You have no parcels to assign yet.'
                              : '${widget.manager.fullName} already manages all of your parcels.',
                          style: MText.secondary())
                    else
                      Wrap(spacing: 8, runSpacing: 8, children: [
                        for (final c in choices)
                          MChoiceChip(
                            label: c.name,
                            icon: Icons.layers_outlined,
                            selected: parcelId == c.id,
                            onTap: () => setState(() => _pick(app, c.id)),
                          ),
                      ]),
                    if (holder != null) ...[
                      const SizedBox(height: 12),
                      MBanner(
                          '${holder.manager.fullName} manages this parcel now. Assigning ${widget.manager.fullName} '
                          'replaces them — ${holder.manager.fullName} loses access to it. Their past tasks and '
                          'expenses stay on record.',
                          kind: MBannerKind.warning),
                    ],
                  ]),
                ),
                mGap,
                MCard(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    const MFieldLabel('Parcel budget'),
                    Text(
                        existing == null
                            ? "This season's budget for the parcel. Expenses they submit are counted against it, "
                                'and you are alerted when 80% is spent.'
                            : "The parcel's ${existing.season} budget. Change it here if their arrival changes the plan.",
                        style: MText.secondary()),
                    const SizedBox(height: 8),
                    PkrField(controller: _budget, hint: '150,000'),
                    const SizedBox(height: 14),
                    ManagerSalaryField(key: _salaryKey, parcelId: parcelId, controller: _salary),
                  ]),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  MBanner(_error!, kind: MBannerKind.error),
                ],
                mGap,
                MPrimaryButton(
                  label: holder == null ? 'Assign' : 'Replace ${holder.manager.fullName}',
                  icon: Icons.check_rounded,
                  loading: _saving,
                  onTap: _saving || choices.isEmpty ? null : _assign,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
