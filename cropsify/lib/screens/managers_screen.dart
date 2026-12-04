import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/manager_model.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/user_avatar.dart';
import 'invite_manager_screen.dart';
import 'manager_profile_screen.dart';

/// Managers (FR4.1–FR4.4).
///
/// One directory of every manager on Cropsify, searchable by name, speciality,
/// region or exact email. Managers already on this landowner's parcels are not
/// a separate list: they appear in the same one, marked "Hired" with the
/// parcels they cover. Tapping a manager opens their profile, where the Assign
/// button hands over a parcel with its budget.
///
/// The per-manager figures are deliberately sparse: done, overdue and accuracy
/// come from the performance endpoint, which is per-manager and not worth a
/// request each for a list.
class ManagersScreen extends StatefulWidget {
  /// Shown as the landowner's Managers tab: no back button, the shell's header
  /// is above it. Pushed from elsewhere it is a page of its own.
  final bool asTab;
  const ManagersScreen({super.key, this.asTab = false});

  @override
  State<ManagersScreen> createState() => _ManagersScreenState();
}

class _ManagersScreenState extends State<ManagersScreen> {
  final _search = TextEditingController();
  Timer? _debounce;
  String _query = '';
  String? _error;

  @override
  void initState() {
    super.initState();
    // Not awaited: the screen renders its shell and fills in. After the first
    // frame, because each load notifies AppState at once, and notifying while
    // this route is still being built is an error.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final app = context.read<AppState>();
      unawaited(app.loadMyManagers());
      unawaited(app.loadAllManagers());
      // The budgets the assign and invite forms pre-fill from.
      if (app.financeSummary == null) unawaited(_quietly(app.loadFinance()));
    });
  }

  /// A background load whose failure the screen has nothing to say about.
  static Future<void> _quietly(Future<void> load) async {
    try {
      await load;
    } on AppException {
      // Shown as empty; pull-to-refresh retries.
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
    // A request per keystroke would put a dozen searches on a rural connection
    // for one word.
    _debounce = Timer(const Duration(milliseconds: 400), _runSearch);
  }

  Future<void> _runSearch() async {
    if (!mounted) return;
    setState(() => _error = null);
    try {
      await context.read<AppState>().searchManagers(query: _query);
    } on AppException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  /// The invite screen comes back with an email or phone when that person is
  /// already a manager on Cropsify. They should be assigned, not invited, so the
  /// list searches for them and shows them here with the Assign button.
  Future<void> _openInvite() async {
    final contact = await Navigator.of(context).push<String>(
        MaterialPageRoute(builder: (_) => const InviteManagerScreen()));
    if (!mounted || contact == null || contact.isEmpty) return;
    _debounce?.cancel();
    _search.text = contact;
    setState(() => _query = contact);
    await _runSearch();
    if (mounted) {
      showToast(context, 'Already on Cropsify — open them below to assign');
    }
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
            if (!widget.asTab)
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 4, 22, 12),
              child: Row(children: [
                BackSquareButton(onTap: () => Navigator.of(context).maybePop()),
                const SizedBox(width: 14),
                Text('Managers', style: AppText.serif(size: 22)),
              ]),
            ),
            Expanded(
              child: RefreshIndicator(
                color: AppColors.brass,
                onRefresh: () =>
                    Future.wait([app.loadMyManagers(), app.loadAllManagers()]),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      margin: const EdgeInsets.only(bottom: 8),
                      decoration: const BoxDecoration(
                          border: Border(
                              bottom: BorderSide(color: Color(0xFFCFC7B6)))),
                      child: Row(
                        children: [
                          const Icon(Icons.search,
                              size: 16, color: Color(0xFFA7ADA2)),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: _search,
                              onChanged: _onQueryChanged,
                              textInputAction: TextInputAction.search,
                              onSubmitted: (_) => _runSearch(),
                              style: AppText.sans(
                                  size: 14, weight: FontWeight.w400),
                              decoration: InputDecoration(
                                isDense: true,
                                border: InputBorder.none,
                                hintText: 'Search by name, email or speciality',
                                hintStyle: AppText.sans(
                                    size: 14,
                                    color: AppColors.faint,
                                    weight: FontWeight.w400),
                              ),
                            ),
                          ),
                          if (_query.isNotEmpty)
                            InkWell(
                              onTap: () {
                                _search.clear();
                                setState(() => _query = '');
                              },
                              child: const Icon(Icons.close,
                                  size: 16, color: Color(0xFFA7ADA2)),
                            ),
                        ],
                      ),
                    ),

                    // Always here: inviting by email is one of the tab's three jobs,
                    // not something only offered when the list is empty.
                    const SizedBox(height: 12),
                    OutlineActionButton(
                      label: 'Invite a manager by email',
                      icon: Icons.mail_outline,
                      height: 46,
                      fontSize: 9.5,
                      color: AppColors.forest,
                      borderColor: AppColors.hair,
                      onTap: _openInvite,
                    ),

                    if (_error != null) ...[
                      const SizedBox(height: 10),
                      Text(_error!,
                          style: AppText.sans(
                              size: 12,
                              color: AppColors.clay,
                              weight: FontWeight.w500)),
                    ],

                    if (searching)
                      ..._searchResults(app)
                    else
                      ..._allManagers(app),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Which of the caller's parcels each manager covers, by manager id. The
  /// caller's own parcels, not the manager's platform-wide count.
  Map<String, List<String>> _hired(AppState app) => {
        for (final e in app.myManagers ?? const <MyManager>[])
          e.manager.id: e.parcelNames
      };

  List<Widget> _searchResults(AppState app) {
    if (app.managersLoading) return [_note('Searching…')];

    final results = app.managerResults;
    if (results == null) return [_note('Type at least two characters.')];
    final hired = _hired(app);
    if (results.isEmpty) {
      return [
        _note('Nobody matched "$_query". If they are not on Cropsify yet, '
            'invite them by email above.')
      ];
    }
    return [
      const SizedBox(height: 8),
      Kicker('${results.length} match${results.length == 1 ? '' : 'es'}',
          size: 9, track: .2),
      const SizedBox(height: 4),
      for (final m in results)
        _ManagerCard(manager: m, yourParcels: hired[m.id] ?? const []),
    ];
  }

  /// Every manager registered on Cropsify — hired ones included, marked as
  /// such — whenever nothing is typed in the search box.
  List<Widget> _allManagers(AppState app) {
    final all = app.allManagers;
    final count = all == null
        ? ''
        : ' · ${all.length}${app.allManagersHasMore ? '+' : ''}';
    final header = [
      const SizedBox(height: 26),
      Kicker('Managers on Cropsify$count', size: 9, track: .2),
      const SizedBox(height: 4),
    ];
    if (all == null) {
      return [
        ...header,
        _note(
            app.allManagersLoading ? 'Loading managers…' : 'Pull down to load.')
      ];
    }
    if (all.isEmpty) {
      return [
        ...header,
        _note(
            'No managers have registered on Cropsify yet. Invite someone by email.')
      ];
    }

    final hired = _hired(app);
    return [
      ...header,
      for (final m in all)
        _ManagerCard(manager: m, yourParcels: hired[m.id] ?? const []),
      if (app.allManagersHasMore) ...[
        const SizedBox(height: 14),
        OutlineActionButton(
          label: app.allManagersLoading ? 'Loading…' : 'Show more managers',
          height: 44,
          fontSize: 9.5,
          color: AppColors.forest,
          borderColor: AppColors.hair,
          onTap: app.allManagersLoading
              ? null
              : () => app.loadAllManagers(more: true),
        ),
      ],
    ];
  }

  Widget _note(String text) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 26),
        child: Text(text,
            style: AppText.sans(
                size: 12.5,
                color: AppColors.muted,
                weight: FontWeight.w400,
                height: 1.6)),
      );
}

class _ManagerCard extends StatelessWidget {
  final ManagerModel manager;

  /// Names of the *caller's* parcels this manager covers. Empty for a search
  /// result, which says "Available" rather than claiming a relationship.
  final List<String> yourParcels;

  const _ManagerCard({required this.manager, required this.yourParcels});

  @override
  Widget build(BuildContext context) {
    final m = manager;
    final assigned = yourParcels.isNotEmpty;

    return InkWell(
      onTap: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => ManagerProfileScreen(manager: m))),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 20),
        decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: AppColors.ink))),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                UserAvatar(
                    photoId: m.photoId,
                    initials: m.initials,
                    size: 46,
                    initialsSize: 15),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(m.fullName,
                          style: AppText.serif(size: 20, height: 1.1)),
                      const SizedBox(height: 4),
                      Kicker(
                        '${m.location ?? 'Location not given'} — '
                        '${m.yearsExperience == null ? 'experience not given' : '${m.yearsExperience} yrs exp.'}',
                        size: 10.5,
                        track: .12,
                      ),
                    ],
                  ),
                ),
                Text(
                  (assigned
                          ? 'Hired'
                          : m.isAvailable
                              ? 'Available'
                              : 'Not available')
                      .toUpperCase(),
                  style: AppText.kicker(
                      color: assigned ? AppColors.moss : AppColors.faint,
                      size: 8.5,
                      letterSpacing: .14),
                ),
              ],
            ),
            if (assigned) ...[
              const SizedBox(height: 10),
              Text('Manages ${yourParcels.join(' · ')}',
                  style: AppText.sans(
                      size: 11.5,
                      color: AppColors.muted,
                      weight: FontWeight.w400)),
            ],
            if (m.specializations.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(m.specializations.join(' · '),
                  style: AppText.sans(
                      size: 11.5,
                      color: AppColors.body,
                      weight: FontWeight.w400)),
            ],
            Container(
              margin: const EdgeInsets.only(top: 15),
              decoration: const BoxDecoration(
                  border: Border(
                      top: BorderSide(color: AppColors.line),
                      bottom: BorderSide(color: AppColors.line))),
              child: Row(
                children: [
                  // An unrated manager is unmeasured, not bad — "0.0" would read as
                  // a damning score for somebody nobody has rated yet.
                  _stat(
                      m.avgRating == null
                          ? '—'
                          : m.avgRating!.toStringAsFixed(1),
                      m.ratingCount == 0
                          ? 'Unrated'
                          : 'Rating (${m.ratingCount})',
                      AppColors.brass,
                      right: true),
                  _stat('${m.assignedParcels}', 'Parcels in all', AppColors.ink,
                      right: true),
                  _stat(
                      m.yearsExperience == null ? '—' : '${m.yearsExperience}',
                      'Years',
                      AppColors.moss),
                ],
              ),
            ),
            const SizedBox(height: 12),
            const Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Kicker('View profile',
                    size: 8.5, track: .16, color: AppColors.forest),
                SizedBox(width: 6),
                Icon(Icons.arrow_forward, size: 13, color: AppColors.forest),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _stat(String value, String label, Color color, {bool right = false}) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: right
            ? const BoxDecoration(
                border: Border(right: BorderSide(color: AppColors.line)))
            : null,
        alignment: Alignment.center,
        child: Column(
          children: [
            Text(value, style: AppText.serif(size: 17, color: color)),
            const SizedBox(height: 3),
            Kicker(label,
                size: 7.5, track: .12, color: const Color(0xFFA7ADA2)),
          ],
        ),
      ),
    );
  }
}
