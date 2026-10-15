import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/manager_model.dart';
import '../data/models/manager_pay_model.dart';
import '../data/models/task_model.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/form_fields.dart';
import 'manager_performance_screen.dart';
import 'task_review_screen.dart';

/// One manager on one parcel, as the landowner manages them: salary, what is
/// owed and paid, their recent tasks, their monthly reviews — and removing them
/// once they have been paid.
///
/// Every money figure is the server's (`GET /managers/assignments/:id/pay`). A
/// day's salary counts once the day is over, so a manager assigned this morning
/// is owed nothing yet. While anything is owed, "Remove" becomes "Pay & remove":
/// the server refuses to remove an unpaid manager, and settles and removes in one
/// step when asked to.
class ParcelManagerScreen extends StatefulWidget {
  final ManagerModel manager;
  final String assignmentId;
  final String parcelId;
  final String parcelName;

  const ParcelManagerScreen({
    super.key,
    required this.manager,
    required this.assignmentId,
    required this.parcelId,
    required this.parcelName,
  });

  @override
  State<ParcelManagerScreen> createState() => _ParcelManagerScreenState();
}

class _ParcelManagerScreenState extends State<ParcelManagerScreen> {
  ManagerPay? pay;
  ManagerPerformance? perf;
  List<ManagerReview>? reviews;
  List<TaskModel>? tasks;
  String? error;
  bool loading = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final app = context.read<AppState>();
    setState(() {
      loading = true;
      error = null;
    });
    try {
      // Pay is the one that matters; the others degrade to "could not load".
      final p = await app.managerPay(widget.assignmentId);
      if (mounted) setState(() => pay = p);
    } on AppException catch (e) {
      if (mounted) setState(() => error = e.message);
    }
    await Future.wait([
      _try(() async => perf = await app.managerPerformance(widget.manager.id, parcelId: widget.parcelId)),
      _try(() async => reviews = await app.managerReviews(widget.manager.id, parcelId: widget.parcelId)),
      _try(() async => tasks = await app.managerTasksOnParcel(widget.manager.id, widget.parcelId)),
    ]);
    if (mounted) setState(() => loading = false);
  }

  Future<void> _try(Future<void> Function() f) async {
    try {
      await f();
    } on AppException {
      // Shown as an empty section with a note rather than failing the screen.
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.manager;
    final p = pay;
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            SubScreenHeader(
              title: 'Manager',
              subtitle: widget.parcelName.toUpperCase(),
              onBack: () => Navigator.of(context).maybePop(),
              trailing: loading
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.forest))
                  : null,
            ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _load,
                color: AppColors.forest,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                  physics: const AlwaysScrollableScrollPhysics(),
                  children: [
                    _header(m, p),
                    const SizedBox(height: 22),
                    _stats(p),
                    const SizedBox(height: 16),
                    if (error != null) ErrorNotice(error!),
                    if (p != null) ...[
                      _owedBand(p),
                      const SizedBox(height: 10),
                      if (p.isActive) ...[
                        PrimaryButton(
                          label: 'Record payment',
                          height: 50,
                          onTap: p.isOwed ? () => _recordPayment(p) : null,
                        ),
                        const SizedBox(height: 8),
                        OutlineActionButton(
                          label: p.salary == null ? 'Set salary' : 'Change salary',
                          height: 48,
                          color: AppColors.forest,
                          borderColor: const Color(0xFFCFC7B6),
                          onTap: () => _changeSalary(p),
                        ),
                      ],
                      const SizedBox(height: 24),
                      SectionHeaderRow(title: 'Payments', titleSize: 20,
                          trailing: Kicker('${p.payments.where((x) => !x.isVoided).length} RECORDED', size: 8.5)),
                      if (p.payments.isEmpty) _note('No payments recorded yet.'),
                      for (final pm in p.payments) _paymentRow(p, pm),
                      if (p.rates.length > 1) ...[
                        const SizedBox(height: 24),
                        const SectionHeaderRow(title: 'Salary history', titleSize: 20),
                        for (final r in p.rates) _rateRow(r),
                      ],
                    ],
                    const SizedBox(height: 24),
                    const SectionHeaderRow(title: 'Recent tasks', titleSize: 20),
                    if (tasks == null && !loading) _note('Could not load their tasks.'),
                    if (tasks != null && tasks!.isEmpty) _note('No tasks given to them on this parcel yet.'),
                    for (final t in tasks ?? const <TaskModel>[]) _taskRow(t),
                    const SizedBox(height: 24),
                    SectionHeaderRow(
                      title: 'Reviews',
                      titleSize: 20,
                      trailing: InkWell(
                        onTap: () => Navigator.of(context)
                            .push(MaterialPageRoute(builder: (_) => ManagerPerformanceScreen(manager: m)))
                            .then((_) => _load()),
                        child: const Kicker('RATE · SCORECARD →', size: 8.5, color: AppColors.brass),
                      ),
                    ),
                    if (reviews != null && reviews!.isEmpty)
                      _note('Not rated yet. Rate them once a month — it feeds their score.'),
                    for (final r in reviews ?? const <ManagerReview>[]) _reviewRow(r),
                    if (p != null && p.isActive) ...[
                      const SizedBox(height: 30),
                      OutlineActionButton(
                        label: p.isOwed ? 'Pay ${money(p.owedPkr.round())} & remove' : 'Remove from parcel',
                        height: 52,
                        color: AppColors.clay,
                        borderColor: AppColors.clay.withOpacity(.45),
                        onTap: () => _remove(p),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        p.isOwed
                            ? 'A manager is paid before they are removed. This records the final '
                                'payment of ${money(p.owedPkr.round())} and removes their access in one step.'
                            : 'Nothing is owed. Their past tasks, payments and reviews stay on record.',
                        style: AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400, height: 1.5),
                      ),
                    ],
                    if (p != null && !p.isActive)
                      _note('No longer manages this parcel'
                          '${p.revokedAt != null ? ' (since ${_day(p.revokedAt!)})' : ''}.'),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Sections ────────────────────────────────────────────────────────────────

  Widget _header(ManagerModel m, ManagerPay? p) => Row(children: [
        Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: AppColors.brass)),
          child: Center(child: Text(m.initials, style: AppText.serif(size: 16))),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(m.fullName, style: AppText.serif(size: 24, height: 1.15)),
            const SizedBox(height: 4),
            Kicker(
              [
                if (p?.assignedAt != null) 'Managing since ${_day(p!.assignedAt!)}',
                if ((p?.managerPhone ?? m.phone) != null) (p?.managerPhone ?? m.phone)!,
              ].join(' — '),
              size: 9.5,
            ),
          ]),
        ),
      ]);

  Widget _stats(ManagerPay? p) {
    final stars = perf?.avgStars ?? widget.manager.avgRating;
    final done = perf == null ? '—' : '${perf!.tasksApproved}/${perf!.tasksTotal}';
    return Container(
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: AppColors.ink), bottom: BorderSide(color: AppColors.line)),
      ),
      child: Row(children: [
        _stat(stars == null ? '—' : '${stars.toStringAsFixed(1)} ★', 'Rating', AppColors.brass, right: true),
        _stat(done, 'Tasks done', AppColors.ink, right: true),
        _stat(p?.salary == null ? '—' : _short(p!.salary!.monthlyPkr), 'Salary / month', AppColors.moss),
      ]),
    );
  }

  Widget _owedBand(ManagerPay p) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
        decoration: const BoxDecoration(color: AppColors.forest),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('OWED NOW', style: AppText.kicker(color: AppColors.brass, size: 8.5)),
              const SizedBox(height: 4),
              Text(
                p.salary == null
                    ? 'No salary set yet — tap Change salary.'
                    : 'Earned ${money(p.earnedPkr.round())} · paid ${money(p.paidPkr.round())}'
                        '\n${p.salary!.fromScale ? 'Admin scale' : 'Set by you'}'
                        '${p.areaAcres != null ? ' · ${p.areaAcres!.toStringAsFixed(1)} acres' : ''}',
                style: AppText.sans(size: 11, color: const Color(0xFFC7CFC3), weight: FontWeight.w400, height: 1.45),
              ),
            ]),
          ),
          Text(money(p.owedPkr.round()), style: AppText.serif(size: 26, color: AppColors.cream)),
        ]),
      );

  Widget _paymentRow(ManagerPay p, SalaryPayment pm) {
    final struck = pm.isVoided ? TextDecoration.lineThrough : null;
    return InkWell(
      onLongPress: pm.isVoided || !p.isActive ? null : () => _voidPayment(p, pm),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                [
                  if (pm.paidOn != null) _day(pm.paidOn!),
                  pm.methodLabel,
                  if (pm.isSettlement) 'final settlement',
                  if (pm.receiptAttachmentId != null) 'receipt',
                ].join(' · '),
                style: AppText.sans(size: 12.5, weight: FontWeight.w600).copyWith(decoration: struck),
              ),
              if (pm.isVoided)
                Text('Voided: ${pm.voidReason ?? ''}',
                    style: AppText.sans(size: 11, color: AppColors.clay, weight: FontWeight.w400))
              else if (pm.note != null)
                Text(pm.note!, style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400)),
            ]),
          ),
          Text(money(pm.amountPkr.round()),
              style: AppText.serif(size: 17, color: pm.isVoided ? AppColors.faint : AppColors.ink)
                  .copyWith(decoration: struck)),
        ]),
      ),
    );
  }

  Widget _rateRow(SalaryRate r) => Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
        child: Row(children: [
          Expanded(
            child: Text(
              [
                if (r.effectiveFrom != null) 'From ${_day(r.effectiveFrom!)}',
                r.basis == 'scale' ? 'admin scale' : (r.reason ?? 'set by landowner'),
              ].join(' · '),
              style: AppText.sans(size: 11.5, color: AppColors.body, weight: FontWeight.w400, height: 1.4),
            ),
          ),
          Text(money(r.monthlyPkr.round()), style: AppText.sans(size: 12.5, weight: FontWeight.w600)),
        ]),
      );

  Widget _taskRow(TaskModel t) => InkWell(
        onTap: () => Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => TaskReviewScreen(task: t.toTaskItem()))),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(t.title, style: AppText.sans(size: 13, weight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(
                  [
                    if (t.createdAt != null) 'Given ${_day(t.createdAt!)}',
                    if (t.dueAt != null) 'due ${_day(t.dueAt!)}',
                  ].join(' · '),
                  style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400),
                ),
              ]),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              color: _statusWash(t.status),
              child: Text(t.status.replaceAll('_', ' ').toUpperCase(),
                  style: AppText.kicker(color: _statusInk(t.status), size: 8, letterSpacing: .1)),
            ),
          ]),
        ),
      );

  Widget _reviewRow(ManagerReview r) => Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Text('★' * r.stars + '☆' * (5 - r.stars).clamp(0, 5),
                style: AppText.sans(size: 15, color: AppColors.brass)),
            const Spacer(),
            if (r.month != null) Kicker(_month(r.month!), size: 8.5),
          ]),
          if (r.note != null && r.note!.trim().isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(r.note!, style: AppText.sans(size: 12, color: AppColors.body, weight: FontWeight.w400, height: 1.45)),
          ],
        ]),
      );

  // ── Actions ─────────────────────────────────────────────────────────────────

  Future<void> _recordPayment(ManagerPay p) async {
    final done = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.paper,
      builder: (_) => _PaymentSheet(pay: p, settle: false),
    );
    if (done == true) _load();
  }

  Future<void> _changeSalary(ManagerPay p) async {
    final done = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.paper,
      builder: (_) => _SalarySheet(pay: p),
    );
    if (done == true) _load();
  }

  Future<void> _remove(ManagerPay p) async {
    if (p.isOwed) {
      final done = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        backgroundColor: AppColors.paper,
        builder: (_) => _PaymentSheet(pay: p, settle: true),
      );
      if (done == true && mounted) Navigator.of(context).pop(true);
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Remove ${p.managerName}?'),
        content: Text('They lose access to ${p.parcelName}. Their past tasks, payments and reviews stay on record.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Remove')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await context.read<AppState>().removeManager(p.assignmentId);
      if (mounted) Navigator.of(context).pop(true);
    } on AppException catch (e) {
      // Earned more since the screen loaded (a day ended): reload shows Pay & remove.
      if (mounted) showToast(context, e.message);
      _load();
    }
  }

  Future<void> _voidPayment(ManagerPay p, SalaryPayment pm) async {
    final reason = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Void ${money(pm.amountPkr.round())}?'),
        content: TextField(
          controller: reason,
          decoration: const InputDecoration(hintText: 'Why? e.g. entered twice'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Void')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await context.read<AppState>().voidManagerPayment(p.assignmentId, pm.id, reason.text);
      _load();
    } on AppException catch (e) {
      if (mounted) showToast(context, e.errorFor('reason') ?? e.message);
    } finally {
      reason.dispose();
    }
  }

  // ── Small pieces ────────────────────────────────────────────────────────────

  Widget _stat(String value, String label, Color color, {bool right = false}) => Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 16),
          decoration: right ? const BoxDecoration(border: Border(right: BorderSide(color: AppColors.line))) : null,
          alignment: Alignment.center,
          child: Column(children: [
            FittedBox(fit: BoxFit.scaleDown, child: Text(value, style: AppText.serif(size: 22, color: color))),
            const SizedBox(height: 5),
            Kicker(label, size: 8),
          ]),
        ),
      );

  Widget _note(String text) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Text(text, style: AppText.sans(size: 12, color: AppColors.faint, weight: FontWeight.w400, height: 1.5)),
      );

  Color _statusInk(String s) => switch (s) {
        'approved' => AppColors.moss,
        'rejected' || 'cancelled' => AppColors.clay,
        'submitted' => AppColors.slate,
        _ => AppColors.amber,
      };

  Color _statusWash(String s) => switch (s) {
        'approved' => AppColors.linen,
        'rejected' || 'cancelled' => AppColors.clayWash,
        'submitted' => AppColors.slateWash,
        _ => AppColors.amberWash,
      };
}

// ── Sheets ────────────────────────────────────────────────────────────────────

const _methods = <(String, String)>[
  ('cash', 'Cash'),
  ('bank', 'Bank'),
  ('mobile_wallet', 'JazzCash / Easypaisa'),
  ('other', 'Other'),
];

/// Record a payment, or (with [settle]) pay what is owed and remove the manager.
/// When settling, the amount is not typed: the server pays exactly what it owes.
class _PaymentSheet extends StatefulWidget {
  final ManagerPay pay;
  final bool settle;
  const _PaymentSheet({required this.pay, required this.settle});

  @override
  State<_PaymentSheet> createState() => _PaymentSheetState();
}

class _PaymentSheetState extends State<_PaymentSheet> {
  late final _amount = TextEditingController(text: PkrField.format(widget.pay.owedPkr));
  final _note = TextEditingController();
  final _picker = ImagePicker();
  String method = 'cash';
  String? receiptPath;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _pickReceipt() async {
    try {
      final file = await _picker.pickImage(source: ImageSource.camera, maxWidth: 1600, imageQuality: 85);
      if (file != null && mounted) setState(() => receiptPath = file.path);
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not open the camera. $e');
    }
  }

  Future<void> _save() async {
    final app = context.read<AppState>();
    final amount = PkrField.parse(_amount.text);
    if (!widget.settle && amount == null) {
      setState(() => _error = 'Enter the amount paid');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      if (widget.settle) {
        await app.settleManager(widget.pay.assignmentId,
            method: method, note: _note.text, receiptPath: receiptPath);
      } else {
        await app.recordManagerPayment(widget.pay.assignmentId,
            amountPkr: amount!, method: method, note: _note.text, receiptPath: receiptPath);
      }
      if (mounted) Navigator.of(context).pop(true);
    } on AppException catch (e) {
      if (mounted) setState(() => _error = e.errorFor('amountPkr') ?? e.errorFor('receiptAttachmentId') ?? e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.pay;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(22, 20, 22, 24),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(widget.settle ? 'Pay & remove ${p.managerName}' : 'Record a payment', style: AppText.serif(size: 24)),
            const SizedBox(height: 6),
            FieldHelp(widget.settle
                ? 'Records the final payment of ${money(p.owedPkr.round())} — everything earned up to yesterday — '
                    'and removes their access to ${p.parcelName}.'
                : '${money(p.owedPkr.round())} is owed. Record what you actually handed over; '
                    'it cannot be more than what is owed.'),
            const SizedBox(height: 20),
            if (!widget.settle) ...[
              const FieldLabel('Amount paid'),
              const SizedBox(height: 8),
              PkrField(controller: _amount),
              const SizedBox(height: 18),
            ],
            const FieldLabel('How'),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final (code, label) in _methods)
                ChoiceChip(
                  label: Text(label),
                  selected: method == code,
                  onSelected: (_) => setState(() => method = code),
                ),
            ]),
            const SizedBox(height: 18),
            const FieldLabel('Note (optional)'),
            TextField(controller: _note, decoration: const InputDecoration(hintText: 'e.g. September salary')),
            const SizedBox(height: 14),
            OutlineActionButton(
              label: receiptPath == null ? 'Add receipt photo' : 'Receipt added — retake',
              height: 44,
              color: AppColors.forest,
              borderColor: const Color(0xFFCFC7B6),
              onTap: _pickReceipt,
            ),
            if (_error != null) ...[const SizedBox(height: 14), ErrorNotice(_error!)],
            const SizedBox(height: 18),
            PrimaryButton(
              label: widget.settle ? 'Pay ${money(p.owedPkr.round())} & remove' : 'Save payment',
              height: 54,
              loading: _saving,
              onTap: _saving ? null : _save,
            ),
          ]),
        ),
      ),
    );
  }
}

/// Change the salary from today, with a reason the manager sees — or put it
/// back on the admin's scale.
class _SalarySheet extends StatefulWidget {
  final ManagerPay pay;
  const _SalarySheet({required this.pay});

  @override
  State<_SalarySheet> createState() => _SalarySheetState();
}

class _SalarySheetState extends State<_SalarySheet> {
  late final _amount = TextEditingController(
      text: widget.pay.salary == null ? '' : PkrField.format(widget.pay.salary!.monthlyPkr));
  final _reason = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    _reason.dispose();
    super.dispose();
  }

  Future<void> _save({bool followScale = false}) async {
    final amount = PkrField.parse(_amount.text);
    if (!followScale && amount == null) {
      setState(() => _error = 'Enter the monthly salary');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await context.read<AppState>().setManagerSalary(widget.pay.assignmentId,
          monthlySalaryPkr: followScale ? null : amount, reason: _reason.text, followScale: followScale);
      if (mounted) Navigator.of(context).pop(true);
    } on AppException catch (e) {
      if (mounted) {
        setState(() => _error = e.errorFor('reason') ?? e.errorFor('monthlySalaryPkr') ?? e.errorFor('followScale') ?? e.message);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.pay.suggested;
    final onScale = widget.pay.salary?.fromScale ?? false;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(22, 20, 22, 24),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Monthly salary', style: AppText.serif(size: 24)),
            const SizedBox(height: 6),
            FieldHelp(s?.monthlyPkr != null
                ? 'The admin scale pays ${money(s!.monthlyPkr!.round())} a month for '
                    '${s.areaAcres?.toStringAsFixed(1) ?? 'this'} acres. A change applies from today; '
                    'days already worked stay at the old salary.'
                : 'A change applies from today; days already worked stay at the old salary.'),
            const SizedBox(height: 20),
            const FieldLabel('Salary per month'),
            const SizedBox(height: 8),
            PkrField(controller: _amount),
            const SizedBox(height: 18),
            const FieldLabel('Reason (the manager sees it)'),
            TextField(controller: _reason, decoration: const InputDecoration(hintText: 'e.g. Also runs the tubewell')),
            if (_error != null) ...[const SizedBox(height: 14), ErrorNotice(_error!)],
            const SizedBox(height: 18),
            PrimaryButton(label: 'Save salary', height: 54, loading: _saving, onTap: _saving ? null : _save),
            if (s?.monthlyPkr != null && !onScale) ...[
              const SizedBox(height: 8),
              OutlineActionButton(
                label: 'Use the admin scale (${money(s!.monthlyPkr!.round())})',
                height: 48,
                color: AppColors.forest,
                borderColor: const Color(0xFFCFC7B6),
                onTap: _saving ? null : () => _save(followScale: true),
              ),
            ],
          ]),
        ),
      ),
    );
  }
}

const _monthNames = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

String _day(DateTime d) => '${d.day} ${_monthNames[d.month - 1]} ${d.year}';
String _month(DateTime d) => '${_monthNames[d.month - 1]} ${d.year}'.toUpperCase();

/// 45000 -> 'PKR 45k' for the narrow stat cell.
String _short(double v) => v >= 1000 ? 'PKR ${(v / 1000).toStringAsFixed(v % 1000 == 0 ? 0 : 1)}k' : money(v.round());
