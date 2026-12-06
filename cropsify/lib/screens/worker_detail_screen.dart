import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/wage_model.dart' show WageLineChoice, WorkerOwed;
import '../data/models/worker_performance_model.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import '../widgets/common.dart' show showToast;
import '../widgets/manager_ui.dart';
import 'worker_wages_screen.dart';

/// A worker, as the manager sees them (M1 FE-6, FE-7): pay, the month-by-month
/// trend of ratings, attendance and jobs, and the form to rate them, with the
/// training that would help. Every figure is the server's.
class WorkerDetailScreen extends StatefulWidget {
  final Worker worker;
  const WorkerDetailScreen({super.key, required this.worker});
  @override
  State<WorkerDetailScreen> createState() => _WorkerDetailScreenState();
}

class _WorkerDetailScreenState extends State<WorkerDetailScreen> {
  final feedback = TextEditingController();
  final trainingNote = TextEditingController();
  final Set<String> _topics = {};
  int _stars = 0;
  bool _saving = false;
  String? _feedbackError;

  WorkerPerformance? _performance;
  List<WorkerRating> _ratings = const [];
  String? _loadError;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    feedback.dispose();
    trainingNote.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final app = context.read<AppState>();
    setState(() { _loading = true; _loadError = null; });
    _loadOwed();
    try {
      final results = await Future.wait([
        app.workerPerformance(widget.worker.id),
        app.workerRatings(widget.worker.id),
      ]);
      if (!mounted) return;
      setState(() {
        _performance = results[0] as WorkerPerformance;
        _ratings = results[1] as List<WorkerRating>;
      });
    } on AppException catch (e) {
      if (mounted) setState(() => _loadError = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _save() async {
    if (_stars == 0) {
      showToast(context, 'Choose 1 to 5 stars');
      return;
    }
    setState(() { _saving = true; _feedbackError = null; });
    try {
      await context.read<AppState>().rateWorker(
        widget.worker.id,
        stars: _stars,
        feedback: feedback.text,
        trainingTopics: _topics.toList(),
        trainingNote: trainingNote.text,
      );
      if (!mounted) return;
      showToast(context, 'Feedback saved for ${widget.worker.name}');
      feedback.clear();
      trainingNote.clear();
      setState(() { _stars = 0; _topics.clear(); });
      await _load();
    } on AppException catch (e) {
      if (mounted) {
        setState(() => _feedbackError = e.errorFor('feedback') ?? e.errorFor('trainingTopics') ?? e.message);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  // ── Pay, and Pay & remove — a wage request to the landowner ────────────────
  //
  // What is owed is the server's: days worked since the worker was last paid ×
  // their daily wage, a late day less the late deduction. The manager does not
  // pay it: "Pay" sends it to the landowner as a wage request (like an
  // expense), the landowner approves and pays on Safepay, and Cropsify sends it
  // to the worker's own account. "Pay & remove" sends the request and then
  // takes the worker off the parcel, and is a plain "Remove" when nothing is
  // owed.

  WorkerOwed? _owed;
  String? _owedError;
  bool _paying = false;

  /// Only the manager pays, and only a worker the server knows (not sample rows).
  bool get _canPay {
    final app = context.read<AppState>();
    return app.role == 'manager' && app.workerRecord(widget.worker.id) != null;
  }

  Future<void> _loadOwed() async {
    if (!_canPay) return;
    try {
      final o = await context.read<AppState>().workerOwed(widget.worker.id);
      if (mounted) setState(() { _owed = o; _owedError = null; });
    } on AppException catch (e) {
      if (mounted) setState(() => _owedError = e.isNetwork ? 'No connection — pull to refresh' : e.message);
    }
  }

  String _short(String? iso) {
    final d = iso == null ? null : DateTime.tryParse(iso);
    if (d == null) return '';
    const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${d.day} ${m[d.month - 1]}';
  }

  /// Pay: send what is owed to the landowner as a wage request, the same way
  /// an expense goes for approval. The landowner approves and pays it, and
  /// Cropsify sends it to the worker's own account — the manager never pays.
  /// [settle]: Pay & remove — the request covers their days, so they can then
  /// be taken off the parcel; their pay still reaches them once approved.
  Future<void> _pay({required bool settle}) async {
    final o = _owed;
    if (o == null) return;
    final w = widget.worker;

    // Nothing owed: Remove is all there is to do.
    if (!o.owesAnything) {
      if (!settle) return;
      final ok = await _confirm('Remove ${w.name}?',
          'Nothing is owed to them. They are taken off this parcel and can no longer check in or get jobs. '
          'Their attendance, pay and ratings stay on record.', 'Remove');
      if (ok) await _remove();
      return;
    }

    final send = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(settle ? 'Pay ${money(o.owedPkr.round())} & remove' : 'Pay ${money(o.owedPkr.round())}',
                style: MText.cardTitle().copyWith(fontSize: 20)),
            const SizedBox(height: 4),
            Text(
              '${o.days.worked} day${o.days.worked == 1 ? '' : 's'} worked · ${_short(o.periodStart)} – ${_short(o.periodEnd)}',
              style: MText.secondary(),
            ),
            const SizedBox(height: 12),
            MBanner(
              'This goes to the landowner as a wage request. Once they approve and pay it, '
              'Cropsify sends it to ${o.account == null ? "${w.name}'s account" : '${o.account!.methodLabel} ${o.account!.masked}'}.'
              '${settle ? ' ${w.name} is taken off this parcel now; their pay still reaches them.' : ''}',
              icon: Icons.info_outline,
            ),
            const SizedBox(height: 14),
            MPrimaryButton(
              label: 'Send request to the landowner',
              icon: Icons.send_outlined,
              onTap: o.canCropsify ? () => Navigator.pop(c, true) : null,
            ),
            if (!o.canCropsify)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  o.linked
                      ? '${w.name} has not added payout details yet — ask them to add their account in the Wallet tab of their app.'
                      : '${w.name} has no Cropsify login yet — invite them to the app so they can add their account.',
                  style: MText.pill(color: MColors.muted, weight: FontWeight.w400),
                ),
              ),
          ]),
        ),
      ),
    );
    if (send != true || !mounted) return;
    await _request(o, settle: settle);
  }

  Future<bool> _confirm(String title, String body, String action) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: MColors.clay),
            onPressed: () => Navigator.pop(c, true),
            child: Text(action),
          ),
        ],
      ),
    );
    return ok == true;
  }

  /// Send [o]'s owed days to the landowner as a wage request; with [settle],
  /// then take the worker off the parcel.
  Future<void> _request(WorkerOwed o, {required bool settle}) async {
    final w = widget.worker;
    final from = DateTime.tryParse(o.periodStart ?? '');
    final to = DateTime.tryParse(o.periodEnd ?? '');
    if (from == null || to == null) return;
    final app = context.read<AppState>();
    setState(() => _paying = true);
    try {
      final r = await app.requestWages(
        parcelId: o.parcelId,
        from: from,
        to: to,
        lines: [WageLineChoice(workerId: o.workerId, payMethod: 'cropsify')],
        note: settle ? 'Final pay — ${w.name} is leaving the parcel' : null,
      );
      if (!mounted) return;
      if (settle) {
        await app.removeWorker(w.id);
        if (!mounted) return;
        showToast(context, 'Sent ${money(r.totalPkr.round())} to the landowner — ${w.name} has been removed');
        Navigator.of(context).pop(true);
        return;
      }
      showToast(context, 'Sent ${money(r.totalPkr.round())} to the landowner for approval');
      await _loadOwed();
    } on AppException catch (e) {
      if (!mounted) return;
      showToast(context, e.errorFor('lines') ?? e.errorFor('to') ?? e.errorFor('lines[0].payMethod')
          ?? (e.isNetwork ? 'No connection — try again when you are online' : e.message));
      await _loadOwed();
    } finally {
      if (mounted) setState(() => _paying = false);
    }
  }

  /// Remove a worker who is owed nothing.
  Future<void> _remove() async {
    final w = widget.worker;
    setState(() => _paying = true);
    try {
      await context.read<AppState>().removeWorker(w.id);
      if (!mounted) return;
      showToast(context, '${w.name} has been removed');
      Navigator.of(context).pop(true);
    } on AppException catch (e) {
      if (mounted) showToast(context, e.isNetwork ? 'No connection — try again when you are online' : e.message);
    } finally {
      if (mounted) setState(() => _paying = false);
    }
  }

  Widget _payCard() {
    final o = _owed;
    if (_owedError != null) return MBanner(_owedError!, kind: MBannerKind.error, actionLabel: 'Retry', onAction: _loadOwed);
    if (o == null) return const SizedBox.shrink();
    final open = o.openRequestId;
    return MCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text('Pay', style: _head)),
          // Days in a request still waiting for the landowner are not paid yet.
          if (o.lastPaidThrough != null)
            Text('${open != null ? 'Requested' : 'Paid'} up to ${_short(o.lastPaidThrough)}', style: MText.secondary()),
        ]),
        const SizedBox(height: 8),
        Text(money(o.owedPkr.round()), style: MText.figure(size: 26)),
        Text(
          o.owesAnything
              ? '${o.days.present} full day${o.days.present == 1 ? '' : 's'}'
                  '${o.days.late > 0 ? ' + ${o.days.late} late (−${o.lateDeductionPct.round()}%)' : ''}'
                  ' × ${money(o.dailyWagePkr.round())} · ${_short(o.periodStart)} – ${_short(o.periodEnd)}'
              : open != null
                  ? 'Every day worked is in the request below — ${widget.worker.name} is paid once the landowner approves it.'
                  : 'Nothing owed — every day worked has been paid.',
          style: MText.secondary(),
        ),
        for (final f in o.flags)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: MPill(f.label, tone: f.holds ? MTone.clay : MTone.amber, icon: Icons.flag_outlined),
          ),
        if (open != null) ...[
          const SizedBox(height: 10),
          MBanner(
            o.openAwaitingPayment
                ? o.openRequestIsMine
                    ? 'A payment (${o.openRequestRef}) is waiting for Safepay.'
                    : 'The landowner is paying request ${o.openRequestRef} on Safepay.'
                : 'Wage request ${o.openRequestRef} for ${widget.worker.name} is waiting for the landowner.',
            kind: MBannerKind.warning,
            actionLabel: 'Open',
            onAction: () async {
              await Navigator.of(context).push(MaterialPageRoute(builder: (_) => WageRequestScreen(requestId: open)));
              if (mounted) await _loadOwed();
            },
          ),
        ],
        const SizedBox(height: 14),
        if (_paying)
          const MPrimaryButton(label: 'Please wait…', loading: true)
        else ...[
          if (o.owesAnything) ...[
            MPrimaryButton(
              label: 'Pay ${money(o.owedPkr.round())}',
              icon: Icons.payments_outlined,
              onTap: open == null ? () => _pay(settle: false) : null,
            ),
            const SizedBox(height: 8),
          ],
          MSecondaryButton(
            label: o.owesAnything ? 'Pay & remove' : 'Remove from parcel',
            icon: Icons.person_remove_outlined,
            color: MColors.clay,
            onTap: open == null ? () => _pay(settle: true) : null,
          ),
        ],
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final w = widget.worker;
    final perf = _performance;
    final thisMonth = perf != null && perf.months.isNotEmpty ? perf.months.last : null;

    return MPage(
      title: 'Worker',
      onRefresh: _load,
      children: [
        MCard(
          child: Row(
            children: [
              MAvatar(w.initials, size: 64),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(w.name, style: MText.cardTitle().copyWith(fontSize: 19)),
                    Text(w.summary, style: MText.secondary()),
                    if (w.rating > 0) ...[
                      const SizedBox(height: 6),
                      MPill('★ ${w.rating.toStringAsFixed(1)} rating', tone: MTone.brass),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),

        MCard(
          color: MColors.brassWash,
          outlined: false,
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Earned this month', style: MText.secondary(color: const Color(0xFF6E5520))),
                    Text(money(w.wage * w.days), style: MText.figure(size: 26).copyWith(height: 1.3)),
                    Text('${w.days} verified days', style: MText.pill(color: const Color(0xFF6E5520), weight: FontWeight.w400)),
                  ],
                ),
              ),
              MPill('${money(w.wage)} / day', tone: const MTone(Colors.white, Color(0xFF6E5520))),
            ],
          ),
        ),

        if (_canPay) _payCard(),

        if (_loading && perf == null)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2)),
            ),
          ),
        if (_loadError != null) MBanner(_loadError!, kind: MBannerKind.error, actionLabel: 'Retry', onAction: _load),

        if (thisMonth != null)
          MCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: Text('Attendance', style: _head)),
                    Text(thisMonth.label, style: MText.secondary()),
                  ],
                ),
                const SizedBox(height: 10),
                if (thisMonth.daysRecorded == 0)
                  const MEmptyState(icon: Icons.calendar_month_outlined, message: 'No attendance recorded this month yet.')
                else ...[
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    MPill('${thisMonth.daysPresent} present', tone: MTone.leaf),
                    MPill('${thisMonth.daysLate} late', tone: MTone.amber),
                    MPill('${thisMonth.daysAbsent} absent', tone: MTone.neutral),
                  ]),
                  const SizedBox(height: 12),
                  _attendanceBar(thisMonth),
                ],
              ],
            ),
          ),

        if (perf != null && perf.months.isNotEmpty)
          MCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: Text('Over time', style: _head)),
                    if (perf.months.last.avgStars != null)
                      MPill('★ ${perf.months.last.avgStars!.toStringAsFixed(1)} this month', tone: MTone.brass),
                  ],
                ),
                const SizedBox(height: 14),
                _monthBars(perf.months),
                const SizedBox(height: 6),
                Text('Days present per month', style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
                if (perf.latestTrainingTopics.isNotEmpty || perf.latestTrainingNote != null) ...[
                  const SizedBox(height: 12),
                  MBanner(
                    'Training recommended: ${[
                      ...perf.latestTrainingTopics.map((t) => trainingTopicLabels[t] ?? t),
                      if (perf.latestTrainingNote != null) perf.latestTrainingNote!,
                    ].join(' · ')}',
                    kind: MBannerKind.warning,
                    icon: Icons.school_outlined,
                  ),
                ],
              ],
            ),
          ),

        MCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Rate and give feedback', style: _head),
              const SizedBox(height: 12),
              Row(
                children: [
                  for (var s = 1; s <= 5; s++) ...[
                    _starButton(s),
                    if (s < 5) const SizedBox(width: 6),
                  ],
                ],
              ),
              const SizedBox(height: 14),
              const MFieldLabel('Comment'),
              TextField(
                controller: feedback,
                minLines: 2,
                maxLines: 4,
                textCapitalization: TextCapitalization.sentences,
                style: MText.body(),
                decoration: InputDecoration(
                  hintText: 'What went well, what to improve (10 letters or more)',
                  errorText: _feedbackError,
                  errorMaxLines: 3,
                ),
              ),
              const SizedBox(height: 14),
              const MFieldLabel('Training that would help (optional)'),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final e in trainingTopicLabels.entries)
                    MChoiceChip(
                      label: e.value,
                      selected: _topics.contains(e.key),
                      onTap: () => setState(() => _topics.contains(e.key) ? _topics.remove(e.key) : _topics.add(e.key)),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: trainingNote,
                style: MText.body(),
                decoration: const InputDecoration(hintText: 'e.g. Safe spraying'),
              ),
              const SizedBox(height: 16),
              MPrimaryButton(
                label: _saving ? 'Saving…' : 'Save feedback',
                loading: _saving,
                onTap: _saving ? null : _save,
              ),
            ],
          ),
        ),

        if (_ratings.isNotEmpty)
          MCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: Text('Past feedback', style: _head)),
                    Text('${_ratings.length}', style: MText.secondary()),
                  ],
                ),
                for (final r in _ratings) ...[const SizedBox(height: 10), _ratingRow(r)],
              ],
            ),
          ),

      ],
    );
  }

  TextStyle get _head => MText.body(weight: FontWeight.w600).copyWith(fontSize: 16);

  Widget _starButton(int s) {
    final on = s <= _stars;
    return Material(
      color: on ? MColors.brassWash : const Color(0xFFF1F1EE),
      borderRadius: MShape.r(12),
      child: InkWell(
        borderRadius: MShape.r(12),
        onTap: () => setState(() => _stars = s),
        child: Tooltip(
          message: '$s star${s == 1 ? '' : 's'}',
          child: SizedBox(
            width: 44,
            height: 44,
            child: Icon(on ? Icons.star_rounded : Icons.star_outline_rounded,
                size: 24, color: on ? const Color(0xFFB8912F) : const Color(0xFFB3B8B3)),
          ),
        ),
      ),
    );
  }

  /// The month's days as one bar: present, late and absent in proportion.
  Widget _attendanceBar(WorkerMonth m) {
    return ClipRRect(
      borderRadius: MShape.r(10),
      child: SizedBox(
        height: 14,
        child: Row(
          children: [
            if (m.daysPresent > 0) Expanded(flex: m.daysPresent, child: Container(color: const Color(0xFF8FC4A0))),
            if (m.daysLate > 0) Expanded(flex: m.daysLate, child: Container(color: const Color(0xFFE5C98F))),
            if (m.daysAbsent > 0) Expanded(flex: m.daysAbsent, child: Container(color: const Color(0xFFDDDDD8))),
          ],
        ),
      ),
    );
  }

  /// Days present per month as bars; the current month in solid green.
  Widget _monthBars(List<WorkerMonth> months) {
    final shown = months.length > 6 ? months.sublist(months.length - 6) : months;
    final most = shown.fold<int>(1, (m, x) => (x.daysPresent + x.daysLate) > m ? x.daysPresent + x.daysLate : m);
    return SizedBox(
      height: 110,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (var i = 0; i < shown.length; i++) ...[
            if (i > 0) const SizedBox(width: 10),
            Expanded(
              child: Tooltip(
                message: '${shown[i].label}: ${shown[i].daysPresent + shown[i].daysLate} days · '
                    '${shown[i].jobsDone} jobs'
                    '${shown[i].avgStars == null ? '' : ' · ${shown[i].avgStars!.toStringAsFixed(1)} ★'}',
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Container(
                      height: 80 * (shown[i].daysPresent + shown[i].daysLate) / most + 4,
                      decoration: BoxDecoration(
                        color: i == shown.length - 1 ? MColors.barGood : const Color(0xFFCFE3D5),
                        borderRadius: MShape.r(8),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(shown[i].label.split(' ').first,
                        maxLines: 1,
                        overflow: TextOverflow.clip,
                        style: MText.pill(
                          color: i == shown.length - 1 ? MColors.ink : MColors.muted,
                          weight: i == shown.length - 1 ? FontWeight.w600 : FontWeight.w400,
                        ).copyWith(fontSize: 11)),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  Widget _ratingRow(WorkerRating r) => Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(color: const Color(0xFFF7F8F6), borderRadius: MShape.r(16)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text('${'★' * r.stars}${'☆' * (5 - r.stars)}',
                      style: MText.secondary(color: const Color(0xFFB8912F)).copyWith(fontSize: 14)),
                ),
                if (r.createdAt != null)
                  Text('${r.createdAt!.day} ${_months[r.createdAt!.month - 1]}',
                      style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
              ],
            ),
            const SizedBox(height: 4),
            Text(r.feedback ?? 'Comment removed by a moderator.',
                style: MText.body(color: r.feedback == null ? MColors.muted : MColors.ink).copyWith(fontSize: 14)),
            if (r.trainingTopics.isNotEmpty || r.trainingNote != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'Training: ${[...r.trainingTopics.map((t) => trainingTopicLabels[t] ?? t), if (r.trainingNote != null) r.trainingNote!].join(' · ')}',
                  style: MText.pill(color: MColors.amber),
                ),
              ),
          ],
        ),
      );
}
