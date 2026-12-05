import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/worker_model.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import '../widgets/common.dart' show showToast;
import '../widgets/manager_ui.dart';
import '../widgets/user_avatar.dart';
import 'add_worker_screen.dart';
import 'edit_profile_screen.dart';

/// Hire workers (FR1.28) — the manager's counterpart of the landowner's
/// Managers screen.
///
/// With nothing typed it lists workers who signed up on Cropsify themselves and
/// gave an area in the manager's region: the manager's own area plus their
/// parcels' locations, as the server worked it out. Typing searches everyone
/// instead, by name, area, skill or full phone number. Someone without the app
/// is still registered by hand, from the button at the top.
///
/// Tapping a worker opens the hire form for them; workers already on one of the
/// manager's parcels are marked "Hired", as managers are on the landowner side.
class HireWorkersScreen extends StatefulWidget {
  const HireWorkersScreen({super.key});

  @override
  State<HireWorkersScreen> createState() => _HireWorkersScreenState();
}

class _HireWorkersScreenState extends State<HireWorkersScreen> {
  final _search = TextEditingController();
  Timer? _debounce;
  String _query = '';
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final app = context.read<AppState>();
    try {
      await Future.wait([
        app.loadNearbyWorkers(),
        // The hire form offers the manager's parcels.
        if (app.myParcels == null) app.loadParcels(),
      ]);
      if (mounted) setState(() => _error = null);
    } on AppException catch (e) {
      if (mounted) setState(() => _error = e.isNetwork ? 'No connection — pull down to retry' : e.message);
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    setState(() => _query = value.trim());
    if (value.trim().length < 2) return;
    // One request per pause, not per keystroke, on a rural connection.
    _debounce = Timer(const Duration(milliseconds: 400), _runSearch);
  }

  Future<void> _runSearch() async {
    if (!mounted || _query.length < 2) return;
    setState(() => _error = null);
    try {
      await context.read<AppState>().searchWorkers(_query);
    } on AppException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _register() async {
    await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const AddWorkerScreen()));
  }

  Future<void> _hire(WorkerCandidate w) async {
    if (!w.isAvailable) {
      showToast(context, '${w.fullName} is not taking on work right now');
      return;
    }
    final hired = await Navigator.of(context).push<bool>(
        MaterialPageRoute(builder: (_) => AddWorkerScreen(candidate: w)));
    // The search results carry the old "Hired" marks; ask again.
    if (hired == true && _query.length >= 2) await _runSearch();
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final searching = _query.length >= 2;

    return MPage(
      title: 'Hire workers',
      onRefresh: searching ? _runSearch : _load,
      children: [
        _searchBox(),
        MCard(
          radius: MShape.empty,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          onTap: _register,
          child: Row(
            children: [
              const MIconBadge(Icons.phone_outlined, size: 44),
              const SizedBox(width: 12),
              Expanded(child: Text('Register a worker by phone', style: MText.body(weight: FontWeight.w500))),
              const Icon(Icons.chevron_right, color: MColors.ink),
            ],
          ),
        ),
        if (_error != null) MBanner(_error!, kind: MBannerKind.error),
        if (searching) ..._searchResults(app) else ..._nearby(app),
      ],
    );
  }

  Widget _searchBox() => DecoratedBox(
        decoration: BoxDecoration(
          color: MColors.card,
          borderRadius: MShape.r(999),
          boxShadow: const [BoxShadow(color: Color(0x0D14241A), blurRadius: 10, offset: Offset(0, 2))],
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: Row(
            children: [
              const Icon(Icons.search, size: 20, color: MColors.muted),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _search,
                  onChanged: _onQueryChanged,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => _runSearch(),
                  style: MText.body(),
                  decoration: InputDecoration(
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(vertical: 17),
                    hintText: 'Search by name, area, skill or phone',
                    hintStyle: MText.body(color: MColors.muted),
                  ),
                ),
              ),
              if (_query.isNotEmpty)
                IconButton(
                  tooltip: 'Clear',
                  onPressed: () {
                    _debounce?.cancel();
                    _search.clear();
                    setState(() => _query = '');
                  },
                  icon: const Icon(Icons.close, size: 18, color: MColors.muted),
                ),
            ],
          ),
        ),
      );

  List<Widget> _searchResults(AppState app) {
    if (app.workerSearchLoading) return [_note('Searching…')];
    final results = app.workerSearchResults;
    if (results == null) return [_note('Type at least two characters.')];
    if (results.isEmpty) {
      return [
        MEmptyState(
          icon: Icons.person_search_outlined,
          tone: MTone.slate,
          message: 'Nobody matched "$_query". If they do not have the app, register them by phone above.',
        )
      ];
    }
    return [
      _heading('${results.length} match${results.length == 1 ? '' : 'es'}', null),
      for (final w in results) _WorkerCard(worker: w, onTap: () => _hire(w)),
    ];
  }

  Widget _heading(String title, Widget? trailing) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
        child: Row(
          children: [
            Expanded(child: Text(title, style: MText.cardTitle())),
            if (trailing != null) Flexible(child: trailing),
          ],
        ),
      );

  List<Widget> _nearby(AppState app) {
    final region = app.workerRegion;
    final all = app.nearbyWorkers;
    final count = all == null ? '' : ' (${all.length}${app.nearbyWorkersHasMore ? '+' : ''})';
    final header = _heading(
      'In your region$count',
      region.isEmpty ? null : MPill('Near ${region.join(' · ')}', tone: MTone.slate, icon: Icons.place_outlined),
    );

    if (all == null) {
      return [header, _note(app.nearbyWorkersLoading ? 'Loading workers…' : 'Pull down to load.')];
    }
    // Neither the manager nor their parcels say where they are: there is no
    // region to match, and saying so is more use than an empty list.
    if (region.isEmpty) {
      return [
        header,
        MEmptyState(
          icon: Icons.place_outlined,
          message: 'Tell us where you work to see people nearby. Until then, search by name or phone.',
          actions: [
            MPrimaryButton(
              label: 'Add your area',
              compact: true,
              onTap: () async {
                await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const EditProfileScreen()));
                if (mounted) await _load();
              },
            ),
          ],
        ),
      ];
    }
    if (all.isEmpty) {
      return [
        header,
        const MEmptyState(
          icon: Icons.groups_outlined,
          tone: MTone.slate,
          message: 'No workers near you have listed themselves yet. Search by name or phone, or register someone.',
        ),
      ];
    }
    return [
      header,
      for (final w in all) _WorkerCard(worker: w, onTap: () => _hire(w)),
      if (app.nearbyWorkersHasMore)
        MSecondaryButton(
          label: app.nearbyWorkersLoading ? 'Loading…' : 'Show more workers',
          onTap: app.nearbyWorkersLoading ? null : () => app.loadNearbyWorkers(more: true),
        ),
    ];
  }

  Widget _note(String text) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
        child: Text(text, textAlign: TextAlign.center, style: MText.secondary()),
      );
}

class _WorkerCard extends StatelessWidget {
  final WorkerCandidate worker;
  final VoidCallback onTap;

  const _WorkerCard({required this.worker, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final w = worker;
    final line = w.isHired
        ? 'Works on ${w.hiredParcels.join(' · ')}'
        : w.isAvailable
            ? [w.location ?? 'Area not given', if (w.yearsExperience != null) '${w.yearsExperience} yrs'].join(' · ')
            : 'Not taking on work right now';

    return MCard(
      radius: MShape.empty,
      padding: const EdgeInsets.all(16),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              UserAvatar(photoId: w.photoId, initials: w.initials, size: 48, initialsSize: 15),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(w.fullName, style: MText.body(weight: FontWeight.w600)),
                    Text(line,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (w.isAvailable)
                MPrimaryButton(label: w.isHired ? 'Add' : 'Hire', compact: true, onTap: onTap)
              else
                const MPill('Busy', tone: MTone.neutral),
            ],
          ),
          if (w.skills.isNotEmpty || w.avgRating != null) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                // Unrated is unmeasured, not bad, so no pill for it.
                if (w.avgRating != null)
                  MPill('★ ${w.avgRating!.toStringAsFixed(1)} (${w.ratingCount})', tone: MTone.brass),
                if (w.isHired) const MPill('Hired', tone: MTone.leaf),
                for (final s in w.skills) MPill(s, tone: const MTone(Color(0xFFF1F5F0), MColors.body)),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
