import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/worker_model.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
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

    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 4, 22, 12),
              child: Row(children: [
                BackSquareButton(onTap: () => Navigator.of(context).maybePop()),
                const SizedBox(width: 14),
                Text('Hire workers', style: AppText.serif(size: 22)),
              ]),
            ),
            Expanded(
              child: RefreshIndicator(
                color: AppColors.brass,
                onRefresh: searching ? _runSearch : _load,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                  children: [
                    _searchBox(),
                    const SizedBox(height: 12),
                    OutlineActionButton(
                      label: 'Register a worker by phone',
                      icon: Icons.person_add_alt,
                      height: 46,
                      fontSize: 9.5,
                      color: AppColors.forest,
                      borderColor: AppColors.hair,
                      onTap: _register,
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 10),
                      Text(_error!,
                          style: AppText.sans(size: 12, color: AppColors.clay, weight: FontWeight.w500)),
                    ],
                    if (searching) ..._searchResults(app) else ..._nearby(app),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _searchBox() => Container(
        padding: const EdgeInsets.symmetric(vertical: 14),
        margin: const EdgeInsets.only(bottom: 8),
        decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: Color(0xFFCFC7B6)))),
        child: Row(
          children: [
            const Icon(Icons.search, size: 16, color: Color(0xFFA7ADA2)),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: _search,
                onChanged: _onQueryChanged,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _runSearch(),
                style: AppText.sans(size: 14, weight: FontWeight.w400),
                decoration: InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  hintText: 'Search by name, area, skill or phone',
                  hintStyle: AppText.sans(size: 14, color: AppColors.faint, weight: FontWeight.w400),
                ),
              ),
            ),
            if (_query.isNotEmpty)
              InkWell(
                onTap: () {
                  _debounce?.cancel();
                  _search.clear();
                  setState(() => _query = '');
                },
                child: const Icon(Icons.close, size: 16, color: Color(0xFFA7ADA2)),
              ),
          ],
        ),
      );

  List<Widget> _searchResults(AppState app) {
    if (app.workerSearchLoading) return [_note('Searching…')];
    final results = app.workerSearchResults;
    if (results == null) return [_note('Type at least two characters.')];
    if (results.isEmpty) {
      return [
        _note('Nobody matched "$_query". If they do not have the app, '
            'register them by phone above.')
      ];
    }
    return [
      const SizedBox(height: 8),
      Kicker('${results.length} match${results.length == 1 ? '' : 'es'}', size: 9, track: .2),
      const SizedBox(height: 4),
      for (final w in results) _WorkerCard(worker: w, onTap: () => _hire(w)),
    ];
  }

  List<Widget> _nearby(AppState app) {
    final region = app.workerRegion;
    final all = app.nearbyWorkers;
    final count = all == null ? '' : ' · ${all.length}${app.nearbyWorkersHasMore ? '+' : ''}';
    final header = [
      const SizedBox(height: 26),
      Kicker('Workers in your region$count', size: 9, track: .2),
      if (region.isNotEmpty) ...[
        const SizedBox(height: 6),
        Text('Near ${region.join(' · ')}',
            style: AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400)),
      ],
      const SizedBox(height: 4),
    ];

    if (all == null) {
      return [...header, _note(app.nearbyWorkersLoading ? 'Loading workers…' : 'Pull down to load.')];
    }
    // Neither the manager nor their parcels say where they are: there is no
    // region to match, and saying so is more use than an empty list.
    if (region.isEmpty) {
      return [
        ...header,
        _note('Your region is not known yet. Add your area to your profile — or ask the '
            'landowner to give your parcels a location — and workers near you appear here. '
            'Until then, search by name or phone.'),
        OutlineActionButton(
          label: 'Add your area',
          icon: Icons.place_outlined,
          height: 44,
          fontSize: 9.5,
          color: AppColors.forest,
          borderColor: AppColors.hair,
          onTap: () async {
            await Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => const EditProfileScreen()));
            if (mounted) await _load();
          },
        ),
      ];
    }
    if (all.isEmpty) {
      return [
        ...header,
        _note('No workers near you have listed themselves yet. Search by name or phone, '
            'or register someone by phone above.'),
      ];
    }
    return [
      ...header,
      for (final w in all) _WorkerCard(worker: w, onTap: () => _hire(w)),
      if (app.nearbyWorkersHasMore) ...[
        const SizedBox(height: 14),
        OutlineActionButton(
          label: app.nearbyWorkersLoading ? 'Loading…' : 'Show more workers',
          height: 44,
          fontSize: 9.5,
          color: AppColors.forest,
          borderColor: AppColors.hair,
          onTap: app.nearbyWorkersLoading ? null : () => app.loadNearbyWorkers(more: true),
        ),
      ],
    ];
  }

  Widget _note(String text) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 26),
        child: Text(text,
            style: AppText.sans(size: 12.5, color: AppColors.muted, weight: FontWeight.w400, height: 1.6)),
      );
}

class _WorkerCard extends StatelessWidget {
  final WorkerCandidate worker;
  final VoidCallback onTap;

  const _WorkerCard({required this.worker, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final w = worker;
    final status = w.isHired ? 'Hired' : (w.isAvailable ? 'Available' : 'Not available');

    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 20),
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.ink))),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                UserAvatar(photoId: w.photoId, initials: w.initials, size: 46, initialsSize: 15),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(w.fullName, style: AppText.serif(size: 20, height: 1.1)),
                      const SizedBox(height: 4),
                      Kicker(
                        '${w.location ?? 'Area not given'} — '
                        '${w.yearsExperience == null ? 'experience not given' : '${w.yearsExperience} yrs exp.'}',
                        size: 10.5,
                        track: .12,
                      ),
                    ],
                  ),
                ),
                Text(status.toUpperCase(),
                    style: AppText.kicker(
                        color: w.isHired
                            ? AppColors.moss
                            : w.isAvailable
                                ? AppColors.forest
                                : AppColors.faint,
                        size: 8.5,
                        letterSpacing: .14)),
              ],
            ),
            if (w.isHired) ...[
              const SizedBox(height: 10),
              Text('Works on ${w.hiredParcels.join(' · ')}',
                  style: AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400)),
            ],
            if (w.skills.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(w.skills.join(' · '),
                  style: AppText.sans(size: 11.5, color: AppColors.body, weight: FontWeight.w400)),
            ],
            Container(
              margin: const EdgeInsets.only(top: 15),
              decoration: const BoxDecoration(
                  border: Border(
                      top: BorderSide(color: AppColors.line), bottom: BorderSide(color: AppColors.line))),
              child: Row(
                children: [
                  // Unrated is unmeasured, not bad.
                  _stat(w.avgRating == null ? '—' : w.avgRating!.toStringAsFixed(1),
                      w.ratingCount == 0 ? 'Unrated' : 'Rating (${w.ratingCount})', AppColors.brass,
                      right: true),
                  _stat('${w.activeFarms}', 'Farms now', AppColors.ink, right: true),
                  _stat(w.yearsExperience == null ? '—' : '${w.yearsExperience}', 'Years', AppColors.moss),
                ],
              ),
            ),
            if (w.isAvailable) ...[
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Kicker(w.isHired ? 'Add to another parcel' : 'Hire',
                      size: 8.5, track: .16, color: AppColors.forest),
                  const SizedBox(width: 6),
                  const Icon(Icons.arrow_forward, size: 13, color: AppColors.forest),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _stat(String value, String label, Color color, {bool right = false}) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration:
            right ? const BoxDecoration(border: Border(right: BorderSide(color: AppColors.line))) : null,
        alignment: Alignment.center,
        child: Column(
          children: [
            Text(value, style: AppText.serif(size: 17, color: color)),
            const SizedBox(height: 3),
            Kicker(label, size: 7.5, track: .12, color: const Color(0xFFA7ADA2)),
          ],
        ),
      ),
    );
  }
}
