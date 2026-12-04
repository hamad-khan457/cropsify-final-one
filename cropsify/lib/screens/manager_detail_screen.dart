import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/api/app_exception.dart';
import '../data/landowner_mocks.dart';
import '../data/models/manager_model.dart';
import '../data/models/manager_pay_model.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/form_fields.dart';
import '../widgets/ui_kit.dart';
import '../widgets/user_avatar.dart';
import 'parcel_manager_screen.dart' show ManagerParcel, SalarySheet;
import 'thread_screen.dart';

/// A manager the landowner hired, opened from the Managers tab: who they are,
/// then **Payments** (salary, what is owed, payment history) and **Rating**
/// (score, star spread, per-category scores, this month's rating, reviews).
///
/// Every figure here is the server's where the server has it — pay from
/// `GET /managers/assignments/:id/pay`, the score from `/performance`, reviews
/// and "Rate this month" from the manager reviews endpoints.
///
/// Everything is done here, without the older [ParcelManagerScreen]: "Pay …
/// salary" opens Safepay's page for what is owed (re-checked when the app comes
/// back to the front, as Pro billing does); "Change salary" opens the salary
/// offer sheet; "Pay & remove" pays what is owed through Safepay and removes
/// the manager once it is confirmed — or just removes them when nothing is owed.
/// What the backend does not serve yet comes from `landowner_mocks.dart`, each
/// with a TODO.
///
/// Pay and ratings are per parcel, so a manager on several of the landowner's
/// parcels gets a parcel switcher.
class ManagerDetailScreen extends StatefulWidget {
  final ManagerModel manager;

  /// Every parcel of this landowner the manager works on, first one shown.
  final List<ManagerParcel> parcels;

  /// 0 Payments, 1 Rating.
  final int initialTab;

  const ManagerDetailScreen({super.key, required this.manager, required this.parcels, this.initialTab = 0});

  @override
  State<ManagerDetailScreen> createState() => _ManagerDetailScreenState();
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const _monthNames = [
  'January', 'February', 'March', 'April', 'May', 'June',
  'July', 'August', 'September', 'October', 'November', 'December',
];

String _dayMonth(DateTime d) => '${d.day} ${_months[d.month - 1]}';
String _monthYear(DateTime d) => '${_months[d.month - 1]} ${d.year}';

class _ManagerDetailScreenState extends State<ManagerDetailScreen> with WidgetsBindingObserver {
  late ManagerParcel _parcel = widget.parcels.first;
  late int _tab = widget.initialTab.clamp(0, 1);

  ManagerPay? pay;
  ManagerPerformance? perf;
  List<ManagerReview>? reviews;
  String? error;
  bool loading = true;

  int _myStars = 0;
  final _comment = TextEditingController();
  bool _rating = false;
  bool _messaging = false;

  /// A Safepay payment or settlement is being opened or checked.
  bool _paying = false;
  bool _withdrawing = false;

  /// The payment whose Safepay page was opened: asked about on return.
  String? _openedTransferId;

  /// Signed in: real figures. Before sign-in the sample ones. Set in build.
  bool _live = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _comment.dispose();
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
    if (!app.isAuthenticated) {
      setState(() => loading = false);
      return;
    }
    final parcel = _parcel;
    bool current() => mounted && parcel == _parcel;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final p = await app.managerPay(parcel.assignmentId);
      if (current()) setState(() => pay = p);
    } on AppException catch (e) {
      if (current()) setState(() => error = e.message);
    }
    await Future.wait([
      _try(() async {
        final v = await app.managerPerformance(widget.manager.id, parcelId: parcel.parcelId);
        if (current()) perf = v;
      }),
      _try(() async {
        final v = await app.managerReviews(widget.manager.id, parcelId: parcel.parcelId);
        if (current()) reviews = v;
      }),
    ]);
    if (current()) setState(() => loading = false);
  }

  Future<void> _try(Future<void> Function() f) async {
    try {
      await f();
    } on AppException {
      // An empty section with a note, rather than failing the screen.
    }
  }

  void _switchParcel(ManagerParcel p) {
    if (p == _parcel) return;
    setState(() {
      _parcel = p;
      pay = null;
      perf = null;
      reviews = null;
    });
    _load();
  }

  /// "Ghina" from "Ghina Ijaz" — for buttons, where the full name does not fit.
  String get _first {
    final name = (pay?.managerName.isNotEmpty ?? false) ? pay!.managerName : widget.manager.fullName;
    return name.trim().split(RegExp(r'\s+')).first;
  }

  String _offline(AppException e) => e.isNetwork ? 'No connection — try again when you are online' : e.message;

  /// A salary change is a proposal the manager accepts or declines.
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

  Future<void> _withdrawProposal(ManagerPay p) async {
    setState(() => _withdrawing = true);
    try {
      await context.read<AppState>().withdrawSalaryProposal(p.assignmentId);
      if (mounted) showToast(context, 'Offer withdrawn — the salary stays as it was');
    } on AppException catch (e) {
      // Already answered meanwhile: the reload shows what happened.
      if (mounted) showToast(context, _offline(e));
    } finally {
      if (mounted) setState(() => _withdrawing = false);
    }
    _load();
  }

  /// Remove the manager. One who is owed money is paid through Safepay first
  /// and removed once the payment is confirmed; the server refuses to remove
  /// an unpaid manager.
  Future<void> _remove(ManagerPay p) async {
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
            padding: const EdgeInsets.fromLTRB(22, 22, 22, 22),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Pay ${money(p.totalOwedPkr.round())} to $_first and remove', style: AppText.serif(size: 24)),
              const SizedBox(height: 8),
              Text(
                [
                  'Salary owed: ${money(p.owedPkr.round())}',
                  if (p.reimbursements.owedPkr > 0) 'Expenses they paid: ${money(p.reimbursements.owedPkr.round())}',
                ].join('\n'),
                style: AppText.sans(size: 12.5, color: AppColors.body, weight: FontWeight.w500, height: 1.6),
              ),
              const SizedBox(height: 8),
              Text('${p.managerName} loses access to ${p.parcelName} as soon as the payment is confirmed. '
                  'Their past tasks, payments and reviews stay on record.',
                  style: AppText.sans(size: 12, color: AppColors.muted, weight: FontWeight.w400, height: 1.5)),
              const SizedBox(height: 18),
              AppButton.primary('Pay & remove via Safepay',
                  icon: Icons.lock_outline, expand: true, onTap: () => Navigator.pop(c, true)),
              const SizedBox(height: 8),
              AppButton.outline('Cancel', expand: true, onTap: () => Navigator.pop(c, false)),
            ]),
          ),
        ),
      );
      if (go == true && mounted) await _payInApp(p, settle: true);
      return;
    }
    final ok = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: AppColors.paper,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 22, 22, 22),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Remove $_first?', style: AppText.serif(size: 24)),
            const SizedBox(height: 8),
            Text('Nothing is owed. They lose access to ${p.parcelName}; their past tasks, payments and reviews '
                'stay on record.',
                style: AppText.sans(size: 12, color: AppColors.muted, weight: FontWeight.w400, height: 1.5)),
            const SizedBox(height: 18),
            AppButton.outline('Remove from ${p.parcelName}',
                color: AppColors.clay, expand: true, onTap: () => Navigator.pop(c, true)),
            const SizedBox(height: 8),
            AppButton.primary('Keep them', expand: true, onTap: () => Navigator.pop(c, false)),
          ]),
        ),
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await context.read<AppState>().removeManager(p.assignmentId);
      if (!mounted) return;
      showToast(context, '${p.managerName} has been removed');
      Navigator.of(context).pop(true);
    } on AppException catch (e) {
      // Earned more since the screen loaded (a day ended): the reload offers Pay & remove.
      if (mounted) showToast(context, _offline(e));
      _load();
    }
  }

  /// Open Safepay's page for everything owed. The server sets the amount.
  Future<void> _payInApp(ManagerPay p, {bool settle = false}) async {
    setState(() => _paying = true);
    try {
      final c = await context.read<AppState>().payManagerThroughCropsify(p.assignmentId, settle: settle);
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
      if (mounted) showToast(context, _offline(e));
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
      // A settlement that went through removes the manager.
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

  Future<void> _call() async {
    final phone = pay?.managerPhone ?? widget.manager.phone;
    if (phone == null) return;
    final ok = await launchUrl(Uri(scheme: 'tel', path: phone));
    if (!ok && mounted) showToast(context, 'Could not open the dialler');
  }

  Future<void> _message() async {
    setState(() => _messaging = true);
    try {
      final thread =
          await context.read<AppState>().startThread(parcelId: _parcel.parcelId, managerId: widget.manager.id);
      if (!mounted) return;
      await Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => ThreadScreen(thread: thread.toThreadInfo())));
    } on AppException catch (e) {
      if (mounted) showToast(context, e.message);
    } finally {
      if (mounted) setState(() => _messaging = false);
    }
  }

  Future<void> _submitRating() async {
    if (_myStars == 0) {
      showToast(context, 'Pick 1 to 5 stars first');
      return;
    }
    setState(() => _rating = true);
    try {
      await context.read<AppState>().rateManager(
            managerId: widget.manager.id,
            parcelId: _parcel.parcelId,
            stars: _myStars,
            note: _comment.text.trim().isEmpty ? null : _comment.text.trim(),
          );
      if (!mounted) return;
      showToast(context, 'Rating saved for ${_monthNames[DateTime.now().month - 1]}');
      setState(() {
        _myStars = 0;
        _comment.clear();
      });
      _load();
    } on AppException catch (e) {
      if (mounted) showToast(context, e.errorFor('stars') ?? e.errorFor('note') ?? e.message);
    } finally {
      if (mounted) setState(() => _rating = false);
    }
  }

  double? get _score => perf?.avgStars ?? widget.manager.avgRating;

  @override
  Widget build(BuildContext context) {
    _live = context.watch<AppState>().isAuthenticated;
    final m = widget.manager;
    final score = _live ? _score : (m.avgRating ?? 4.6);
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 4, 22, 12),
            child: Row(children: [
              BackSquareButton(onTap: () => Navigator.of(context).maybePop()),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('HIRED MANAGER', style: AppText.kicker(size: 9, letterSpacing: .22)),
                  const SizedBox(height: 2),
                  Text(m.fullName,
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.serif(size: 22, height: 1.2)),
                ]),
              ),
              if (loading && _live)
                const SizedBox(
                    width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.forest)),
            ]),
          ),
          const Divider(height: 1, color: AppColors.line),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _load,
              color: AppColors.forest,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 18, 22, 30),
                physics: const AlwaysScrollableScrollPhysics(),
                children: [
                  _profileCard(m),
                  if (widget.parcels.length > 1) ...[
                    const SizedBox(height: 12),
                    _parcelSwitcher(),
                  ],
                  const SizedBox(height: 18),
                  UnderlineTabs(
                    labels: ['Payments', score == null ? 'Rating' : 'Rating · ${score.toStringAsFixed(1)}'],
                    selected: _tab,
                    onChanged: (i) => setState(() => _tab = i),
                  ),
                  const SizedBox(height: 18),
                  if (error != null) ...[ErrorNotice(error!), const SizedBox(height: 14)],
                  ...(_tab == 0 ? _paymentsTab() : _ratingTab(score)),
                ],
              ),
            ),
          ),
        ]),
      ),
    );
  }

  // ── Profile ────────────────────────────────────────────────────────────────

  Widget _profileCard(ManagerModel m) {
    final parcels = widget.parcels.map((p) => p.parcelName).join(' · ');
    final since = pay?.assignedAt;
    final phone = pay?.managerPhone ?? m.phone;
    return AppCard(
      padding: const EdgeInsets.all(18),
      child: Column(children: [
        Row(children: [
          UserAvatar(photoId: m.photoId, initials: m.initials, size: 64, initialsSize: 21),
          const SizedBox(width: 16),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(m.fullName, style: AppText.serif(size: 22, height: 1.15)),
              const SizedBox(height: 4),
              Text('Manages $parcels',
                  style: AppText.sans(size: 12, color: AppColors.muted, weight: FontWeight.w400, height: 1.4)),
              if (since != null || !_live) ...[
                const SizedBox(height: 4),
                Text('Hired since ${since == null ? 'Mar 2026' : _monthYear(since)}',
                    style: AppText.sans(size: 11.5, color: AppColors.faint, weight: FontWeight.w500)),
              ],
            ]),
          ),
        ]),
        const SizedBox(height: 16),
        Row(children: [
          Expanded(
            child: AppButton.outline('Call', icon: Icons.call_outlined, expand: true, onTap: phone == null ? null : _call),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: AppButton.outline('Message',
                icon: Icons.chat_bubble_outline,
                expand: true,
                loading: _messaging,
                onTap: _live ? _message : null),
          ),
        ]),
      ]),
    );
  }

  Widget _parcelSwitcher() => Wrap(spacing: 8, runSpacing: 8, children: [
        for (final p in widget.parcels)
          ChoiceChip(
            label: Text(p.parcelName),
            selected: p == _parcel,
            onSelected: (_) => _switchParcel(p),
            showCheckmark: false,
            labelStyle: AppText.sans(
                size: 12,
                weight: FontWeight.w600,
                color: p == _parcel ? AppColors.brassDeep : AppColors.muted),
            selectedColor: AppColors.brassWash,
            backgroundColor: Colors.transparent,
            side: BorderSide(color: p == _parcel ? AppColors.brass : AppColors.line),
            shape: RoundedRectangleBorder(borderRadius: context.corners.br),
          ),
      ]);

  // ── Payments ───────────────────────────────────────────────────────────────

  List<Widget> _paymentsTab() {
    final p = pay;
    final now = DateTime.now();
    // TODO(api): the server has no due date — salary accrues daily and can be
    // paid any time. The 1st of next month is shown as the usual payday.
    final nextDue = DateTime(now.year, now.month + 1, 1);
    final month = _monthNames[now.month - 1];

    if (_live && p == null) {
      return [if (error == null) _note('Loading…')];
    }

    final salary = _live ? p!.salary?.monthlyPkr : 45000.0;
    final paid = _live ? p!.paidPkr : 415000.0;

    return [
      Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(color: AppColors.forest, borderRadius: context.corners.br),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('MONTHLY SALARY', style: AppText.kicker(color: AppColors.brass, size: 9, letterSpacing: .2)),
          const SizedBox(height: 8),
          Text(salary == null ? 'No salary set' : money(salary.round()),
              style: AppText.serif(size: 32, color: AppColors.cream, height: 1.1)),
          const SizedBox(height: 16),
          Row(children: [
            Expanded(child: _darkFigure('Next due', _dayMonth(nextDue))),
            Expanded(child: _darkFigure('Paid so far', money(paid.round()), end: true)),
          ]),
          if (_live && p!.reimbursements.owedPkr > 0) ...[
            const SizedBox(height: 12),
            Text('Plus ${money(p.reimbursements.owedPkr.round())} of expenses they paid themselves',
                style: AppText.sans(size: 11.5, color: AppColors.cream.withOpacity(.75), weight: FontWeight.w400)),
          ],
          const SizedBox(height: 18),
          if (!_live || p!.isActive) _payButton(p, month),
          if (_live && p!.isActive) ...[
            const SizedBox(height: 10),
            Text(_payNote(p),
                style: AppText.sans(size: 11, color: AppColors.cream.withOpacity(.7), weight: FontWeight.w400, height: 1.45)),
          ],
          if (_live && !p!.isActive)
            Text('No longer manages ${p.parcelName}.',
                style: AppText.sans(size: 12, color: AppColors.cream.withOpacity(.8), weight: FontWeight.w400)),
        ]),
      ),
      if (_live && p!.isActive) ...[
        if (p.salaryProposal?.isPending ?? false) ...[
          const SizedBox(height: 12),
          _pendingOffer(p),
        ],
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: AppButton.outline('Change salary',
                icon: Icons.edit_outlined, expand: true, onTap: _paying ? null : () => _changeSalary(p)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: AppButton.outline(p.isOwed ? 'Pay & remove' : 'Remove',
                icon: Icons.person_remove_outlined,
                color: AppColors.clay,
                expand: true,
                onTap: _paying ? null : () => _remove(p)),
          ),
        ]),
      ],
      const SectionHeader('Payment history'),
      ..._history(p, nextDue, month),
    ];
  }

  List<Widget> _history(ManagerPay? p, DateTime nextDue, String month) {
    final rows = <Widget>[];
    if (!_live) {
      for (final m in mockPaymentHistory) {
        rows.add(_payRow(m.title, m.detail, m.amountPkr, upcoming: m.upcoming));
      }
    } else {
      if (p!.owedPkr > 0) {
        rows.add(_payRow('$month salary', 'Due ${_dayMonth(nextDue)} · owed so far', p.owedPkr.round(), upcoming: true));
      }
      for (final pm in p.payments.where((x) => !x.isVoided)) {
        final title = pm.isSettlement
            ? 'Final settlement'
            : (pm.note != null && pm.note!.trim().isNotEmpty ? pm.note!.trim() : 'Salary payment');
        final when = pm.paidOn == null ? 'Paid' : 'Paid ${_dayMonth(pm.paidOn!)}';
        rows.add(_payRow(title, '$when · ${pm.methodLabel}', pm.amountPkr.round(), upcoming: false));
      }
    }
    if (rows.isEmpty) return [_note('No payments yet.')];
    return [
      AppCard(
        padding: EdgeInsets.zero,
        child: Column(children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) const Divider(height: 1, color: AppColors.line),
            rows[i],
          ],
        ]),
      ),
    ];
  }

  Widget _payRow(String title, String detail, int amount, {required bool upcoming}) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        child: Row(children: [
          IconTile(upcoming ? Icons.schedule : Icons.check_circle_outline, size: 36),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: AppText.sans(size: 13, weight: FontWeight.w600)),
              const SizedBox(height: 3),
              Text(detail, style: AppText.sans(size: 11, color: AppColors.faint, weight: FontWeight.w400)),
            ]),
          ),
          const SizedBox(width: 10),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(money(amount), style: AppText.serif(size: 16)),
            const SizedBox(height: 3),
            Text(upcoming ? 'UPCOMING' : 'PAID',
                style: AppText.kicker(
                    color: upcoming ? AppColors.amber : AppColors.moss, size: 8.5, letterSpacing: .16)),
          ]),
        ]),
      );

  /// The gold button: pay what is owed, check an open Safepay payment, or
  /// nothing to pay yet.
  Widget _payButton(ManagerPay? p, String month) {
    if (!_live) return AppButton.gold('Pay $month salary', icon: Icons.payments_outlined, expand: true, onTap: null);
    final checkout = p!.openCheckout;
    if (checkout != null) {
      return AppButton.gold('Check payment of ${money(checkout.amountPkr.round())}',
          icon: Icons.refresh, expand: true, loading: _paying, onTap: _paying ? null : () => _checkTransfer(checkout.id));
    }
    if (!p.isOwed) {
      return const AppButton.gold('Nothing owed yet', icon: Icons.check, expand: true, onTap: null);
    }
    return AppButton.gold('Pay $month salary · ${money(p.totalOwedPkr.round())}',
        icon: Icons.lock_outline,
        expand: true,
        loading: _paying,
        onTap: p.inAppPayments && !_paying ? () => _payInApp(p) : null);
  }

  String _payNote(ManagerPay p) {
    if (!p.inAppPayments) return 'Safepay payments are not switched on for this server yet.';
    final account = p.payoutAccount;
    if (account == null) {
      return '$_first has not added payout details yet. You can still pay — Cropsify holds it and sends it '
          'as soon as they do.';
    }
    return 'Paid through Safepay. Cropsify sends it to their ${account.summary} (${account.accountTitle})'
        '${account.onHold ? ', once their new details clear the safety hold' : ''}.';
  }

  /// A salary offer the manager has not answered yet.
  Widget _pendingOffer(ManagerPay p) {
    final o = p.salaryProposal!;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
      decoration: BoxDecoration(
        color: AppColors.brassWash,
        border: Border.all(color: AppColors.brass.withOpacity(.35)),
        borderRadius: context.corners.br,
      ),
      child: Row(children: [
        const Icon(Icons.hourglass_top, size: 16, color: AppColors.brassDeep),
        const SizedBox(width: 10),
        Expanded(
          child: Text('New salary of ${money(o.monthlyPkr.round())} waiting for $_first to accept',
              style: AppText.sans(size: 12, color: AppColors.brassDeep, weight: FontWeight.w600, height: 1.4)),
        ),
        TextButton(
          style: TextButton.styleFrom(minimumSize: const Size(44, 44)),
          onPressed: _withdrawing ? null : () => _withdrawProposal(p),
          child: Text('WITHDRAW', style: AppText.kicker(color: AppColors.clay, size: 9, letterSpacing: .14)),
        ),
      ]),
    );
  }

  Widget _darkFigure(String label, String value, {bool end = false}) => Column(
        crossAxisAlignment: end ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          Text(label.toUpperCase(),
              style: AppText.kicker(color: AppColors.cream.withOpacity(.6), size: 8.5, letterSpacing: .16)),
          const SizedBox(height: 4),
          Text(value, style: AppText.serif(size: 18, color: AppColors.cream)),
        ],
      );

  // ── Rating ─────────────────────────────────────────────────────────────────

  List<Widget> _ratingTab(double? score) {
    // Stars given per month: the server's reviews, or the sample ones.
    final stars = _live
        ? (reviews ?? const <ManagerReview>[]).map((r) => r.stars).toList()
        : mockReviews.map((r) => r.stars).toList();
    final counts = [for (var s = 5; s >= 1; s--) stars.where((x) => x == s).length];
    final most = counts.fold<int>(0, (a, b) => a > b ? a : b);
    final reviewCount = _live ? (perf?.ratingCount ?? stars.length) : 12;

    return [
      AppCard(
        padding: const EdgeInsets.all(18),
        child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          Column(children: [
            Text(score == null ? '—' : score.toStringAsFixed(1), style: AppText.serif(size: 48, height: 1)),
            const SizedBox(height: 6),
            StarRating(value: score ?? 0, size: 14),
            const SizedBox(height: 6),
            Text('$reviewCount review${reviewCount == 1 ? '' : 's'}',
                style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400)),
          ]),
          const SizedBox(width: 22),
          Expanded(
            child: Column(children: [
              for (var i = 0; i < 5; i++)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(children: [
                    SizedBox(
                        width: 24,
                        child: Text('${5 - i}★', style: AppText.sans(size: 11, color: AppColors.muted))),
                    Expanded(child: BarMeter(pct: most == 0 ? 0 : counts[i] / most, color: AppColors.brass, height: 5)),
                    SizedBox(
                      width: 22,
                      child: Text('${counts[i]}',
                          textAlign: TextAlign.right, style: AppText.sans(size: 11, color: AppColors.muted)),
                    ),
                  ]),
                ),
            ]),
          ),
        ]),
      ),
      const SectionHeader('How they are doing'),
      AppCard(
        padding: EdgeInsets.zero,
        child: Column(children: [
          for (final (i, name) in mockCategoryScores.keys.indexed) ...[
            if (i > 0) const Divider(height: 1, color: AppColors.line),
            _categoryRow(name, _categoryScore(name)),
          ],
        ]),
      ),
      const SectionHeader('Rate this month'),
      AppCard(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('How did ${widget.manager.fullName.split(' ').first} do in ${_monthNames[DateTime.now().month - 1]}?',
              style: AppText.sans(size: 13, weight: FontWeight.w600)),
          const SizedBox(height: 4),
          StarRating(value: _myStars.toDouble(), size: 28, onChanged: (n) => setState(() => _myStars = n)),
          const SizedBox(height: 8),
          TextField(
            controller: _comment,
            maxLines: 3,
            style: AppText.sans(size: 14, color: AppColors.ink, weight: FontWeight.w400, height: 1.5),
            cursorColor: AppColors.brass,
            decoration: InputDecoration(
              hintText: 'What went well, what to improve (optional)',
              hintStyle: AppText.sans(size: 13, color: AppColors.faint, weight: FontWeight.w400),
              filled: true,
              fillColor: AppColors.paper,
              contentPadding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              border: OutlineInputBorder(
                  borderRadius: context.corners.br, borderSide: const BorderSide(color: AppColors.hair)),
              enabledBorder: OutlineInputBorder(
                  borderRadius: context.corners.br, borderSide: const BorderSide(color: AppColors.hair)),
              focusedBorder: OutlineInputBorder(
                  borderRadius: context.corners.br, borderSide: const BorderSide(color: AppColors.brass)),
            ),
          ),
          const SizedBox(height: 12),
          AppButton.primary('Submit rating',
              expand: true, loading: _rating, onTap: _live && !_rating ? _submitRating : null),
        ]),
      ),
      const SectionHeader('Recent reviews'),
      ..._reviews(),
    ];
  }

  /// A category's score out of five, or null when nothing measures it.
  double? _categoryScore(String name) {
    if (!_live) return mockCategoryScores[name];
    final p = perf;
    if (name == 'Finishes tasks on time' && p != null && p.tasksApproved > 0) {
      return (p.tasksOnTime / p.tasksApproved * 5).clamp(0.0, 5.0);
    }
    return null; // TODO(api): see mockCategoryScores.
  }

  Widget _categoryRow(String name, double? score) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        child: Row(children: [
          Expanded(child: Text(name, style: AppText.sans(size: 13, weight: FontWeight.w500))),
          if (score == null)
            Text('Not measured yet', style: AppText.sans(size: 11.5, color: AppColors.faint, weight: FontWeight.w400))
          else ...[
            StarRating(value: score, size: 13),
            const SizedBox(width: 10),
            SizedBox(
              width: 28,
              child: Text(score.toStringAsFixed(1), textAlign: TextAlign.right, style: AppText.serif(size: 15)),
            ),
          ],
        ]),
      );

  List<Widget> _reviews() {
    final items = _live
        ? [
            for (final r in reviews ?? const <ManagerReview>[])
              (
                month: r.month == null ? 'Monthly review' : _monthYear(r.month!),
                stars: r.stars,
                note: r.noteHidden ? null : r.note,
              ),
          ]
        : mockReviews;
    if (_live && reviews == null && !loading) return [_note('Could not load their reviews.')];
    if (items.isEmpty) return [_note('Not rated yet. Rate them once a month — it feeds their score.')];
    return [
      for (final r in items)
        AppCard(
          margin: const EdgeInsets.only(bottom: 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              StarRating(value: r.stars.toDouble(), size: 13),
              const Spacer(),
              Text(r.month.toUpperCase(), style: AppText.kicker(size: 8.5, letterSpacing: .16)),
            ]),
            if (r.note != null && r.note!.trim().isNotEmpty) ...[
              const SizedBox(height: 10),
              Text('“${r.note!.trim()}”',
                  style: AppText.serif(size: 17, height: 1.4, style: FontStyle.italic, color: AppColors.ink)),
            ],
          ]),
        ),
    ];
  }

  Widget _note(String text) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Text(text, style: AppText.sans(size: 12, color: AppColors.muted, weight: FontWeight.w400, height: 1.5)),
      );
}
