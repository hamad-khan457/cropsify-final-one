import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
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

  bool _removing = false;

  /// Take them off the parcel. The server refuses while they have worked days
  /// no wage request covers — they would drop out of the crew a request is
  /// built from — so that refusal leads to Request wages, as a manager owed
  /// salary leads to Pay & remove.
  Future<void> _remove() async {
    final w = widget.worker;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Remove ${w.name}?'),
        content: const Text('They are taken off this parcel and can no longer check in or get jobs. '
            'Their attendance, pay and ratings stay on record.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: MColors.clay),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final app = context.read<AppState>();
    setState(() => _removing = true);
    try {
      await app.removeWorker(w.id);
      if (!mounted) return;
      showToast(context, '${w.name} has been removed');
      Navigator.of(context).pop(true);
    } on AppException catch (e) {
      if (!mounted) return;
      if (e.code == 'UNPAID_WAGES') {
        await _offerWages(e);
      } else {
        showToast(context, e.isNetwork ? 'No connection — try again when you are online' : e.message);
      }
    } finally {
      if (mounted) setState(() => _removing = false);
    }
  }

  Future<void> _offerWages(AppException e) async {
    final w = widget.worker;
    final record = context.read<AppState>().workerRecord(w.id);
    final first = DateTime.tryParse('${e.details['firstDay'] ?? ''}');
    final last = DateTime.tryParse('${e.details['lastDay'] ?? ''}');
    final ask = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Pay ${w.name} first'),
        content: Text('${e.message}\n\nOnce the wage request is sent you can remove them; '
            'the landowner\'s payment still reaches them.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Not now')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Request wages')),
        ],
      ),
    );
    if (ask != true || !mounted) return;
    // A request covers at most 31 days: start there, the rest in a second one.
    final to = last;
    final from = first == null || to == null
        ? first
        : (to.difference(first).inDays > 30 ? DateTime(to.year, to.month, to.day - 30) : first);
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => RequestWagesScreen(parcelId: record?.parcelId, from: from, to: to),
    ));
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
                    Text('${w.role} — ${w.gps}', style: MText.secondary()),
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

        // Only a worker from the server has a record to remove; sample rows do not.
        if (context.watch<AppState>().workerRecord(w.id) != null)
          MSecondaryButton(
            label: _removing ? 'Removing…' : 'Remove from parcel',
            icon: Icons.person_remove_outlined,
            color: MColors.clay,
            onTap: _removing ? null : _remove,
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
