import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/manager_model.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'thread_screen.dart';

/// A manager's scorecard (FR4.5).
///
/// The score itself was already honest — the server refuses to invent components
/// it cannot measure, and this screen shows the coverage behind a partial score.
/// What was not honest was everything around it: the assigned-parcel list came
/// from `SampleData`, "Message" opened a sample conversation that fell back to
/// *the first thread in the list* when no match was found, and "Save rating"
/// showed a toast and sent nothing.
///
/// Ratings are per parcel, because performance is. A manager running two of your
/// parcels well and one badly is not one number, and the API takes a `parcelId`
/// for that reason.
class ManagerPerformanceScreen extends StatefulWidget {
  final ManagerModel manager;
  const ManagerPerformanceScreen({super.key, required this.manager});

  @override
  State<ManagerPerformanceScreen> createState() => _ManagerPerformanceScreenState();
}

class _ManagerPerformanceScreenState extends State<ManagerPerformanceScreen> {
  final feedback = TextEditingController();

  /// The server's scorecard. Null until it loads, or when it could not be read.
  ManagerPerformance? perf;
  bool _perfFailed = false;

  /// Which parcel the rating and the scorecard are scoped to. Null means the
  /// scorecard spans every parcel this manager shares with the caller.
  String? scopeParcelId;

  int stars = 0;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _load();
      context.read<AppState>().loadMyManagers();
    });
  }

  @override
  void dispose() {
    feedback.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() { perf = null; _perfFailed = false; });
    try {
      final p = await context
          .read<AppState>()
          .managerPerformance(widget.manager.id, parcelId: scopeParcelId);
      if (mounted) setState(() => perf = p);
    } on AppException {
      // Could not read it — say so rather than filling the numbers with
      // something plausible.
      if (mounted) setState(() => _perfFailed = true);
    }
  }

  /// The caller's own parcels this manager is on — matched by id, since two
  /// parcels may share a name.
  List<ParcelChoice> _sharedParcels(AppState app) {
    final ids = (app.myManagerEntry(widget.manager.id)?.parcelIds ?? const <String>[]).toSet();
    return app.parcelChoices.where((c) => ids.contains(c.id)).toList();
  }

  Future<void> _saveRating() async {
    final app = context.read<AppState>();
    final shared = _sharedParcels(app);

    if (stars == 0) {
      setState(() => _error = 'Pick a rating from one to five stars');
      return;
    }
    final parcelId = scopeParcelId ?? (shared.length == 1 ? shared.first.id : null);
    if (parcelId == null) {
      setState(() => _error = shared.isEmpty
          ? 'You can only rate a manager on a parcel you have assigned them to'
          : 'Choose which parcel you are rating them on');
      return;
    }

    setState(() { _saving = true; _error = null; });
    try {
      await app.rateManager(
        managerId: widget.manager.id,
        parcelId: parcelId,
        stars: stars,
        note: feedback.text.trim().isEmpty ? null : feedback.text.trim(),
      );
      if (!mounted) return;
      showToast(context, 'Rating saved');
      feedback.clear();
      setState(() => stars = 0);
      // The rating is one of the score's four components, so the headline
      // changes — reload rather than leave a number that is now wrong.
      await _load();
    } on AppException catch (e) {
      if (mounted) {
        setState(() => _error =
            e.errorFor('stars') ?? e.errorFor('parcelId') ?? e.message);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _message() async {
    final app = context.read<AppState>();
    final shared = _sharedParcels(app);
    final parcelId = scopeParcelId ?? (shared.isEmpty ? null : shared.first.id);

    if (parcelId == null) {
      setState(() => _error = 'A conversation belongs to a parcel. Assign them to '
          'one first.');
      return;
    }
    try {
      // Opens the existing thread for this parcel and manager, or starts one.
      final thread = await app.startThread(parcelId: parcelId, managerId: widget.manager.id);
      if (!mounted) return;
      Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => ThreadScreen(thread: thread.toThreadInfo())));
    } on AppException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final m = widget.manager;
    final shared = _sharedParcels(app);

    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            const SubScreenHeader(title: 'Performance'),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                children: [
                  _header(m),

                  if (shared.length > 1) ...[
                    const SizedBox(height: 18),
                    const FieldLabel('Scored across'),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        _chip('All your parcels', scopeParcelId == null, () {
                          setState(() => scopeParcelId = null);
                          _load();
                        }),
                        for (final p in shared)
                          _chip(p.name, scopeParcelId == p.id, () {
                            setState(() => scopeParcelId = p.id);
                            _load();
                          }),
                      ],
                    ),
                    const SizedBox(height: 14),
                  ],

                  _headlineStats(),
                  if (perf != null) _scoreCard(perf!),
                  if (_perfFailed)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 18),
                      child: Text(
                        'Could not load the scorecard. That is not the same as a '
                        'bad score — pull back and try again.',
                        style: AppText.sans(
                            size: 12, color: AppColors.amber,
                            weight: FontWeight.w400, height: 1.5),
                      ),
                    ),

                  if (perf != null) _tallies(perf!),

                  const SizedBox(height: 22),
                  const SectionHeaderRow(title: 'Your parcels they manage'),
                  const SizedBox(height: 4),
                  if (shared.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 22),
                      child: Text(
                        app.myManagers == null
                            ? 'Loading…'
                            : 'None of your parcels. This is their public profile.',
                        style: AppText.sans(
                            size: 12, color: AppColors.faint, weight: FontWeight.w400),
                      ),
                    ),
                  for (final p in shared)
                    Container(
                      padding: const EdgeInsets.symmetric(vertical: 15, horizontal: 2),
                      decoration: const BoxDecoration(
                          border: Border(bottom: BorderSide(color: AppColors.line))),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(p.name, style: AppText.serif(size: 18, height: 1.1)),
                          const SizedBox(height: 3),
                          Kicker(p.crop ?? 'No crop recorded', size: 9, track: .12),
                        ],
                      ),
                    ),

                  const SizedBox(height: 22),
                  const SectionHeaderRow(title: 'Rate this month'),
                  const SizedBox(height: 14),
                  _starRow(),
                  const SizedBox(height: 14),
                  Container(
                    decoration: BoxDecoration(
                      border: Border.all(color: const Color(0xFFCFC7B6)),
                      borderRadius: BorderRadius.circular(3),
                      color: AppColors.card,
                    ),
                    height: 80,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    child: TextField(
                      controller: feedback,
                      maxLines: null,
                      expands: true,
                      textAlignVertical: TextAlignVertical.top,
                      style: AppText.sans(size: 14, weight: FontWeight.w400),
                      decoration: InputDecoration(
                        border: InputBorder.none,
                        hintText: 'Note strengths, issues, or training needs…',
                        hintStyle: AppText.sans(
                            size: 14, color: AppColors.faint, weight: FontWeight.w400),
                      ),
                    ),
                  ),

                  if (_error != null) ...[
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(
                        color: AppColors.clayWash,
                        border: Border.all(color: AppColors.clay.withOpacity(.35)),
                        borderRadius: BorderRadius.circular(3),
                      ),
                      child: Text(_error!,
                          style: AppText.sans(
                              size: 12, color: AppColors.clay,
                              weight: FontWeight.w500, height: 1.5)),
                    ),
                  ],

                  const SizedBox(height: 14),
                  OutlineActionButton(
                    label: 'Message ${m.fullName}',
                    height: 52,
                    color: AppColors.forest,
                    borderColor: const Color(0xFFCFC7B6),
                    onTap: _message,
                  ),
                  const SizedBox(height: 8),
                  PrimaryButton(
                    label: 'Save rating',
                    height: 54,
                    track: .22,
                    loading: _saving,
                    onTap: _saving ? null : _saveRating,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Pieces ──────────────────────────────────────────────────────────────────

  Widget _header(ManagerModel m) {
    return Container(
      padding: const EdgeInsets.fromLTRB(0, 14, 0, 22),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.ink))),
      child: Row(
        children: [
          Container(
            width: 60,
            height: 60,
            decoration:
                BoxDecoration(shape: BoxShape.circle, border: Border.all(color: AppColors.brass)),
            child: Center(child: Text(m.initials, style: AppText.serif(size: 20))),
          ),
          const SizedBox(width: 15),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(m.fullName, style: AppText.serif(size: 26, height: 1.05)),
                const SizedBox(height: 6),
                Kicker(
                  '${m.location ?? 'Location not given'} — '
                  '${m.yearsExperience == null ? 'experience not given' : '${m.yearsExperience} yrs exp.'}',
                  size: 9.5,
                  track: .16,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _headlineStats() {
    final p = perf;
    return Container(
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
      child: Row(
        children: [
          // An unrated manager is unmeasured, not bad — a dash, never 0.0.
          _stat(p?.avgStars?.toStringAsFixed(1) ?? '—',
              p == null || p.ratingCount == 0 ? 'Unrated' : 'Rating (${p.ratingCount})',
              AppColors.brass, right: true),
          _stat(p?.completionRate == null ? '—' : '${p!.completionRate}%',
              'Completion', AppColors.moss, right: true),
          _stat(p == null ? '—' : '${p.tasksEscalated}', 'Escalated', AppColors.clay),
        ],
      ),
    );
  }

  Widget _tallies(ManagerPerformance p) {
    return IntrinsicHeight(
      child: Container(
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: _kv('Tasks approved', '${p.tasksApproved}/${p.tasksTotal}', AppColors.ink),
            ),
            Expanded(
              child: _kv('On time', p.tasksTotal == 0 ? '—' : '${p.tasksOnTime}/${p.tasksTotal}',
                  AppColors.moss, left: true),
            ),
          ],
        ),
      ),
    );
  }

  Widget _starRow() {
    return Row(
      children: [
        for (var i = 1; i <= 5; i++)
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: InkWell(
              onTap: () => setState(() { stars = i; _error = null; }),
              child: Icon(
                i <= stars ? Icons.star : Icons.star_border,
                size: 30,
                color: i <= stars ? AppColors.brass : AppColors.hair,
              ),
            ),
          ),
        const SizedBox(width: 8),
        Text(stars == 0 ? 'Not rated yet' : '$stars of 5',
            style: AppText.sans(size: 12, color: AppColors.muted, weight: FontWeight.w500)),
      ],
    );
  }

  Widget _kv(String label, String value, Color color, {bool left = false}) {
    return Container(
      padding: EdgeInsets.fromLTRB(left ? 14 : 0, 16, 0, 16),
      decoration:
          left ? const BoxDecoration(border: Border(left: BorderSide(color: AppColors.line))) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Kicker(label, size: 8, track: .14),
          const SizedBox(height: 4),
          Text(value, style: AppText.serif(size: 19, color: color)),
        ],
      ),
    );
  }

  /// The headline score, and how much of the intended weighting it rests on.
  ///
  /// The server refuses to invent components it cannot measure, so a score built
  /// from one input must not be shown with the same confidence as one built from
  /// four — and an unrated manager is unscored, not failing.
  Widget _scoreCard(ManagerPerformance p) {
    final missing = p.components.entries
        .where((e) => (e.value as Map?)?['available'] == false)
        .map((e) => _componentLabel(e.key))
        .toList();

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 18),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(p.score?.toString() ?? '—',
                  style: AppText.serif(size: 44, color: AppColors.forest, height: 1)),
              const SizedBox(width: 10),
              Padding(
                padding: const EdgeInsets.only(bottom: 7),
                child: Kicker(p.score == null ? 'Not yet scored' : 'out of 100',
                    size: 9.5, track: .16),
              ),
            ],
          ),
          if (p.score == null) ...[
            const SizedBox(height: 8),
            Text('Nothing measurable yet — no tasks, expenses or ratings on record.',
                style: AppText.sans(
                    size: 11.5, color: AppColors.moss, weight: FontWeight.w400, height: 1.45)),
          ] else if (p.isPartial) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(11),
              decoration: BoxDecoration(border: Border.all(color: AppColors.line)),
              child: Text(
                'Based on ${(p.coverage * 100).round()}% of the full scoring — '
                '${missing.isEmpty ? 'some inputs are' : missing.join(' and ')} '
                'not measurable yet.',
                style: AppText.sans(
                    size: 11.5, color: AppColors.moss, weight: FontWeight.w400, height: 1.45),
              ),
            ),
          ],
        ],
      ),
    );
  }

  String _componentLabel(String key) => switch (key) {
        'taskCompletion' => 'task completion',
        'timeliness' => 'timeliness',
        'expenseAccuracy' => 'expense accuracy',
        'manualRating' => 'your rating',
        _ => key,
      };

  Widget _stat(String value, String label, Color color, {bool right = false}) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 16),
        decoration: right
            ? const BoxDecoration(border: Border(right: BorderSide(color: AppColors.line)))
            : null,
        alignment: Alignment.center,
        child: Column(
          children: [
            Text(value, style: AppText.serif(size: 19, color: color)),
            const SizedBox(height: 3),
            Kicker(label, size: 7.5, track: .12, color: const Color(0xFFA7ADA2)),
          ],
        ),
      ),
    );
  }

  Widget _chip(String label, bool on, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: on ? AppColors.brassWash : Colors.transparent,
          border: Border.all(color: on ? AppColors.brass : AppColors.line),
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
