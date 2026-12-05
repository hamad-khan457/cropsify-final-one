import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/api/app_exception.dart';
import '../data/models/manager_model.dart';
import '../data/models/manager_pay_model.dart';
import '../data/models/payout_model.dart';
import '../data/models/task_report_model.dart';
import '../data/models/task_model.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/form_fields.dart';
// The salary sheet (opened from a hired manager's page) uses the new look.
import '../manager_theme.dart';
import '../widgets/manager_ui.dart';
import '../widgets/transfer_tile.dart';
import '../widgets/user_avatar.dart';
import 'manager_performance_screen.dart';
import 'task_report_screen.dart';
import 'task_review_screen.dart';

/// A manager the landowner hired, in two tabs: **Payments** (what is owed,
/// paying it, salary, payment history, removing them) and **Ratings** (their
/// scorecard figures, monthly reviews and recent tasks). Opened from the
/// Managers tab or from a parcel. A manager on several of the landowner's
/// parcels has one assignment per parcel, so [parcels] adds a switcher; pay and
/// ratings are per parcel.
///
/// Every money figure is the server's (`GET /managers/assignments/:id/pay`). A
/// day's salary counts once the day is over, so a manager assigned this morning
/// is owed nothing yet. While anything is owed, "Remove" becomes "Pay & remove":
/// the server refuses to remove an unpaid manager, and settles and removes in one
/// step when asked to.
///
/// A manager is paid only through Safepay ("Pay … via Safepay"): everything
/// owed — salary and the expenses the manager paid from their own pocket — on
/// Safepay's page in the browser; Cropsify then sends it to the manager's
/// payout account. Like Pro billing, the app asks the server how it went when
/// it comes back to the front. There is no cash or bank option here; payments
/// recorded that way before are still listed (and can be voided).
///
/// A salary change is a proposal: the manager accepts or declines it in My pay,
/// and it applies from the day they accept. Until then the card shows it as
/// waiting, and the landowner can withdraw it.
/// One of the landowner's parcels a manager works on.
typedef ManagerParcel = ({String assignmentId, String parcelId, String parcelName});

class ParcelManagerScreen extends StatefulWidget {
  final ManagerModel manager;

  /// The parcel shown first.
  final String assignmentId;
  final String parcelId;
  final String parcelName;

  /// Every parcel of this landowner the manager works on; with more than one,
  /// the screen offers a switcher. Empty means just the one above.
  final List<ManagerParcel> parcels;

  /// 0 Payments, 1 Ratings.
  final int initialTab;

  const ParcelManagerScreen({
    super.key,
    required this.manager,
    required this.assignmentId,
    required this.parcelId,
    required this.parcelName,
    this.parcels = const [],
    this.initialTab = 0,
  });

  @override
  State<ParcelManagerScreen> createState() => _ParcelManagerScreenState();
}

class _ParcelManagerScreenState extends State<ParcelManagerScreen> with WidgetsBindingObserver {
  late String _assignmentId = widget.assignmentId;
  late String _parcelId = widget.parcelId;
  late String _parcelName = widget.parcelName;

  ManagerPay? pay;

  /// The payment whose Safepay page was opened: asked about on return.
  String? _openedTransferId;
  bool _paying = false;
  ManagerPerformance? perf;
  List<ManagerReview>? reviews;
  List<TaskModel>? tasks;

  /// The parcel's task counts (`GET /tasks/reports?parcelId=`), for the card
  /// above the tabs.
  TaskReport? taskReport;
  String? error;
  bool loading = true;

  /// Lists show their most recent [_listCap] rows; payments and Safepay
  /// payments can be expanded. Salary history is always the last four.
  static const _listCap = 4;
  bool _allPayments = false;
  bool _allTransfers = false;
  bool _withdrawing = false;

  /// "Ghina" from "Ghina Ijaz" — for buttons, where the full name does not fit.
  String get _first {
    final name = (pay?.managerName.isNotEmpty ?? false) ? pay!.managerName : widget.manager.fullName;
    return name.trim().split(RegExp(r'\s+')).first;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Back from Safepay's page: ask the server how the payment went.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    final id = _openedTransferId ?? pay?.openCheckout?.id;
    if (id != null) {
      _openedTransferId = null;
      _checkTransfer(id);
    }
  }

  Future<void> _load() async {
    final app = context.read<AppState>();
    // Switching parcel mid-load must not let the old parcel's answers land.
    final assignmentId = _assignmentId;
    final parcelId = _parcelId;
    bool current() => mounted && assignmentId == _assignmentId;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      // Pay is the one that matters; the others degrade to "could not load".
      final p = await app.managerPay(assignmentId);
      if (current()) setState(() => pay = p);
    } on AppException catch (e) {
      if (current()) setState(() => error = e.message);
    }
    await Future.wait([
      _try(() async {
        final v = await app.managerPerformance(widget.manager.id, parcelId: parcelId);
        if (current()) perf = v;
      }),
      _try(() async {
        final v = await app.managerReviews(widget.manager.id, parcelId: parcelId);
        if (current()) reviews = v;
      }),
      _try(() async {
        final v = await app.managerTasksOnParcel(widget.manager.id, parcelId);
        if (current()) tasks = v;
      }),
      _try(() async {
        final v = await app.taskReport(parcelId: parcelId);
        if (current()) taskReport = v;
      }),
    ]);
    if (current()) setState(() => loading = false);
  }

  void _switchParcel(ManagerParcel parcel) {
    if (parcel.assignmentId == _assignmentId) return;
    setState(() {
      _assignmentId = parcel.assignmentId;
      _parcelId = parcel.parcelId;
      _parcelName = parcel.parcelName;
      pay = null;
      perf = null;
      reviews = null;
      tasks = null;
      taskReport = null;
      _allPayments = false;
      _allTransfers = false;
    });
    _load();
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
    return DefaultTabController(
      length: 2,
      initialIndex: widget.initialTab.clamp(0, 1),
      child: Scaffold(
        backgroundColor: AppColors.paper,
        body: SafeArea(
          child: Column(
            children: [
              SubScreenHeader(
                title: 'Manager',
                subtitle: _parcelName.toUpperCase(),
                onBack: () => Navigator.of(context).maybePop(),
                trailing: loading
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.forest))
                    : null,
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 6, 22, 0),
                child: _header(m, pay),
              ),
              if (widget.parcels.length > 1) _parcelSwitcher(),
              _taskReportCard(),
              const SizedBox(height: 10),
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 22),
                decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
                child: TabBar(
                  labelColor: AppColors.ink,
                  unselectedLabelColor: AppColors.faint,
                  indicatorColor: AppColors.forest,
                  indicatorWeight: 2.5,
                  indicatorSize: TabBarIndicatorSize.tab,
                  dividerColor: Colors.transparent,
                  labelStyle: AppText.kicker(size: 10, letterSpacing: .16),
                  tabs: const [Tab(text: 'PAYMENTS', height: 44), Tab(text: 'RATINGS', height: 44)],
                ),
              ),
              Expanded(
                child: TabBarView(children: [_paymentsTab(), _ratingsTab(m)]),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tabList(List<Widget> children) => RefreshIndicator(
        onRefresh: _load,
        color: AppColors.forest,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(22, 18, 22, 26),
          physics: const AlwaysScrollableScrollPhysics(),
          children: children,
        ),
      );

  /// How the parcel's work is going: done, remaining, waiting for review and
  /// overdue — the server's counts. Opens the full task report for the parcel.
  Widget _taskReportCard() {
    final r = taskReport;
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 12, 22, 0),
      child: Material(
        color: AppColors.card,
        borderRadius: context.corners.br,
        child: InkWell(
          borderRadius: context.corners.br,
          onTap: () => Navigator.of(context)
              .push(MaterialPageRoute(builder: (_) => TaskReportScreen(parcelId: _parcelId))),
          child: Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            decoration: BoxDecoration(
              border: Border.all(color: AppColors.line),
              borderRadius: context.corners.br,
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Kicker('Task report · $_parcelName', size: 8.5)),
                const Kicker('FULL REPORT →', size: 8, color: AppColors.brass),
              ]),
              const SizedBox(height: 8),
              if (r == null)
                Text(loading ? 'Loading…' : 'Could not load the task report.',
                    style: AppText.sans(size: 12, color: AppColors.faint, weight: FontWeight.w400))
              else if (r.total == 0)
                Text('No tasks on this parcel yet.',
                    style: AppText.sans(size: 12, color: AppColors.faint, weight: FontWeight.w400))
              else ...[
                Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Expanded(
                    child: Text('${r.approved} of ${r.total} tasks completed',
                        style: AppText.serif(size: 18, height: 1.1)),
                  ),
                  if (r.completionRate != null)
                    Text('${r.completionRate}%',
                        style: AppText.sans(size: 13, color: AppColors.forest, weight: FontWeight.w700)),
                ]),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: LinearProgressIndicator(
                    value: (r.completionRate ?? 0) / 100,
                    minHeight: 6,
                    backgroundColor: AppColors.line,
                    color: AppColors.moss,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(spacing: 16, runSpacing: 6, children: [
                  _count('Completed', r.approved, AppColors.moss),
                  _count('Remaining', r.open, AppColors.ink),
                  if (r.inReview > 0) _count('To review', r.inReview, AppColors.slate),
                  if (r.overdue > 0) _count('Overdue', r.overdue, AppColors.clay),
                ]),
              ],
            ]),
          ),
        ),
      ),
    );
  }

  Widget _count(String label, int n, Color color) => Text.rich(
        TextSpan(children: [
          TextSpan(text: '$n ', style: AppText.sans(size: 13, color: color, weight: FontWeight.w700)),
          TextSpan(text: label, style: AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400)),
        ]),
      );

  /// Chips for each of the landowner's parcels this manager works on.
  Widget _parcelSwitcher() => SizedBox(
        height: 46,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(22, 10, 22, 0),
          children: [
            for (final parcel in widget.parcels)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text(parcel.parcelName),
                  selected: parcel.assignmentId == _assignmentId,
                  onSelected: (_) => _switchParcel(parcel),
                ),
              ),
          ],
        ),
      );

  /// Owed, paying it, the salary, and the money history.
  Widget _paymentsTab() {
    final p = pay;
    return _tabList([
                    if (error != null) ErrorNotice(error!),
                    if (p == null && error == null) _note('Loading…'),
                    if (p != null) ...[
                      _payCard(p),
                      const SizedBox(height: 14),
                      _salaryCard(p),
                      if (p.transfers.isNotEmpty) ...[
                        _section('Paid through Safepay'),
                        for (final t in p.transfers.take(_allTransfers ? p.transfers.length : _listCap))
                          TransferTile(
                            transfer: t,
                            actions: [
                              if (t.isAwaitingPayment) ...[
                                FilledButton.tonal(onPressed: () => _checkTransfer(t.id), child: const Text('Check payment')),
                                TextButton(onPressed: () => _cancelTransfer(t), child: const Text('Cancel')),
                              ],
                              if (t.isInFlight)
                                TextButton(onPressed: () => _checkTransfer(t.id), child: const Text('Refresh')),
                            ],
                          ),
                        if (p.transfers.length > _listCap)
                          _showAll(_allTransfers, p.transfers.length, () => setState(() => _allTransfers = !_allTransfers)),
                      ],
                      if (p.reimbursements.items.isNotEmpty) ...[
                        _section('Expenses they paid',
                            trailing: Kicker('${money(p.reimbursements.owedPkr.round())} TO REPAY', size: 8.5)),
                        for (final r in p.reimbursements.items) _reimbursementRow(r),
                      ],
                      _section('Payments',
                          trailing: Kicker('${p.payments.where((x) => !x.isVoided).length} RECORDED', size: 8.5)),
                      if (p.payments.isEmpty) _note('No payments yet.'),
                      for (final pm in p.payments.take(_allPayments ? p.payments.length : _listCap)) _paymentRow(p, pm),
                      if (p.payments.length > _listCap)
                        _showAll(_allPayments, p.payments.length, () => setState(() => _allPayments = !_allPayments)),
                      if (p.isActive && p.payments.any((x) => !x.isVoided && !x.viaCropsify))
                        _hint('Entered a payment by mistake? Long-press it to void it.'),
                      if (p.isActive) _removeCard(p),
                      if (!p.isActive)
                        _note('No longer manages this parcel'
                            '${p.revokedAt != null ? ' (since ${_day(p.revokedAt!)})' : ''}.'),
                    ],
    ]);
  }

  /// How they are doing: the scorecard figures, monthly reviews and the tasks
  /// behind them.
  Widget _ratingsTab(ManagerModel m) => _tabList([
        _stats(),
        const SizedBox(height: 16),
        PrimaryButton(
          label: 'Rate this month',
          icon: Icons.star_outline_rounded,
          height: 48,
          onTap: () => Navigator.of(context)
              .push(MaterialPageRoute(builder: (_) => ManagerPerformanceScreen(manager: m)))
              .then((_) => _load()),
        ),
        _section('Reviews',
            trailing: reviews == null || reviews!.isEmpty ? null : Kicker('${reviews!.length} MONTHS', size: 8.5)),
        if (reviews == null && !loading) _note('Could not load their reviews.'),
        if (reviews != null && reviews!.isEmpty) _note('Not rated yet. Rate them once a month — it feeds their score.'),
        for (final r in reviews ?? const <ManagerReview>[]) _reviewRow(r),
        _section('Recent tasks'),
        if (tasks == null && !loading) _note('Could not load their tasks.'),
        if (tasks != null && tasks!.isEmpty) _note('No tasks given to them on this parcel yet.'),
        for (final t in tasks ?? const <TaskModel>[]) _taskRow(t),
      ]);

  // ── Sections ────────────────────────────────────────────────────────────────

  Widget _header(ManagerModel m, ManagerPay? p) => Row(children: [
        UserAvatar(photoId: m.photoId, initials: m.initials, size: 48, initialsSize: 16),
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

  Widget _stats() {
    final stars = perf?.avgStars ?? widget.manager.avgRating;
    final done = perf == null ? '—' : '${perf!.tasksApproved}/${perf!.tasksTotal}';
    final onTime = perf == null ? '—' : '${perf!.tasksOnTime}';
    return Container(
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: AppColors.ink), bottom: BorderSide(color: AppColors.line)),
      ),
      child: Row(children: [
        _stat(stars == null ? '—' : '${stars.toStringAsFixed(1)} ★', 'Rating', AppColors.brass, right: true),
        _stat(done, 'Tasks done', AppColors.ink, right: true),
        _stat(onTime, 'On time', AppColors.moss),
      ]),
    );
  }

  static const _onForest = Color(0xFFC7CFC3);

  /// What is owed now and the one way to pay it: Safepay.
  Widget _payCard(ManagerPay p) {
    final checkout = p.openCheckout;
    final total = money(p.totalOwedPkr.round());
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 10),
      decoration: BoxDecoration(color: AppColors.forest, borderRadius: context.corners.br),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('OWED NOW', style: AppText.kicker(color: AppColors.brass, size: 8.5)),
        const SizedBox(height: 8),
        Text(total, style: AppText.serif(size: 36, color: AppColors.cream, height: 1)),
        const SizedBox(height: 10),
        if (p.salary == null)
          Text('No salary agreed yet — propose one below.',
              style: AppText.sans(size: 11.5, color: _onForest, weight: FontWeight.w400, height: 1.45))
        else ...[
          _owedLine('Salary', money(p.owedPkr.round()),
              'earned ${money(p.earnedPkr.round())} · paid ${money(p.paidPkr.round())}'),
          if (p.reimbursements.owedPkr > 0)
            _owedLine('Expenses they paid', money(p.reimbursements.owedPkr.round()), null),
        ],
        if (p.isActive) ...[
          const SizedBox(height: 16),
          if (checkout != null)
            _cardButton(
              label: 'Check Safepay payment of ${money(checkout.amountPkr.round())}',
              icon: Icons.refresh,
              onTap: _paying ? null : () => _checkTransfer(checkout.id),
            )
          else
            _cardButton(
              label: p.isOwed ? 'Pay $total to $_first via Safepay' : 'Nothing owed yet',
              icon: Icons.lock_outline,
              onTap: p.isOwed && p.inAppPayments && !_paying ? () => _payInApp(p) : null,
            ),
          const SizedBox(height: 10),
          Text(
            !p.inAppPayments
                ? 'Safepay payments are not switched on for this server yet.'
                : p.payoutAccount == null
                    ? '$_first has not added payout details yet. You can still pay — Cropsify holds it '
                        'and sends it as soon as they do.'
                    : 'Cropsify sends it to their ${p.payoutAccount!.summary} (${p.payoutAccount!.accountTitle})'
                        '${p.payoutAccount!.onHold ? ', once their new details clear the safety hold' : ''}.',
            style: AppText.sans(size: 11, color: _onForest, weight: FontWeight.w400, height: 1.45),
          ),
          const SizedBox(height: 10),
        ] else
          const SizedBox(height: 10),
      ]),
    );
  }

  Widget _owedLine(String label, String amount, String? detail) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Text.rich(
              TextSpan(children: [
                TextSpan(text: label),
                if (detail != null) TextSpan(text: '  ($detail)', style: const TextStyle(color: Color(0xFF9FAD9B))),
              ]),
              style: AppText.sans(size: 11.5, color: _onForest, weight: FontWeight.w400, height: 1.4),
            ),
          ),
          Text(amount, style: AppText.sans(size: 11.5, color: AppColors.cream, weight: FontWeight.w600)),
        ]),
      );

  /// A cream button on the forest card. The label shrinks rather than spilling
  /// when a long name and amount do not fit.
  Widget _cardButton({required String label, required IconData icon, VoidCallback? onTap}) => SizedBox(
        width: double.infinity,
        height: 50,
        child: Material(
          color: onTap == null ? AppColors.cream.withOpacity(.22) : AppColors.cream,
          borderRadius: context.corners.br,
          child: InkWell(
            borderRadius: context.corners.br,
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                if (_paying)
                  const SizedBox(
                      width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 1.6, color: AppColors.forest))
                else
                  Icon(icon, size: 15, color: onTap == null ? _onForest : AppColors.forest),
                const SizedBox(width: 10),
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(label.toUpperCase(),
                        style: AppText.sans(
                            size: 10.5,
                            color: onTap == null ? _onForest : AppColors.forest,
                            weight: FontWeight.w700,
                            letterSpacing: 1.3)),
                  ),
                ),
              ]),
            ),
          ),
        ),
      );

  /// The salary in force, a change waiting for the manager, and the last four
  /// salaries.
  Widget _salaryCard(ManagerPay p) {
    final s = p.salary;
    final pending = p.salaryProposal;
    final last = p.lastSalaryProposal;
    final recentlyDeclined = pending == null &&
        last != null &&
        last.isDeclined &&
        last.respondedAt != null &&
        DateTime.now().difference(last.respondedAt!).inDays < 30;
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 16, 14, 16),
      decoration: BoxDecoration(
        color: AppColors.card,
        border: Border.all(color: AppColors.line),
        borderRadius: context.corners.br,
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Kicker('Monthly salary', size: 8.5),
              const SizedBox(height: 6),
              Text(s == null ? 'Not agreed yet' : money(s.monthlyPkr.round()), style: AppText.serif(size: 26, height: 1.1)),
              const SizedBox(height: 4),
              Text(
                s == null
                    ? 'Propose one — it applies once $_first accepts.'
                    : [
                        s.fromScale ? 'Admin scale' : 'Agreed with you',
                        if (s.fromScale && p.areaAcres != null) '${p.areaAcres!.toStringAsFixed(1)} acres',
                        if (s.effectiveFrom != null) 'since ${_day(s.effectiveFrom!)}',
                      ].join(' · '),
                style: AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400, height: 1.4),
              ),
            ]),
          ),
          if (p.isActive && pending == null)
            OutlinedButton(
              onPressed: () => _changeSalary(p),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.forest,
                side: const BorderSide(color: Color(0xFFCFC7B6)),
                shape: context.corners.border,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                minimumSize: const Size(0, 36),
              ),
              child: Text(s == null ? 'PROPOSE' : 'CHANGE',
                  style: AppText.sans(size: 10, color: AppColors.forest, weight: FontWeight.w700, letterSpacing: 1.2)),
            ),
        ]),
        if (pending != null) ...[const SizedBox(height: 14), _pendingBox(pending)],
        if (recentlyDeclined) ...[const SizedBox(height: 14), _declinedBox(last)],
        if (p.rates.length > 1) ...[
          const SizedBox(height: 16),
          const Kicker('Recent changes', size: 8),
          const SizedBox(height: 4),
          for (final (i, r) in p.rates.take(4).indexed) _rateRow(r, current: i == 0),
        ],
      ]),
    );
  }

  Widget _pendingBox(SalaryProposal o) => Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(14, 12, 8, 4),
        decoration: BoxDecoration(
          color: AppColors.amberWash,
          border: Border.all(color: AppColors.amber.withOpacity(.35)),
          borderRadius: context.corners.brSmall,
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Icon(Icons.hourglass_top_rounded, size: 15, color: AppColors.amber),
            const SizedBox(width: 8),
            Expanded(
              child: Text('Waiting for $_first to accept',
                  style: AppText.sans(size: 12.5, weight: FontWeight.w700, color: AppColors.ink)),
            ),
          ]),
          const SizedBox(height: 6),
          Text(
            '${money(o.monthlyPkr.round())} a month${o.fromScale ? ' (admin scale)' : ''}'
            '${o.reason != null && o.reason!.trim().isNotEmpty ? ' — ${o.reason}' : ''}',
            style: AppText.sans(size: 12, color: AppColors.body, weight: FontWeight.w500, height: 1.4),
          ),
          const SizedBox(height: 2),
          Text(
            '${o.createdAt != null ? 'Sent ${_day(o.createdAt!)}. ' : ''}'
            'The current salary stays until they accept.',
            style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400, height: 1.4),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: _withdrawing ? null : _withdrawProposal,
              style: TextButton.styleFrom(foregroundColor: AppColors.clay),
              child: Text(_withdrawing ? 'Withdrawing…' : 'Withdraw offer'),
            ),
          ),
        ]),
      );

  Widget _declinedBox(SalaryProposal o) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: AppColors.clayWash, borderRadius: context.corners.brSmall),
        child: Text(
          '$_first declined ${money(o.monthlyPkr.round())} a month'
          '${o.respondedAt != null ? ' on ${_day(o.respondedAt!)}' : ''}'
          '${o.responseNote != null && o.responseNote!.trim().isNotEmpty ? ': “${o.responseNote}”' : '.'}',
          style: AppText.sans(size: 11.5, color: AppColors.clay, weight: FontWeight.w500, height: 1.4),
        ),
      );

  Widget _removeCard(ManagerPay p) => Container(
        margin: const EdgeInsets.only(top: 32),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
        decoration: BoxDecoration(
          border: Border.all(color: AppColors.clay.withOpacity(.25)),
          borderRadius: context.corners.br,
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          OutlineActionButton(
            label: p.isOwed ? 'Pay ${money(p.totalOwedPkr.round())} & remove' : 'Remove from parcel',
            height: 48,
            color: AppColors.clay,
            borderColor: AppColors.clay.withOpacity(.45),
            onTap: () => _remove(p),
          ),
          const SizedBox(height: 10),
          Text(
            p.isOwed
                ? 'A manager is paid before they are removed. This pays the '
                    '${money(p.totalOwedPkr.round())} owed through Safepay and removes their access once it is confirmed.'
                : 'Nothing is owed. Their past tasks, payments and reviews stay on record.',
            style: AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400, height: 1.5),
          ),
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

  Widget _rateRow(SalaryRate r, {bool current = false}) => Container(
        padding: const EdgeInsets.symmetric(vertical: 9),
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.line))),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                [
                  if (r.effectiveFrom != null) _day(r.effectiveFrom!),
                  if (current) 'now',
                ].join(' · '),
                style: AppText.sans(size: 11.5, color: AppColors.ink, weight: FontWeight.w600),
              ),
              Text(
                r.basis == 'scale' ? 'Admin scale' : (r.reason ?? 'Set by landowner'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400, height: 1.4),
              ),
            ]),
          ),
          const SizedBox(width: 10),
          Text(money(r.monthlyPkr.round()),
              style: AppText.sans(size: 12.5, weight: FontWeight.w600, color: current ? AppColors.forest : AppColors.body)),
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
              decoration: BoxDecoration(color: _statusWash(t.status), borderRadius: context.corners.brSmall),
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

  Future<void> _changeSalary(ManagerPay p) async {
    final done = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.paper,
      builder: (_) => SalarySheet(pay: p, firstName: _first),
    );
    if (done != true || !mounted) return;
    showToast(context, 'Sent to $_first — it applies once they accept');
    _load();
  }

  Future<void> _withdrawProposal() async {
    final p = pay;
    if (p == null) return;
    setState(() => _withdrawing = true);
    try {
      await context.read<AppState>().withdrawSalaryProposal(p.assignmentId);
      if (mounted) showToast(context, 'Offer withdrawn — the salary stays as it was');
    } on AppException catch (e) {
      // Already answered meanwhile: the reload shows what happened.
      if (mounted) showToast(context, e.isNetwork ? 'No connection — try again when you are online' : e.message);
    } finally {
      if (mounted) setState(() => _withdrawing = false);
    }
    _load();
  }

  Future<void> _remove(ManagerPay p) async {
    // A manager is paid only through Safepay, so one who is owed money is paid
    // there first and removed once the payment is confirmed.
    if (p.isOwed) {
      if (!p.inAppPayments) {
        showToast(context, 'Safepay is not switched on yet, so ${p.managerName} cannot be paid and removed.');
        return;
      }
      final go = await showModalBottomSheet<bool>(
        context: context,
        backgroundColor: AppColors.paper,
        builder: (c) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 20, 22, 20),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Pay ${money(p.totalOwedPkr.round())} & remove', style: AppText.serif(size: 24)),
              const SizedBox(height: 6),
              FieldHelp('${p.managerName} is removed as soon as the payment is confirmed.'),
              const SizedBox(height: 18),
              PrimaryButton(
                  label: 'Pay to $_first via Safepay',
                  icon: Icons.lock_outline,
                  height: 52,
                  onTap: () => Navigator.pop(c, true)),
            ]),
          ),
        ),
      );
      if (go == true && mounted) await _payInApp(p, settle: true);
      return;
    }
    if (!mounted) return;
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

  /// Open Safepay's page for everything owed. The server sets the amount.
  Future<void> _payInApp(ManagerPay p, {bool settle = false}) async {
    setState(() => _paying = true);
    final app = context.read<AppState>();
    try {
      final c = await app.payManagerThroughCropsify(p.assignmentId, settle: settle);
      if (!mounted) return;
      if (c.removed) {
        showToast(context, 'Nothing was owed — ${p.managerName} has been removed');
        Navigator.of(context).pop(true);
        return;
      }
      bool opened;
      try {
        opened = await launchUrl(Uri.parse(c.checkoutUrl!), mode: LaunchMode.externalApplication);
      } catch (_) {
        opened = false;
      }
      if (!mounted) return;
      if (opened) {
        _openedTransferId = c.transfer?.id;
      } else {
        showToast(context, 'Could not open the Safepay page — no browser found');
      }
      _load();
    } on AppException catch (e) {
      if (mounted) showToast(context, e.isNetwork ? 'No connection — try again when you are online' : e.message);
    } finally {
      if (mounted) setState(() => _paying = false);
    }
  }

  /// Ask the server (which asks Safepay, then the payout network) how it went.
  Future<void> _checkTransfer(String id) async {
    setState(() => _paying = true);
    try {
      final t = await context.read<AppState>().refreshTransfer(id);
      if (!mounted) return;
      showToast(context, switch (t.status) {
        'awaiting_payment' => 'Not paid yet — finish the payment on the Safepay page',
        'payment_failed' => 'The payment did not go through. Nothing was charged.',
        _ => t.statusLabel,
      });
      if (t.kind == 'settlement' && !t.isAwaitingPayment && !t.isPaymentFailed) {
        Navigator.of(context).pop(true);
        return;
      }
      _load();
    } on AppException catch (e) {
      if (mounted) showToast(context, e.message);
    } finally {
      if (mounted) setState(() => _paying = false);
    }
  }

  Future<void> _cancelTransfer(ManagerTransfer t) async {
    try {
      final r = await context.read<AppState>().cancelTransfer(t.id);
      if (mounted) showToast(context, r.isPaymentFailed ? 'Payment cancelled' : r.statusLabel);
      _load();
    } on AppException catch (e) {
      if (mounted) showToast(context, e.message);
    }
  }

  Widget _reimbursementRow(Reimbursement r) => Container(
        padding: const EdgeInsets.symmetric(vertical: 11),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(r.description, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: AppText.sans(size: 12.5, weight: FontWeight.w600)),
              Text(
                [r.category, switch (r.status) { 'repaid' => 'repaid', 'in_payment' => 'in a payment', _ => 'to repay' }]
                    .join(' · '),
                style: AppText.sans(size: 11, color: r.isOwed ? AppColors.amber : AppColors.muted, weight: FontWeight.w400),
              ),
            ]),
          ),
          Text(money(r.amountPkr.round()), style: AppText.serif(size: 16)),
        ]),
      );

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

  Widget _hint(String text) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(text, style: AppText.sans(size: 10.5, color: AppColors.faint, weight: FontWeight.w400, height: 1.4)),
      );

  Widget _section(String title, {Widget? trailing}) => Padding(
        padding: const EdgeInsets.only(top: 30),
        child: SectionHeaderRow(title: title, titleSize: 20, trailing: trailing),
      );

  Widget _showAll(bool expanded, int count, VoidCallback onTap) => Align(
        alignment: Alignment.centerLeft,
        child: TextButton(
          onPressed: onTap,
          style: TextButton.styleFrom(padding: EdgeInsets.zero, foregroundColor: AppColors.forest),
          child: Text(expanded ? 'Show fewer' : 'Show all $count',
              style: AppText.sans(size: 11.5, color: AppColors.forest, weight: FontWeight.w600)),
        ),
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

/// Propose a new salary, with a reason the manager sees — or a return to the
/// admin's scale. The manager accepts or declines it; it applies from the day
/// they accept.
class SalarySheet extends StatefulWidget {
  final ManagerPay pay;
  final String firstName;
  const SalarySheet({super.key, required this.pay, required this.firstName});

  @override
  State<SalarySheet> createState() => _SalarySheetState();
}

class _SalarySheetState extends State<SalarySheet> {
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
      await context.read<AppState>().proposeManagerSalary(widget.pay.assignmentId,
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
          padding: const EdgeInsets.fromLTRB(MShape.gutter, 12, MShape.gutter, 20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(color: MColors.line, borderRadius: MShape.r(2)),
              ),
            ),
            const SizedBox(height: 14),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const MIconBadge(Icons.payments_outlined, size: 40),
              const SizedBox(width: 12),
              Expanded(child: Text('Propose a new salary', style: MText.pageTitle())),
            ]),
            const SizedBox(height: 8),
            Text(
                '${widget.firstName} gets the offer and accepts or declines it. It applies from the day '
                'they accept; until then, and for days already worked, the current salary stands.'
                '${s?.monthlyPkr != null ? ' The admin scale pays ${money(s!.monthlyPkr!.round())} a month for '
                    '${s.areaAcres?.toStringAsFixed(1) ?? 'this'} acres.' : ''}',
                style: MText.secondary()),
            if (widget.pay.salary != null) ...[
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: MPill('Now: ${money(widget.pay.salary!.monthlyPkr.round())} a month',
                    tone: MTone.leaf, icon: Icons.payments_outlined),
              ),
            ],
            mGap,
            MCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const MFieldLabel('New salary per month', required: true),
                PkrField(controller: _amount),
                const SizedBox(height: 14),
                MTextField(
                  controller: _reason,
                  label: 'Reason (${widget.firstName} sees it)',
                  hint: 'e.g. Also runs the tubewell',
                ),
              ]),
            ),
            if (_error != null) ...[const SizedBox(height: 12), MBanner(_error!, kind: MBannerKind.error)],
            mGap,
            MPrimaryButton(
                label: 'Send to ${widget.firstName}',
                icon: Icons.send_rounded,
                loading: _saving,
                onTap: _saving ? null : _save),
            if (s?.monthlyPkr != null && !onScale) ...[
              const SizedBox(height: 8),
              MSecondaryButton(
                label: 'Offer the admin scale (${money(s!.monthlyPkr!.round())})',
                icon: Icons.straighten_rounded,
                color: MColors.forest,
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

