import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/manager_model.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import '../widgets/common.dart' show showToast;
import '../widgets/manager_ui.dart';
import '../widgets/report_sheet.dart';
import '../widgets/user_avatar.dart';
import 'assign_manager_sheet.dart';
import 'manager_performance_screen.dart';

/// One manager, as a landowner deciding whether to hire them sees them (FR4.1).
///
/// Opens on the row the list already has, then fills in from `GET /managers/:id`
/// — the profile carries the email and phone that search deliberately leaves
/// out. The Assign button hands over a parcel with its budget; a manager already
/// on some of the landowner's parcels can be assigned another from here too.
class ManagerProfileScreen extends StatefulWidget {
  final ManagerModel manager;
  const ManagerProfileScreen({super.key, required this.manager});

  @override
  State<ManagerProfileScreen> createState() => _ManagerProfileScreenState();
}

class _ManagerProfileScreenState extends State<ManagerProfileScreen> {
  late ManagerModel _m = widget.manager;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final full =
          await context.read<AppState>().managerProfile(widget.manager.id);
      if (mounted) setState(() => _m = full);
    } on AppException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _assign() async {
    final assigned = await showAssignManagerSheet(context, _m);
    if (!assigned || !mounted) return;
    showToast(context, '${_m.fullName} now has access');
    await _load(); // their platform-wide parcel count changed
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final mine = app.myManagerEntry(_m.id);
    final held = mine?.parcelIds ?? const <String>[];
    final canAssignMore = app.parcelChoices.any((c) => !held.contains(c.id));

    return MPage(
      title: 'Manager',
      onRefresh: _load,
      bottom: MPrimaryButton(
        label: mine == null ? 'Assign to a parcel' : 'Assign another parcel',
        icon: Icons.add_task_rounded,
        onTap: canAssignMore ? _assign : null,
      ),
      children: [
        _header(mine != null),
        _stats(),
        if (_error != null) MBanner(_error!, kind: MBannerKind.error),
        if (mine != null)
          MCard(
            color: MColors.leafWash,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                const MIconBadge(Icons.layers_rounded, size: 36, tone: MTone(MColors.card, MColors.forest)),
                const SizedBox(width: 10),
                Expanded(child: Text('Manages for you', style: _cardHead)),
              ]),
              const SizedBox(height: 10),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final n in mine.parcelNames) MPill(n, tone: const MTone(MColors.card, MColors.forest)),
              ]),
              const SizedBox(height: 12),
              MSecondaryButton(
                label: 'View performance',
                icon: Icons.insights_rounded,
                color: MColors.forest,
                onTap: () => Navigator.of(context)
                    .push(MaterialPageRoute(builder: (_) => ManagerPerformanceScreen(manager: _m))),
              ),
            ]),
          ),
        if (_m.specializations.isNotEmpty)
          MCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _head(Icons.workspace_premium_rounded, 'Specialities'),
              const SizedBox(height: 10),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final s in _m.specializations) MPill(s, tone: MTone.brass),
              ]),
            ]),
          ),
        if ((_m.bio ?? '').trim().isNotEmpty)
          MCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _head(Icons.person_outline_rounded, 'About'),
              const SizedBox(height: 8),
              Text(_m.bio!.trim(), style: MText.body(color: MColors.body).copyWith(fontSize: 14)),
            ]),
          ),
        MCard(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
          child: Column(children: [
            _row(Icons.mail_outline_rounded, 'Email', _m.email ?? (_loading ? '…' : 'Not shared')),
            _row(Icons.phone_outlined, 'Phone', _m.phone ?? (_loading ? '…' : 'Not shared')),
            _row(Icons.place_outlined, 'Location', _m.location ?? 'Not given', last: true),
          ]),
        ),
      ],
    );
  }

  TextStyle get _cardHead => MText.body(weight: FontWeight.w600).copyWith(fontSize: 16);

  Widget _head(IconData icon, String title) => Row(children: [
        MIconBadge(icon, size: 36),
        const SizedBox(width: 10),
        Expanded(child: Text(title, style: _cardHead)),
      ]);

  Widget _header(bool hired) {
    final (status, tone) =
        hired ? ('Hired', MTone.leaf) : (_m.isAvailable ? ('Available', MTone.slate) : ('Not available', MTone.neutral));
    return MCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          UserAvatar(photoId: _m.photoId, initials: _m.initials, size: 64, initialsSize: 21),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_m.fullName, style: MText.pageTitle()),
                if (_m.qualification != null) ...[
                  const SizedBox(height: 2),
                  Text(_m.qualification!, style: MText.secondary(color: MColors.body, weight: FontWeight.w500)),
                ],
                const SizedBox(height: 6),
                MMeta(Icons.place_outlined, _m.location ?? 'Location not given'),
                const SizedBox(height: 8),
                MPill(status, tone: tone, icon: hired ? Icons.check_rounded : null),
                // An offensive profile picture can be reported (FE-2).
                if (_m.photoId != null)
                  TextButton.icon(
                    style: TextButton.styleFrom(padding: EdgeInsets.zero, visualDensity: VisualDensity.compact),
                    onPressed: () =>
                        showReportSheet(context, target: ReportTarget.profilePhoto, entityId: _m.photoId!),
                    icon: const Icon(Icons.flag_outlined, size: 16, color: MColors.muted),
                    label: Text('Report photo', style: MText.pill(color: MColors.muted)),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _stats() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // An unrated manager is unmeasured, not bad.
        _stat(Icons.star_rounded, MTone.brass, _m.avgRating == null ? '—' : _m.avgRating!.toStringAsFixed(1),
            _m.ratingCount == 0 ? 'Unrated' : 'Rating (${_m.ratingCount})'),
        const SizedBox(width: 10),
        _stat(Icons.layers_rounded, MTone.leaf, '${_m.assignedParcels}', 'Parcels in all'),
        const SizedBox(width: 10),
        _stat(Icons.workspace_premium_rounded, MTone.slate,
            _m.yearsExperience == null ? '—' : '${_m.yearsExperience}', 'Years'),
      ],
    );
  }

  Widget _row(IconData icon, String label, String value, {bool last = false}) => Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          border: last ? null : const Border(bottom: BorderSide(color: MColors.skeleton)),
        ),
        child: Row(
          children: [
            MIconBadge(icon, size: 34),
            const SizedBox(width: 12),
            Text(label, style: MText.secondary()),
            const SizedBox(width: 16),
            Expanded(
              child: Text(value, textAlign: TextAlign.right, style: MText.body(weight: FontWeight.w600)),
            ),
          ],
        ),
      );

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
