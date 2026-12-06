import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/manager_model.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import '../widgets/common.dart' show showToast;
import '../widgets/manager_ui.dart';
import '../widgets/user_avatar.dart';
import 'invite_manager_screen.dart';
import 'manager_detail_screen.dart';
import 'manager_profile_screen.dart';
import 'parcel_manager_screen.dart' show ManagerParcel;

/// Managers (FR4.1–FR4.4).
///
/// One directory of every manager on Cropsify, searchable by name, speciality,
/// region or exact email. Managers already on this landowner's parcels are
/// listed first under "Your managers", marked "Hired" with the parcels they
/// cover, and open their payments and rating; everyone else follows under
/// "Managers on Cropsify". Tapping one of those opens their profile, where the
/// Assign button hands over a parcel with its budget. Search results stay one
/// list, with hired managers marked.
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
    final hiredCount = app.myManagers?.length ?? 0;

    final list = RefreshIndicator(
      color: MColors.forest,
      onRefresh: () => Future.wait([app.loadMyManagers(), app.loadAllManagers()]),
      child: ListView(
        padding: mTabPadding(context),
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          if (widget.asTab) ...[
            MScreenHeading(
              kicker: hiredCount == 0 ? 'Find someone to run your land' : '$hiredCount hired by you',
              title: 'Managers',
            ),
            mGap,
          ],
          _searchBar(),
          if (_error != null) ...[
            const SizedBox(height: 10),
            MBanner(_error!, kind: MBannerKind.error),
          ],
          mGap,
          // Always here: inviting by email is one of the tab's three jobs, not
          // something only offered when the list is empty.
          MCard(
            color: MColors.hero,
            padding: const EdgeInsets.all(16),
            onTap: _openInvite,
            child: Row(children: [
              Container(
                width: 46,
                height: 46,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: const Color(0x24FFFFFF), borderRadius: MShape.r(MShape.field)),
                child: const Icon(Icons.person_add_alt_1_rounded, color: Colors.white, size: 24),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Invite a manager', style: MText.cardTitle(color: Colors.white)),
                  const SizedBox(height: 2),
                  Text('Not on Cropsify yet? Send them an invite by email.',
                      style: MText.secondary(color: MColors.heroText)),
                ]),
              ),
              const SizedBox(width: 8),
              Container(
                width: 36,
                height: 36,
                decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                child: const Icon(Icons.arrow_forward_rounded, size: 20, color: MColors.hero),
              ),
            ]),
          ),
          if (searching) ..._searchResults(app) else ..._allManagers(app),
        ],
      ),
    );

    if (widget.asTab) return list;
    return Scaffold(
      backgroundColor: MColors.page,
      body: SafeArea(
        child: Column(children: [
          const MTopBar(title: 'Managers'),
          Expanded(child: list),
        ]),
      ),
    );
  }

  /// A white rounded search bar with a green search icon, outlined while typed in.
  Widget _searchBar() {
    return Container(
      height: 52,
      padding: const EdgeInsets.only(left: 6, right: 4),
      decoration: BoxDecoration(
        color: MColors.card,
        borderRadius: MShape.r(MShape.button),
        border: Border.all(color: MColors.cardBorder),
        boxShadow: MShape.iconButtonShadow,
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: MColors.leafWash, borderRadius: MShape.r(12)),
            child: const Icon(Icons.search_rounded, size: 20, color: MColors.forest),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              controller: _search,
              onChanged: _onQueryChanged,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _runSearch(),
              style: MText.body(),
              cursorColor: MColors.forest,
              decoration: InputDecoration(
                isDense: true,
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: EdgeInsets.zero,
                hintText: 'Search name, email or speciality',
                hintMaxLines: 1,
                hintStyle: MText.body(color: MColors.muted).copyWith(overflow: TextOverflow.ellipsis),
              ),
            ),
          ),
          if (_query.isNotEmpty)
            IconButton(
              tooltip: 'Clear',
              onPressed: () {
                _search.clear();
                setState(() => _query = '');
              },
              icon: const Icon(Icons.cancel_rounded, size: 20, color: MColors.muted),
            ),
        ],
      ),
    );
  }

  /// Which of the caller's parcels each manager covers, by manager id. The
  /// caller's own parcels, not the manager's platform-wide count.
  Map<String, MyManager> _hired(AppState app) => {
        for (final e in app.myManagers ?? const <MyManager>[]) e.manager.id: e
      };

  List<Widget> _searchResults(AppState app) {
    if (app.managersLoading) return [mGap, _note('Searching…', Icons.hourglass_empty)];

    final results = app.managerResults;
    if (results == null) return [mGap, _note('Type at least two characters.', Icons.keyboard_outlined)];
    final hired = _hired(app);
    if (results.isEmpty) {
      return [
        mGap,
        _note('Nobody matched "$_query". If they are not on Cropsify yet, invite them by email above.',
            Icons.person_search_outlined),
      ];
    }
    return [
      mGap,
      MSectionLabel('${results.length} match${results.length == 1 ? '' : 'es'}', strong: true),
      const SizedBox(height: 8),
      for (final m in results) ...[
        _ManagerCard(manager: m, hire: hired[m.id]),
        const SizedBox(height: 12),
      ],
    ];
  }

  /// With nothing typed in the search box: the caller's own managers first,
  /// under "Your managers", then everyone else registered on Cropsify.
  List<Widget> _allManagers(AppState app) => [..._yourManagers(app), ..._otherManagers(app)];

  /// The managers on the caller's parcels. Each opens their payments and
  /// rating. Drawn from the directory row when it is loaded, which carries the
  /// photo and rating the assignment row may lack.
  List<Widget> _yourManagers(AppState app) {
    final mine = app.myManagers ?? const <MyManager>[];
    if (mine.isEmpty) return const [];
    final directory = {for (final m in app.allManagers ?? const <ManagerModel>[]) m.id: m};
    return [
      mGap,
      MSectionLabel('Your managers · ${mine.length}', strong: true),
      const SizedBox(height: 8),
      for (final e in mine) ...[
        _ManagerCard(manager: directory[e.manager.id] ?? e.manager, hire: e),
        const SizedBox(height: 12),
      ],
    ];
  }

  /// Every other manager registered on Cropsify. The caller's own are listed
  /// above, so they are left out here rather than shown twice.
  List<Widget> _otherManagers(AppState app) {
    final hired = _hired(app);
    final all = app.allManagers?.where((m) => !hired.containsKey(m.id)).toList();
    final count = all == null ? '' : ' · ${all.length}${app.allManagersHasMore ? '+' : ''}';
    final header = [
      mGap,
      MSectionLabel('Managers on Cropsify$count', strong: true),
      const SizedBox(height: 8),
    ];
    if (all == null) {
      return [
        ...header,
        _note(app.allManagersLoading ? 'Loading managers…' : 'Pull down to load.', Icons.hourglass_empty),
      ];
    }
    if (all.isEmpty) {
      return [
        ...header,
        _note(
            hired.isEmpty
                ? 'No managers have registered on Cropsify yet. Invite someone by email.'
                : 'No other managers on Cropsify yet. Invite someone by email.',
            Icons.groups_outlined),
      ];
    }

    return [
      ...header,
      for (final m in all) ...[
        _ManagerCard(manager: m),
        const SizedBox(height: 12),
      ],
      if (app.allManagersHasMore)
        MSecondaryButton(
          label: app.allManagersLoading ? 'Loading…' : 'Show more managers',
          icon: Icons.expand_more_rounded,
          color: MColors.forest,
          onTap: app.allManagersLoading ? null : () => app.loadAllManagers(more: true),
        ),
    ];
  }

  Widget _note(String text, IconData icon) => MEmptyState(icon: icon, compact: true, message: text);
}

class _ManagerCard extends StatelessWidget {
  final ManagerModel manager;

  /// This manager's work on the *caller's* parcels, or null when they are not
  /// hired by the caller (the card then says "Available").
  final MyManager? hire;

  const _ManagerCard({required this.manager, this.hire});

  /// Names of the caller's parcels this manager covers.
  List<String> get yourParcels => hire?.parcelNames ?? const [];

  /// The hired parcels with their assignment ids, which the detail screen's
  /// payments and rating are keyed on.
  List<ManagerParcel> get _parcels {
    final e = hire;
    if (e == null) return const [];
    return [
      for (var i = 0; i < e.parcelIds.length; i++)
        if (i < e.assignmentIds.length && e.assignmentIds[i].isNotEmpty)
          (assignmentId: e.assignmentIds[i], parcelId: e.parcelIds[i], parcelName: e.parcelNames[i]),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final m = manager;
    final assigned = yourParcels.isNotEmpty;
    final parcels = _parcels;
    final (statusText, statusTone, statusIcon) = assigned
        ? ('Hired', MTone.leaf, Icons.check_rounded)
        : m.isAvailable
            ? ('Available', MTone.slate, Icons.circle)
            : ('Not available', MTone.neutral, null);

    // A hired manager opens their detail (payments, rating); anyone else opens
    // their public profile, where Assign hands over a parcel.
    return MCard(
      highlight: assigned ? MColors.forest.withOpacity(.35) : null,
      onTap: () => Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => parcels.isNotEmpty
              ? ManagerDetailScreen(manager: m, parcels: parcels)
              : ManagerProfileScreen(manager: m))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              UserAvatar(photoId: m.photoId, initials: m.initials, size: 50, initialsSize: 16),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(m.fullName, maxLines: 1, overflow: TextOverflow.ellipsis, style: MText.cardTitle()),
                    const SizedBox(height: 4),
                    MMeta(Icons.place_outlined, m.location ?? 'Location not given'),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              MPill(statusText, tone: statusTone, icon: statusIcon == Icons.circle ? null : statusIcon),
            ],
          ),
          if (assigned) ...[
            const SizedBox(height: 10),
            MMeta(Icons.layers_outlined, 'Manages ${yourParcels.join(' · ')}',
                color: MColors.forest, weight: FontWeight.w500),
          ],
          if (m.specializations.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final s in m.specializations.take(4)) MPill(s, tone: MTone.neutral),
            ]),
          ],
          const SizedBox(height: 14),
          Row(
            children: [
              // An unrated manager is unmeasured, not bad — "0.0" would read as
              // a damning score for somebody nobody has rated yet.
              _stat(Icons.star_rounded, MColors.brass, m.avgRating == null ? '—' : m.avgRating!.toStringAsFixed(1),
                  m.ratingCount == 0 ? 'Unrated' : 'Rating (${m.ratingCount})'),
              const SizedBox(width: 8),
              _stat(Icons.layers_rounded, MColors.forest, '${m.assignedParcels}', 'Parcels in all'),
              const SizedBox(width: 8),
              _stat(Icons.workspace_premium_rounded, MColors.slate,
                  m.yearsExperience == null ? '—' : '${m.yearsExperience}', 'Years'),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.only(top: 10),
            decoration: const BoxDecoration(border: Border(top: BorderSide(color: MColors.skeleton))),
            child: Row(children: [
              Expanded(
                child: Text(assigned ? 'Payments & rating' : 'View profile',
                    style: MText.secondary(color: MColors.forest, weight: FontWeight.w600)),
              ),
              const Icon(Icons.chevron_right_rounded, size: 22, color: MColors.forest),
            ]),
          ),
        ],
      ),
    );
  }

  Widget _stat(IconData icon, Color color, String value, String label) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
        decoration: BoxDecoration(color: MColors.field, borderRadius: MShape.r(MShape.field)),
        child: Column(
          children: [
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 4),
              Flexible(
                child: Text(value,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: MText.figure(size: 17, color: MColors.ink)),
              ),
            ]),
            const SizedBox(height: 2),
            Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: MText.pill(color: MColors.muted, weight: FontWeight.w400).copyWith(fontSize: 11)),
          ],
        ),
      ),
    );
  }
}
