import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/manager_model.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import '../widgets/common.dart' show showToast;
import '../widgets/manager_ui.dart';
import '../widgets/user_avatar.dart';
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

    return MPage(
      title: 'Performance',
      bottom: Row(children: [
        Expanded(
          flex: 2,
          child: MSecondaryButton(
              label: 'Message', icon: Icons.chat_bubble_outline_rounded, color: MColors.forest, onTap: _message),
        ),
        const SizedBox(width: 10),
        Expanded(
          flex: 3,
          child: MPrimaryButton(
              label: 'Save rating',
              icon: Icons.star_rounded,
              loading: _saving,
              onTap: _saving ? null : _saveRating),
        ),
      ]),
      children: [
        _header(m),
        if (shared.length > 1)
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const MFieldLabel('Scored across'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                MChoiceChip(
                  label: 'All your parcels',
                  selected: scopeParcelId == null,
                  onTap: () {
                    setState(() => scopeParcelId = null);
                    _load();
                  },
                ),
                for (final p in shared)
                  MChoiceChip(
                    label: p.name,
                    icon: Icons.layers_outlined,
                    selected: scopeParcelId == p.id,
                    onTap: () {
                      setState(() => scopeParcelId = p.id);
                      _load();
                    },
                  ),
              ],
            ),
          ]),
        if (perf != null) _scoreCard(perf!),
        _headlineStats(),
        if (_perfFailed)
          const MBanner(
              'Could not load the scorecard. That is not the same as a bad score — pull back and try again.',
              kind: MBannerKind.warning),
        if (perf != null) _tallies(perf!),
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const MSectionLabel('Your parcels they manage', strong: true),
          const SizedBox(height: 8),
          if (shared.isEmpty)
            MEmptyState(
              icon: Icons.layers_outlined,
              compact: true,
              message: app.myManagers == null ? 'Loading…' : 'None of your parcels. This is their public profile.',
            ),
          for (final p in shared) ...[
            MCard(
              radius: MShape.tile,
              padding: const EdgeInsets.all(14),
              child: Row(children: [
                const MIconBadge(Icons.layers_rounded, size: 38),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(p.name, style: MText.body(weight: FontWeight.w600).copyWith(fontSize: 15)),
                    Text(p.crop ?? 'No crop recorded', style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
                  ]),
                ),
              ]),
            ),
            const SizedBox(height: 10),
          ],
        ]),
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const MSectionLabel('Rate this month', strong: true),
          const SizedBox(height: 8),
          MCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _starRow(),
              const SizedBox(height: 12),
              TextField(
                controller: feedback,
                minLines: 3,
                maxLines: 5,
                style: MText.body(),
                cursorColor: MColors.forest,
                decoration: const InputDecoration(hintText: 'Note strengths, issues, or training needs…'),
              ),
            ]),
          ),
        ]),
        if (_error != null) MBanner(_error!, kind: MBannerKind.error),
      ],
    );
  }

  // ── Pieces ──────────────────────────────────────────────────────────────────

  Widget _header(ManagerModel m) {
    return MCard(
      child: Row(
        children: [
          UserAvatar(photoId: m.photoId, initials: m.initials, size: 60, initialsSize: 20),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(m.fullName, style: MText.pageTitle()),
                const SizedBox(height: 4),
                MMeta(Icons.place_outlined, m.location ?? 'Location not given'),
                MMeta(Icons.workspace_premium_outlined,
                    m.yearsExperience == null ? 'Experience not given' : '${m.yearsExperience} years experience'),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _headlineStats() {
    final p = perf;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // An unrated manager is unmeasured, not bad — a dash, never 0.0.
        _stat(Icons.star_rounded, MTone.leaf, p?.avgStars?.toStringAsFixed(1) ?? '—',
            p == null || p.ratingCount == 0 ? 'Unrated' : 'Rating (${p.ratingCount})'),
        const SizedBox(width: 8),
        _stat(Icons.task_alt_rounded, MTone.leaf, p?.completionRate == null ? '—' : '${p!.completionRate}%',
            'Completion'),
        const SizedBox(width: 8),
        _stat(Icons.priority_high_rounded, (p?.tasksEscalated ?? 0) > 0 ? MTone.clay : MTone.neutral,
            p == null ? '—' : '${p.tasksEscalated}', 'Escalated'),
      ],
    );
  }

  Widget _tallies(ManagerPerformance p) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: _kv(Icons.fact_check_outlined, 'Tasks approved', '${p.tasksApproved}/${p.tasksTotal}')),
        const SizedBox(width: 10),
        Expanded(
          child: _kv(Icons.schedule_rounded, 'On time', p.tasksTotal == 0 ? '—' : '${p.tasksOnTime}/${p.tasksTotal}'),
        ),
      ],
    );
  }

  Widget _starRow() {
    return Row(
      children: [
        for (var i = 1; i <= 5; i++)
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: '$i star${i == 1 ? '' : 's'}',
            onPressed: () => setState(() {
              stars = i;
              _error = null;
            }),
            icon: Icon(
              i <= stars ? Icons.star_rounded : Icons.star_outline_rounded,
              size: 32,
              color: i <= stars ? MColors.forest : MColors.line,
            ),
          ),
        const SizedBox(width: 4),
        Expanded(
          child: Text(stars == 0 ? 'Not rated yet' : '$stars of 5',
              style: MText.secondary(color: stars == 0 ? MColors.muted : MColors.forest, weight: FontWeight.w600)),
        ),
      ],
    );
  }

  Widget _kv(IconData icon, String label, String value) {
    return MCard(
      radius: MShape.tile,
      padding: const EdgeInsets.all(14),
      child: Row(children: [
        MIconBadge(icon, size: 36),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
            Text(value, style: MText.body(weight: FontWeight.w700).copyWith(fontSize: 16)),
          ]),
        ),
      ]),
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

    return MCard(
      color: MColors.hero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const MPill('Performance score', tone: MTone(Color(0x24FFFFFF), Colors.white), icon: Icons.insights_rounded),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(p.score?.toString() ?? '—', style: MText.figure(size: 44, color: Colors.white)),
              const SizedBox(width: 8),
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(p.score == null ? 'Not yet scored' : 'out of 100',
                    style: MText.secondary(color: MColors.heroText)),
              ),
            ],
          ),
          if (p.score != null) ...[
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: MShape.r(999),
              child: LinearProgressIndicator(
                value: (p.score! / 100).clamp(0.0, 1.0),
                minHeight: 8,
                backgroundColor: const Color(0x24FFFFFF),
                color: const Color(0xFF9FE0B5),
              ),
            ),
          ],
          if (p.score == null) ...[
            const SizedBox(height: 8),
            Text('Nothing measurable yet — no tasks, expenses or ratings on record.',
                style: MText.secondary(color: MColors.heroText)),
          ] else if (p.isPartial) ...[
            const SizedBox(height: 10),
            Text(
              'Based on ${(p.coverage * 100).round()}% of the full scoring — '
              '${missing.isEmpty ? 'some inputs are' : missing.join(' and ')} not measurable yet.',
              style: MText.secondary(color: MColors.heroText),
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

  Widget _stat(IconData icon, MTone tone, String value, String label) {
    return Expanded(
      child: MCard(
        radius: MShape.tile,
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            MIconBadge(icon, size: 32, tone: tone),
            const SizedBox(height: 8),
            Text(value, maxLines: 1, style: MText.figure(size: 20)),
            Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MText.pill(color: MColors.muted, weight: FontWeight.w400).copyWith(fontSize: 11)),
          ],
        ),
      ),
    );
  }
}
