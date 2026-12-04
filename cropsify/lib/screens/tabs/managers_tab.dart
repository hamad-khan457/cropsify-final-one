import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/api/app_exception.dart';
import '../../data/landowner_mocks.dart';
import '../../data/models/manager_model.dart';
import '../../models.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/ui_kit.dart';
import '../../widgets/user_avatar.dart';
import '../assign_manager_sheet.dart';
import '../invite_manager_screen.dart';
import '../manager_detail_screen.dart';
import '../manager_profile_screen.dart';
import '../managers_screen.dart';
import '../parcel_manager_screen.dart' show ManagerParcel;

/// The landowner's Managers tab, in two lists:
///
/// * **Hired** — the managers on their parcels ([AppState.myManagers], which
///   fans out over the parcels). Each opens [ManagerDetailScreen] on Payments
///   or on Rating.
/// * **Available** — managers on Cropsify who are free to take a parcel
///   ([AppState.allManagers], `GET /managers/search`), less the ones already
///   hired. Profile opens their page; Send offer is the assign sheet.
///
/// "Invite manager" opens a panel for someone not on Cropsify yet; Send invite
/// carries the number to [InviteManagerScreen], which sends the invitation.
class ManagersTab extends StatefulWidget {
  /// This tab's index in the landowner shell.
  static const index = 3;

  const ManagersTab({super.key});

  @override
  State<ManagersTab> createState() => _ManagersTabState();
}

class _ManagersTabState extends State<ManagersTab> {
  bool _requested = false;
  bool _requestedDirectory = false;
  String? _error;
  int _view = 0; // 0 hired, 1 available
  bool _inviteOpen = false;
  final _phone = TextEditingController();

  @override
  void dispose() {
    _phone.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      await context.read<AppState>().loadMyManagers();
    } on AppException catch (e) {
      if (mounted) setState(() => _error = e.isNetwork ? 'No connection — pull down to try again.' : e.message);
    }
  }

  Future<void> _loadDirectory({bool more = false}) async {
    try {
      await context.read<AppState>().loadAllManagers(more: more);
    } on AppException catch (e) {
      if (mounted) showToast(context, e.isNetwork ? 'No connection — pull down to try again.' : e.message);
    }
  }

  Future<void> _refresh() async {
    await _load();
    if (_view == 1 && mounted) await _loadDirectory();
  }

  void _pickView(int i) {
    setState(() => _view = i);
    final app = context.read<AppState>();
    if (i == 1 && !_requestedDirectory && app.isAuthenticated && app.allManagers == null) {
      _requestedDirectory = true;
      _loadDirectory();
    }
  }

  List<ManagerParcel> _parcelsOf(MyManager e) => [
        for (var i = 0; i < e.parcelIds.length; i++)
          if (i < e.assignmentIds.length && e.assignmentIds[i].isNotEmpty)
            (assignmentId: e.assignmentIds[i], parcelId: e.parcelIds[i], parcelName: e.parcelNames[i]),
      ];

  Future<void> _open(MyManager e, {int tab = 0}) async {
    final parcels = _parcelsOf(e);
    if (parcels.isEmpty) return;
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ManagerDetailScreen(manager: e.manager, parcels: parcels, initialTab: tab),
    ));
    // They may have been paid, re-rated or removed.
    if (mounted) _load();
  }

  Future<void> _sendInvite() async {
    final number = _phone.text.trim();
    final result = await Navigator.of(context)
        .push<String>(MaterialPageRoute(builder: (_) => InviteManagerScreen(phone: number.isEmpty ? null : number)));
    if (!mounted) return;
    if (result != null) {
      // MANAGER_EXISTS: they already have an account, so they are offered from
      // the directory rather than invited.
      showToast(context, '$result is already on Cropsify — send them an offer');
      _pickView(1);
    } else {
      setState(() {
        _inviteOpen = false;
        _phone.clear();
      });
    }
    _load();
  }

  Future<void> _sendOffer(ManagerModel m) async {
    final assigned = await showAssignManagerSheet(context, m);
    if (!assigned || !mounted) return;
    showToast(context, '${m.fullName} now manages your parcel');
    setState(() => _view = 0);
    await _load();
    if (mounted) _loadDirectory();
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    if (!_requested && app.landownerTab == ManagersTab.index && app.myManagers == null) {
      _requested = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _load();
      });
    }
    final hired = app.myManagers;
    final hiredIds = {for (final e in hired ?? const <MyManager>[]) e.manager.id};
    final directory = app.isAuthenticated ? app.allManagers : mockAvailableManagers;
    final available = directory?.where((m) => m.isAvailable && !hiredIds.contains(m.id)).toList();

    return RefreshIndicator(
      onRefresh: _refresh,
      color: AppColors.forest,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(22, 20, 22, 30),
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          PageTitle(
            kicker: 'Your team',
            title: 'Managers',
            actions: [
              AppButton.primary('Invite manager',
                  icon: Icons.person_add_alt_1_outlined, onTap: () => setState(() => _inviteOpen = !_inviteOpen)),
            ],
          ),
          if (_inviteOpen) ...[const SizedBox(height: 16), _invitePanel()],
          const SizedBox(height: 18),
          UnderlineTabs(
            labels: [
              hired == null ? 'Hired' : 'Hired · ${hired.length}',
              available == null ? 'Available' : 'Available · ${available.length}',
            ],
            selected: _view,
            onChanged: _pickView,
          ),
          const SizedBox(height: 14),
          if (_view == 0) ..._hiredList(app, hired) else ..._availableList(app, available),
        ],
      ),
    );
  }

  Widget _invitePanel() => Container(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 16),
        decoration: BoxDecoration(
          color: AppColors.brassWash,
          border: Border.all(color: AppColors.brass.withOpacity(.35)),
          borderRadius: context.corners.br,
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text('Invite a manager', style: AppText.serif(size: 20))),
            IconButton(
              tooltip: 'Close',
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              icon: const Icon(Icons.close, size: 18, color: AppColors.brassDeep),
              onPressed: () => setState(() => _inviteOpen = false),
            ),
          ]),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              // The server sends the invitation link by email; the next screen
              // asks for the address, the parcel and its budget.
              Text('They get a link to join your farm. Add their mobile number, then their email on the next step.',
                  style: AppText.sans(size: 12, color: AppColors.brassDeep, weight: FontWeight.w400, height: 1.45)),
              const SizedBox(height: 12),
              TextField(
                controller: _phone,
                keyboardType: TextInputType.phone,
                style: AppText.sans(size: 14, color: AppColors.ink, weight: FontWeight.w500),
                cursorColor: AppColors.brass,
                decoration: InputDecoration(
                  labelText: 'Phone number',
                  hintText: '03XXXXXXXXX',
                  labelStyle: AppText.sans(size: 12, color: AppColors.muted, weight: FontWeight.w500),
                  hintStyle: AppText.sans(size: 14, color: AppColors.faint, weight: FontWeight.w400),
                  filled: true,
                  fillColor: AppColors.card,
                  border: OutlineInputBorder(
                      borderRadius: context.corners.br, borderSide: const BorderSide(color: AppColors.hair)),
                  enabledBorder: OutlineInputBorder(
                      borderRadius: context.corners.br, borderSide: const BorderSide(color: AppColors.hair)),
                  focusedBorder: OutlineInputBorder(
                      borderRadius: context.corners.br, borderSide: const BorderSide(color: AppColors.brass)),
                ),
              ),
              const SizedBox(height: 12),
              AppButton.primary('Send invite', icon: Icons.send_outlined, expand: true, onTap: _sendInvite),
            ]),
          ),
        ]),
      );

  // ── Hired ──────────────────────────────────────────────────────────────────

  List<Widget> _hiredList(AppState app, List<MyManager>? hired) {
    if (_error != null) return [_note(_error!, color: AppColors.clay)];
    if (hired == null) {
      return [_note(app.myManagersLoading ? 'Loading your managers…' : 'Pull down to load your managers.')];
    }
    if (hired.isEmpty) {
      return [
        AppCard(
          padding: const EdgeInsets.all(20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Icon(Icons.groups_outlined, color: AppColors.faint),
            const SizedBox(height: 10),
            Text('No managers hired yet', style: AppText.serif(size: 20)),
            const SizedBox(height: 4),
            Text('Send an offer to someone under Available, or invite a manager by phone.',
                style: AppText.sans(size: 12, color: AppColors.muted, weight: FontWeight.w400, height: 1.45)),
          ]),
        ),
      ];
    }
    return [
      Text('Tap a manager to see their payments and rating.',
          style: AppText.sans(size: 12, color: AppColors.muted, weight: FontWeight.w400, height: 1.45)),
      const SizedBox(height: 12),
      for (final e in hired) _HiredCard(entry: e, onOpen: (tab) => _open(e, tab: tab)),
    ];
  }

  // ── Available ──────────────────────────────────────────────────────────────

  List<Widget> _availableList(AppState app, List<ManagerModel>? available) {
    final live = app.isAuthenticated;
    if (available == null) {
      return [_note(app.allManagersLoading ? 'Loading managers…' : 'Pull down to load the managers on Cropsify.')];
    }
    return [
      Text('Managers on Cropsify who are free to take on a parcel.',
          style: AppText.sans(size: 12, color: AppColors.muted, weight: FontWeight.w400, height: 1.45)),
      const SizedBox(height: 12),
      if (available.isEmpty) _note('Nobody is available right now. Invite someone by phone instead.'),
      for (final m in available)
        _AvailableCard(
          manager: m,
          // TODO(api): no expected salary on the profile yet — see mockAskingSalaryPkr.
          askingPkr: mockAskingSalaryPkr[m.id],
          onProfile: live
              ? () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ManagerProfileScreen(manager: m)))
              : null,
          onOffer: live ? () => _sendOffer(m) : null,
        ),
      if (live && app.allManagersHasMore)
        Center(
          child: TextButton(
            style: TextButton.styleFrom(minimumSize: const Size(44, 44)),
            onPressed: app.allManagersLoading ? null : () => _loadDirectory(more: true),
            child: Text('SHOW MORE', style: AppText.kicker(color: AppColors.brassDeep, size: 9.5, letterSpacing: .16)),
          ),
        ),
      Center(
        child: TextButton(
          style: TextButton.styleFrom(minimumSize: const Size(44, 44)),
          onPressed: () async {
            await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ManagersScreen()));
            if (mounted) _load();
          },
          child: Text('SEARCH BY NAME, PLACE OR CROP ›',
              style: AppText.kicker(color: AppColors.brassDeep, size: 9, letterSpacing: .14)),
        ),
      ),
    ];
  }

  Widget _note(String text, {Color color = AppColors.faint}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 18),
        child: Text(text, style: AppText.sans(size: 12, color: color, weight: FontWeight.w400, height: 1.5)),
      );
}

/// Stars, the score and how many ratings — or "Not rated yet", never "0.0".
class _RatingLine extends StatelessWidget {
  final double? stars;
  final int count;
  const _RatingLine({required this.stars, required this.count});

  @override
  Widget build(BuildContext context) {
    if (stars == null) {
      return Text('Not rated yet', style: AppText.sans(size: 11.5, color: AppColors.faint, weight: FontWeight.w600));
    }
    return Row(mainAxisSize: MainAxisSize.min, children: [
      StarRating(value: stars!, size: 13),
      const SizedBox(width: 6),
      Text(stars!.toStringAsFixed(1), style: AppText.sans(size: 11.5, color: AppColors.brassDeep, weight: FontWeight.w700)),
      const SizedBox(width: 4),
      Text('($count)', style: AppText.sans(size: 11.5, color: AppColors.faint, weight: FontWeight.w500)),
    ]);
  }
}

/// One hired manager: who they are, which parcels, their rating, and the two
/// ways in — Payments and Rating.
class _HiredCard extends StatelessWidget {
  final MyManager entry;
  final void Function(int tab) onOpen;

  const _HiredCard({required this.entry, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    final m = entry.manager;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: AppColors.card,
        border: Border.all(color: AppColors.line),
        borderRadius: context.corners.br,
      ),
      child: Column(children: [
        InkWell(
          onTap: () => onOpen(0),
          borderRadius: context.corners.br,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 12, 14),
            child: Row(children: [
              UserAvatar(photoId: m.photoId, initials: m.initials, size: 46, initialsSize: 15),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(m.fullName, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.serif(size: 20, height: 1.1)),
                  const SizedBox(height: 4),
                  Text(
                    'Manages ${entry.parcelNames.join(' · ')}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400, height: 1.4),
                  ),
                  const SizedBox(height: 5),
                  _RatingLine(stars: m.avgRating, count: m.ratingCount),
                ]),
              ),
              const Icon(Icons.chevron_right, color: AppColors.faint),
            ]),
          ),
        ),
        Container(
          decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.line))),
          child: Row(children: [
            _link(Icons.payments_outlined, 'Payments', () => onOpen(0)),
            Container(width: 1, height: 44, color: AppColors.line),
            _link(Icons.star_outline_rounded, 'Rating', () => onOpen(1)),
          ]),
        ),
      ]),
    );
  }

  Widget _link(IconData icon, String label, VoidCallback onTap) => Expanded(
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            height: 44,
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(icon, size: 15, color: AppColors.forest),
              const SizedBox(width: 8),
              Text(label.toUpperCase(), style: AppText.kicker(color: AppColors.forest, size: 9, letterSpacing: .14)),
            ]),
          ),
        ),
      );
}

/// A manager who could be hired: where they are, experience, rating, crops,
/// what they ask for, and Profile / Send offer.
class _AvailableCard extends StatelessWidget {
  final ManagerModel manager;
  final int? askingPkr;
  final VoidCallback? onProfile;
  final VoidCallback? onOffer;

  const _AvailableCard({required this.manager, required this.askingPkr, this.onProfile, this.onOffer});

  @override
  Widget build(BuildContext context) {
    final m = manager;
    final where = [
      if (m.location != null && m.location!.isNotEmpty) m.location!,
      if (m.yearsExperience != null) '${m.yearsExperience} year${m.yearsExperience == 1 ? '' : 's'}',
    ].join(' · ');
    return AppCard(
      margin: const EdgeInsets.only(bottom: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          UserAvatar(photoId: m.photoId, initials: m.initials, size: 46, initialsSize: 15),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(m.fullName, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.serif(size: 20, height: 1.1)),
              if (where.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(where, style: AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400)),
              ],
              const SizedBox(height: 5),
              _RatingLine(stars: m.avgRating, count: m.ratingCount),
            ]),
          ),
          const SizedBox(width: 8),
          const StatusChip(label: 'Available', color: AppColors.moss),
        ]),
        if (m.specializations.isNotEmpty) ...[
          const SizedBox(height: 12),
          Wrap(spacing: 6, runSpacing: 6, children: [for (final c in m.specializations) SoftPill(c)]),
        ],
        if (askingPkr != null) ...[
          const SizedBox(height: 12),
          Text.rich(TextSpan(children: [
            TextSpan(text: 'ASKS FOR  ', style: AppText.kicker(size: 8.5, letterSpacing: .16)),
            TextSpan(text: money(askingPkr!), style: AppText.serif(size: 17)),
            TextSpan(text: '  / month', style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400)),
          ])),
        ],
        const SizedBox(height: 14),
        Row(children: [
          Expanded(child: AppButton.outline('Profile', expand: true, onTap: onProfile)),
          const SizedBox(width: 10),
          Expanded(child: AppButton.primary('Send offer', expand: true, onTap: onOffer)),
        ]),
      ]),
    );
  }
}
