import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/worker_performance_model.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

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

  @override
  Widget build(BuildContext context) {
    final w = widget.worker;
    final perf = _performance;
    final thisMonth = perf != null && perf.months.isNotEmpty ? perf.months.last : null;

    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            const SubScreenHeader(title: 'Worker'),
            Expanded(
              child: RefreshIndicator(
                color: AppColors.brass,
                onRefresh: _load,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 48,
                          height: 48,
                          decoration:
                              BoxDecoration(shape: BoxShape.circle, border: Border.all(color: AppColors.brass)),
                          child: Center(child: Text(w.initials, style: AppText.serif(size: 16))),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(w.name, style: AppText.serif(size: 24, height: 1.15)),
                              const SizedBox(height: 4),
                              Kicker('${w.role} — ${w.gps}', size: 9.5),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 22),
                    Container(
                      decoration: const BoxDecoration(
                        border:
                            Border(top: BorderSide(color: AppColors.ink), bottom: BorderSide(color: AppColors.line)),
                      ),
                      child: Row(
                        children: [
                          _stat(w.rating > 0 ? w.rating.toStringAsFixed(1) : '—', 'Rating', AppColors.brass,
                              right: true),
                          _stat('${w.days}', 'Days', AppColors.ink, right: true),
                          _stat(money(w.wage), 'Daily wage', AppColors.moss),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
                      decoration: const BoxDecoration(color: AppColors.forest),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('EARNED THIS MONTH',
                                    style: AppText.kicker(color: AppColors.brass, size: 8.5)),
                                const SizedBox(height: 4),
                                Text('${w.days} verified days',
                                    style: AppText.sans(
                                        size: 11, color: const Color(0xFFC7CFC3), weight: FontWeight.w400)),
                              ],
                            ),
                          ),
                          Text(money(w.wage * w.days),
                              style: AppText.serif(size: 26, color: AppColors.cream)),
                        ],
                      ),
                    ),
                    const SizedBox(height: 22),
                    if (_loading && perf == null)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 24),
                        child: Center(child: SizedBox(width: 24, height: 24,
                            child: CircularProgressIndicator(strokeWidth: 1.8, color: AppColors.brass))),
                      ),
                    if (_loadError != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 16),
                        child: Text(_loadError!, style: AppText.sans(size: 12, color: AppColors.clay)),
                      ),
                    if (thisMonth != null) ...[
                      const SectionHeaderRow(title: 'Attendance'),
                      const SizedBox(height: 12),
                      _attendanceBar(thisMonth),
                      const SizedBox(height: 6),
                      Kicker('${thisMonth.label} · ${thisMonth.daysPresent} present · ${thisMonth.daysLate} late · '
                          '${thisMonth.daysAbsent} absent', size: 8.5),
                      const SizedBox(height: 24),
                    ],
                    if (perf != null && perf.months.isNotEmpty) ...[
                      const SectionHeaderRow(title: 'Over time'),
                      const SizedBox(height: 8),
                      for (final m in perf.months.reversed) _monthRow(m),
                      if (perf.latestTrainingTopics.isNotEmpty || perf.latestTrainingNote != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          'Training recommended: ${[
                            ...perf.latestTrainingTopics.map((t) => trainingTopicLabels[t] ?? t),
                            if (perf.latestTrainingNote != null) perf.latestTrainingNote!,
                          ].join(' · ')}',
                          style: AppText.sans(size: 12, color: AppColors.amber, weight: FontWeight.w500, height: 1.5),
                        ),
                      ],
                      const SizedBox(height: 24),
                    ],
                    const SectionHeaderRow(title: 'Rate and give feedback'),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        for (var s = 1; s <= 5; s++)
                          IconButton(
                            onPressed: () => setState(() => _stars = s),
                            icon: Icon(s <= _stars ? Icons.star : Icons.star_border, color: AppColors.brass),
                            tooltip: '$s star${s == 1 ? '' : 's'}',
                          ),
                      ],
                    ),
                    _field(feedback, 'How did they work? At least 10 characters.', maxLines: 3),
                    if (_feedbackError != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(_feedbackError!, style: AppText.sans(size: 11.5, color: AppColors.clay)),
                      ),
                    const SizedBox(height: 14),
                    const Kicker('Training that would help (optional)', size: 8.5),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final e in trainingTopicLabels.entries)
                          FilterChip(
                            label: Text(e.value, style: AppText.sans(size: 11, weight: FontWeight.w500)),
                            selected: _topics.contains(e.key),
                            selectedColor: AppColors.brassWash,
                            onSelected: (on) => setState(() => on ? _topics.add(e.key) : _topics.remove(e.key)),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    _field(trainingNote, 'A note on the training (optional)'),
                    const SizedBox(height: 18),
                    PrimaryButton(
                      label: _saving ? 'Saving…' : 'Save feedback',
                      height: 54,
                      onTap: _saving ? null : _save,
                    ),
                    if (_ratings.isNotEmpty) ...[
                      const SizedBox(height: 26),
                      SectionHeaderRow(title: 'Past feedback', titleSize: 20, trailing: Kicker('${_ratings.length}')),
                      const SizedBox(height: 6),
                      for (final r in _ratings) _ratingRow(r),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _field(TextEditingController c, String hint, {int maxLines = 1}) => Container(
        decoration: BoxDecoration(
          border: Border.all(color: const Color(0xFFCFC7B6)),
          borderRadius: BorderRadius.circular(3),
          color: AppColors.card,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        child: TextField(
          controller: c,
          maxLines: maxLines,
          style: AppText.sans(size: 14, weight: FontWeight.w400),
          decoration: InputDecoration(
            border: InputBorder.none,
            hintText: hint,
            hintStyle: AppText.sans(size: 14, color: AppColors.faint, weight: FontWeight.w400),
          ),
        ),
      );

  /// The month's days as one bar: present, late and absent in proportion.
  Widget _attendanceBar(WorkerMonth m) {
    if (m.daysRecorded == 0) {
      return Text('No attendance recorded this month yet.',
          style: AppText.sans(size: 12, color: AppColors.muted, weight: FontWeight.w400));
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(2),
      child: SizedBox(
        height: 30,
        child: Row(
          children: [
            if (m.daysPresent > 0) Expanded(flex: m.daysPresent, child: Container(color: AppColors.moss)),
            if (m.daysLate > 0) Expanded(flex: m.daysLate, child: Container(color: AppColors.brass)),
            if (m.daysAbsent > 0) Expanded(flex: m.daysAbsent, child: Container(color: const Color(0xFFE4CFC8))),
          ],
        ),
      ),
    );
  }

  Widget _monthRow(WorkerMonth m) => Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
        child: Row(
          children: [
            SizedBox(width: 76, child: Text(m.label, style: AppText.sans(size: 12, weight: FontWeight.w500))),
            Expanded(
              child: Text(
                m.avgStars == null ? 'No rating' : '${m.avgStars!.toStringAsFixed(1)} ★ (${m.ratings})',
                style: AppText.sans(size: 12, color: m.avgStars == null ? AppColors.faint : AppColors.brassDeep,
                    weight: FontWeight.w500),
              ),
            ),
            Text('${m.daysPresent + m.daysLate} days · ${m.jobsDone} jobs',
                style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400)),
          ],
        ),
      );

  Widget _ratingRow(WorkerRating r) => Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${'★' * r.stars}${'☆' * (5 - r.stars)}',
                style: AppText.sans(size: 13, color: AppColors.brass)),
            const SizedBox(height: 4),
            Text(r.feedback ?? 'Comment removed by a moderator.',
                style: AppText.sans(size: 12.5, color: r.feedback == null ? AppColors.faint : AppColors.ink,
                    weight: FontWeight.w400, height: 1.5)),
            if (r.trainingTopics.isNotEmpty || r.trainingNote != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'Training: ${[...r.trainingTopics.map((t) => trainingTopicLabels[t] ?? t),
                      if (r.trainingNote != null) r.trainingNote!].join(' · ')}',
                  style: AppText.sans(size: 11.5, color: AppColors.amber, weight: FontWeight.w500),
                ),
              ),
          ],
        ),
      );

  Widget _stat(String value, String label, Color color, {bool right = false}) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 16),
        decoration: right ? const BoxDecoration(border: Border(right: BorderSide(color: AppColors.line))) : null,
        alignment: Alignment.center,
        child: Column(
          children: [
            Text(value, style: AppText.serif(size: 22, color: color)),
            const SizedBox(height: 5),
            Kicker(label, size: 8),
          ],
        ),
      ),
    );
  }
}
