import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/api/app_exception.dart';
import '../data/landowner_mocks.dart';
import '../data/models/manager_model.dart';
import '../data/models/manager_pay_model.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import '../widgets/common.dart' show showToast;
import '../widgets/manager_ui.dart';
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
      backgroundColor: MColors.page,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(MShape.card))),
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
        backgroundColor: Colors.transparent,
        builder: (c) => _ConfirmSheet(
          icon: Icons.lock_outline_rounded,
          title: 'Pay ${money(p.totalOwedPkr.round())} to $_first and remove',
          lines: [
            'Salary owed: ${money(p.owedPkr.round())}',
            if (p.reimbursements.owedPkr > 0) 'Expenses they paid: ${money(p.reimbursements.owedPkr.round())}',
          ],
          note: '${p.managerName} loses access to ${p.parcelName} as soon as the payment is confirmed. '
              'Their past tasks, payments and reviews stay on record.',
          actions: [
            MPrimaryButton(
                label: 'Pay & remove via Safepay', icon: Icons.lock_outline_rounded, onTap: () => Navigator.pop(c, true)),
            MSecondaryButton(label: 'Cancel', onTap: () => Navigator.pop(c, false)),
          ],
        ),
      );
      if (go == true && mounted) await _payInApp(p, settle: true);
      return;
    }
    final ok = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (c) => _ConfirmSheet(
        icon: Icons.person_remove_outlined,
        tone: MTone.clay,
        title: 'Remove $_first?',
        note: 'Nothing is owed. They lose access to ${p.parcelName}; their past tasks, payments and reviews '
            'stay on record.',
        actions: [
          MSecondaryButton(
              label: 'Remove from ${p.parcelName}', color: MColors.clay, onTap: () => Navigator.pop(c, true)),
          MPrimaryButton(label: 'Keep them', onTap: () => Navigator.pop(c, false)),
        ],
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
      backgroundColor: MColors.page,
      body: SafeArea(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(MShape.gutter, 8, MShape.gutter, 8),
            child: Row(children: [
              MIconButton(
                icon: Icons.arrow_back_rounded,
                tooltip: 'Back',
                onTap: () => Navigator.of(context).maybePop(),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Hired manager', style: MText.secondary(color: MColors.brassDeep, weight: FontWeight.w600)),
                  Text(m.fullName, maxLines: 1, overflow: TextOverflow.ellipsis, style: MText.pageTitle()),
                ]),
              ),
              if (loading && _live)
                const SizedBox(
                    width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: MColors.forest)),
            ]),
          ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _load,
              color: MColors.forest,
              child: ListView(
                padding: mPagePadding,
                physics: const AlwaysScrollableScrollPhysics(),
                children: [
                  _profileCard(m),
                  if (widget.parcels.length > 1) ...[
                    const SizedBox(height: 12),
                    _parcelSwitcher(),
                  ],
                  mGap,
                  MSegmented<int>(
                    options: const [0, 1],
                    value: _tab,
                    label: (i) => i == 0 ? 'Payments' : (score == null ? 'Rating' : 'Rating · ${score.toStringAsFixed(1)}'),
                    onChanged: (i) => setState(() => _tab = i),
                  ),
                  mGap,
                  if (error != null) ...[MBanner(error!, kind: MBannerKind.error), mGap],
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
    final since = pay?.assignedAt;
    final phone = pay?.managerPhone ?? m.phone;
    return MCard(
      child: Column(children: [
        Row(children: [
          UserAvatar(photoId: m.photoId, initials: m.initials, size: 60, initialsSize: 20),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(m.fullName, style: MText.cardTitle()),
              const SizedBox(height: 6),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final p in widget.parcels) MPill(p.parcelName, tone: MTone.leaf, icon: Icons.layers_outlined),
              ]),
              if (since != null || !_live) ...[
                const SizedBox(height: 6),
                MMeta(Icons.event_available_outlined, 'Hired since ${since == null ? 'Mar 2026' : _monthYear(since)}'),
              ],
            ]),
          ),
        ]),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(
            child: MSecondaryButton(
                label: 'Call', icon: Icons.call_outlined, color: MColors.forest, compact: true,
                onTap: phone == null ? null : _call),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: MPrimaryButton(
                label: 'Message',
                icon: Icons.chat_bubble_outline_rounded,
                compact: true,
                loading: _messaging,
                onTap: _live ? _message : null),
          ),
        ]),
      ]),
    );
  }

  Widget _parcelSwitcher() => Wrap(spacing: 8, runSpacing: 8, children: [
        for (final p in widget.parcels)
          MChoiceChip(
            label: p.parcelName,
            icon: Icons.layers_outlined,
            selected: p == _parcel,
            onTap: () => _switchParcel(p),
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
      return [if (error == null) _note('Loading…', Icons.hourglass_empty)];
    }

    final salary = _live ? p!.salary?.monthlyPkr : 45000.0;
    final paid = _live ? p!.paidPkr : 415000.0;

    return [
      MCard(
        color: MColors.hero,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const MPill('Monthly salary', tone: MTone(Color(0x24FFFFFF), Colors.white), icon: Icons.payments_outlined),
          const SizedBox(height: 10),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(salary == null ? 'No salary set' : money(salary.round()),
                style: MText.figure(size: 32, color: Colors.white)),
          ),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(child: _darkFigure('Next due', _dayMonth(nextDue))),
            Expanded(child: _darkFigure('Paid so far', money(paid.round()), end: true)),
          ]),
          if (_live && p!.reimbursements.owedPkr > 0) ...[
            const SizedBox(height: 10),
            Text('Plus ${money(p.reimbursements.owedPkr.round())} of expenses they paid themselves',
                style: MText.secondary(color: MColors.heroText)),
          ],
          const SizedBox(height: 16),
          if (!_live || p!.isActive) _payButton(p, month),
          if (_live && p!.isActive) ...[
            const SizedBox(height: 10),
            Text(_payNote(p), style: MText.pill(color: MColors.heroText, weight: FontWeight.w400)),
          ],
          if (_live && !p!.isActive)
            Text('No longer manages ${p.parcelName}.', style: MText.secondary(color: MColors.heroText)),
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
            child: MSecondaryButton(
                label: 'Change salary',
                icon: Icons.edit_outlined,
                color: MColors.forest,
                compact: true,
                onTap: _paying ? null : () => _changeSalary(p)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: MSecondaryButton(
                label: p.isOwed ? 'Pay & remove' : 'Remove',
                icon: Icons.person_remove_outlined,
                color: MColors.clay,
                compact: true,
                onTap: _paying ? null : () => _remove(p)),
          ),
        ]),
      ],
      mGap,
      const MSectionLabel('Payment history', strong: true),
      const SizedBox(height: 8),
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
    if (rows.isEmpty) return [_note('No payments yet.', Icons.receipt_long_outlined)];
    return [
      MCard(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        child: Column(children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) const Divider(height: 1, color: MColors.skeleton),
            rows[i],
          ],
        ]),
      ),
    ];
  }

  Widget _payRow(String title, String detail, int amount, {required bool upcoming}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(children: [
          MIconBadge(upcoming ? Icons.schedule_rounded : Icons.check_circle_outline_rounded,
              size: 36, tone: upcoming ? MTone.amber : MTone.leaf),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: MText.body(weight: FontWeight.w600).copyWith(fontSize: 14)),
              Text(detail, style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
            ]),
          ),
          const SizedBox(width: 8),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(money(amount), style: MText.body(weight: FontWeight.w700).copyWith(fontSize: 14)),
            const SizedBox(height: 4),
            MPill(upcoming ? 'Upcoming' : 'Paid', tone: upcoming ? MTone.amber : MTone.leaf),
          ]),
        ]),
      );

  /// The white button on the salary card: pay what is owed, check an open
  /// Safepay payment, or nothing to pay yet.
  Widget _payButton(ManagerPay? p, String month) {
    Widget button(String label, IconData icon, VoidCallback? onTap, {bool busy = false}) => FilledButton(
          onPressed: busy ? null : onTap,
          style: FilledButton.styleFrom(
            backgroundColor: Colors.white,
            foregroundColor: MColors.hero,
            disabledBackgroundColor: const Color(0x33FFFFFF),
            disabledForegroundColor: const Color(0xCCFFFFFF),
            minimumSize: const Size(double.infinity, 50),
            shape: const StadiumBorder(),
          ),
          child: busy
              ? const SizedBox(
                  width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.2, color: MColors.hero))
              : Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(icon, size: 18),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MText.button(color: onTap == null ? const Color(0xCCFFFFFF) : MColors.hero, size: 14)),
                  ),
                ]),
        );

    if (!_live) return button('Pay $month salary', Icons.payments_outlined, null);
    final checkout = p!.openCheckout;
    if (checkout != null) {
      return button('Check payment of ${money(checkout.amountPkr.round())}', Icons.refresh_rounded,
          _paying ? null : () => _checkTransfer(checkout.id),
          busy: _paying);
    }
    if (!p.isOwed) return button('Nothing owed yet', Icons.check_rounded, null);
    return button('Pay $month salary · ${money(p.totalOwedPkr.round())}', Icons.lock_outline_rounded,
        p.inAppPayments && !_paying ? () => _payInApp(p) : null,
        busy: _paying);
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
    return MCard(
      color: MColors.brassWash,
      padding: const EdgeInsets.fromLTRB(14, 8, 6, 8),
      child: Row(children: [
        const Icon(Icons.hourglass_top_rounded, size: 18, color: MColors.brassDeep),
        const SizedBox(width: 10),
        Expanded(
          child: Text('New salary of ${money(o.monthlyPkr.round())} waiting for $_first to accept',
              style: MText.secondary(color: MColors.brassDeep, weight: FontWeight.w600)),
        ),
        TextButton(
          style: TextButton.styleFrom(minimumSize: const Size(44, 44), foregroundColor: MColors.clay),
          onPressed: _withdrawing ? null : () => _withdrawProposal(p),
          child: Text('Withdraw', style: MText.secondary(color: MColors.clay, weight: FontWeight.w700)),
        ),
      ]),
    );
  }

  Widget _darkFigure(String label, String value, {bool end = false}) => Column(
        crossAxisAlignment: end ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          Text(label, style: MText.pill(color: MColors.heroText, weight: FontWeight.w400)),
          const SizedBox(height: 2),
          Text(value, style: MText.body(color: Colors.white, weight: FontWeight.w600)),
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
      MCard(
        child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          Column(children: [
            Text(score == null ? '—' : score.toStringAsFixed(1), style: MText.figure(size: 44, color: MColors.forest)),
            const SizedBox(height: 4),
            StarRating(value: score ?? 0, size: 14),
            const SizedBox(height: 4),
            Text('$reviewCount review${reviewCount == 1 ? '' : 's'}', style: MText.pill(color: MColors.muted)),
          ]),
          const SizedBox(width: 20),
          Expanded(
            child: Column(children: [
              for (var i = 0; i < 5; i++)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(children: [
                    SizedBox(width: 26, child: Text('${5 - i}★', style: MText.pill(color: MColors.muted))),
                    Expanded(
                      child: ClipRRect(
                        borderRadius: MShape.r(999),
                        child: LinearProgressIndicator(
                          value: most == 0 ? 0 : counts[i] / most,
                          minHeight: 6,
                          backgroundColor: MColors.track,
                          color: MColors.brass,
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 22,
                      child: Text('${counts[i]}', textAlign: TextAlign.right, style: MText.pill(color: MColors.muted)),
                    ),
                  ]),
                ),
            ]),
          ),
        ]),
      ),
      mGap,
      const MSectionLabel('How they are doing', strong: true),
      const SizedBox(height: 8),
      MCard(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        child: Column(children: [
          for (final (i, name) in mockCategoryScores.keys.indexed) ...[
            if (i > 0) const Divider(height: 1, color: MColors.skeleton),
            _categoryRow(name, _categoryScore(name)),
          ],
        ]),
      ),
      mGap,
      const MSectionLabel('Rate this month', strong: true),
      const SizedBox(height: 8),
      MCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('How did ${widget.manager.fullName.split(' ').first} do in ${_monthNames[DateTime.now().month - 1]}?',
              style: MText.body(weight: FontWeight.w600)),
          const SizedBox(height: 6),
          StarRating(value: _myStars.toDouble(), size: 30, onChanged: (n) => setState(() => _myStars = n)),
          const SizedBox(height: 10),
          TextField(
            controller: _comment,
            maxLines: 3,
            style: MText.body(),
            cursorColor: MColors.forest,
            decoration: const InputDecoration(hintText: 'What went well, what to improve (optional)'),
          ),
          const SizedBox(height: 12),
          MPrimaryButton(
              label: 'Submit rating',
              icon: Icons.star_rounded,
              loading: _rating,
              onTap: _live && !_rating ? _submitRating : null),
        ]),
      ),
      mGap,
      const MSectionLabel('Recent reviews', strong: true),
      const SizedBox(height: 8),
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
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(children: [
          Expanded(child: Text(name, style: MText.body(weight: FontWeight.w500).copyWith(fontSize: 14))),
          if (score == null)
            Text('Not measured yet', style: MText.pill(color: MColors.muted, weight: FontWeight.w400))
          else ...[
            StarRating(value: score, size: 13),
            const SizedBox(width: 8),
            SizedBox(
              width: 28,
              child: Text(score.toStringAsFixed(1),
                  textAlign: TextAlign.right, style: MText.body(weight: FontWeight.w700).copyWith(fontSize: 14)),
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
    if (_live && reviews == null && !loading) return [_note('Could not load their reviews.', Icons.cloud_off_rounded)];
    if (items.isEmpty) {
      return [_note('Not rated yet. Rate them once a month — it feeds their score.', Icons.star_outline_rounded)];
    }
    return [
      for (final r in items) ...[
        MCard(
          radius: MShape.tile,
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              StarRating(value: r.stars.toDouble(), size: 14),
              const Spacer(),
              MPill(r.month, tone: MTone.neutral),
            ]),
            if (r.note != null && r.note!.trim().isNotEmpty) ...[
              const SizedBox(height: 10),
              Text('“${r.note!.trim()}”',
                  style: MText.body(color: MColors.body).copyWith(fontStyle: FontStyle.italic, fontSize: 14)),
            ],
          ]),
        ),
        const SizedBox(height: 10),
      ],
    ];
  }

  Widget _note(String text, IconData icon) => MEmptyState(icon: icon, compact: true, message: text);
}

/// A short confirmation on a rounded mint sheet: an icon, the question, the
/// figures behind it, what happens next, and the choices stacked below.
class _ConfirmSheet extends StatelessWidget {
  final IconData icon;
  final MTone tone;
  final String title;
  final List<String> lines;
  final String note;
  final List<Widget> actions;

  const _ConfirmSheet({
    required this.icon,
    required this.title,
    required this.note,
    required this.actions,
    this.tone = MTone.leaf,
    this.lines = const [],
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: MColors.page,
        borderRadius: BorderRadius.vertical(top: Radius.circular(MShape.card)),
      ),
      padding: const EdgeInsets.fromLTRB(MShape.gutter, 12, MShape.gutter, 20),
      child: SafeArea(
        top: false,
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
            MIconBadge(icon, size: 40, tone: tone),
            const SizedBox(width: 12),
            Expanded(child: Text(title, style: MText.pageTitle())),
          ]),
          if (lines.isNotEmpty) ...[
            const SizedBox(height: 12),
            MCard(
              padding: const EdgeInsets.all(14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (final l in lines)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Text(l, style: MText.body(weight: FontWeight.w600).copyWith(fontSize: 14)),
                  ),
              ]),
            ),
          ],
          const SizedBox(height: 10),
          Text(note, style: MText.secondary()),
          const SizedBox(height: 16),
          for (var i = 0; i < actions.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            actions[i],
          ],
        ]),
      ),
    );
  }
}
