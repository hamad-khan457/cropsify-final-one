import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/manager_model.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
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

    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            const SubScreenHeader(title: 'Manager'),
            Expanded(
              child: RefreshIndicator(
                color: AppColors.brass,
                onRefresh: _load,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(22, 10, 22, 26),
                  children: [
                    _header(mine != null),
                    const SizedBox(height: 18),
                    _stats(),
                    if (_error != null) ...[
                      const SizedBox(height: 14),
                      Text(_error!,
                          style: AppText.sans(
                              size: 12,
                              color: AppColors.clay,
                              weight: FontWeight.w500)),
                    ],
                    if (mine != null) ..._yours(mine.parcelNames),
                    if (_m.specializations.isNotEmpty) ...[
                      _section('Specialities'),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [for (final s in _m.specializations) _tag(s)],
                      ),
                    ],
                    if ((_m.bio ?? '').trim().isNotEmpty) ...[
                      _section('About'),
                      Text(_m.bio!.trim(),
                          style: AppText.sans(
                              size: 13,
                              color: AppColors.body,
                              weight: FontWeight.w400,
                              height: 1.6)),
                    ],
                    _section('Contact'),
                    _row('Email', _m.email ?? (_loading ? '…' : 'Not shared')),
                    _row('Phone', _m.phone ?? (_loading ? '…' : 'Not shared')),
                    _row('Location', _m.location ?? 'Not given'),
                  ],
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(22, 14, 22, 30),
              decoration: const BoxDecoration(
                color: AppColors.paper,
                border: Border(top: BorderSide(color: AppColors.line)),
              ),
              child: PrimaryButton(
                label: mine == null
                    ? 'Assign to a parcel'
                    : 'Assign another parcel',
                height: 56,
                onTap: canAssignMore ? _assign : null,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header(bool hired) {
    final status =
        hired ? 'Hired' : (_m.isAvailable ? 'Available' : 'Not available');
    return Row(
      children: [
        UserAvatar(
            photoId: _m.photoId,
            initials: _m.initials,
            size: 64,
            initialsSize: 21),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_m.fullName, style: AppText.serif(size: 26, height: 1.1)),
              if (_m.qualification != null) ...[
                const SizedBox(height: 4),
                Text(_m.qualification!,
                    style: AppText.sans(
                        size: 12.5,
                        color: AppColors.body,
                        weight: FontWeight.w500)),
              ],
              const SizedBox(height: 6),
              Kicker(
                '${_m.location ?? 'Location not given'} — '
                '${_m.yearsExperience == null ? 'experience not given' : '${_m.yearsExperience} yrs exp.'}',
                size: 10.5,
                track: .12,
              ),
              const SizedBox(height: 8),
              Kicker(status,
                  size: 9,
                  track: .16,
                  color: hired || _m.isAvailable
                      ? AppColors.moss
                      : AppColors.faint),
              // An offensive profile picture can be reported (FE-2).
              if (_m.photoId != null)
                TextButton.icon(
                  style: TextButton.styleFrom(padding: EdgeInsets.zero, visualDensity: VisualDensity.compact),
                  onPressed: () => showReportSheet(context, target: ReportTarget.profilePhoto, entityId: _m.photoId!),
                  icon: const Icon(Icons.flag_outlined, size: 14, color: AppColors.muted),
                  label: Text('Report photo', style: AppText.sans(size: 11, color: AppColors.muted)),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _stats() {
    return Container(
      decoration: const BoxDecoration(
          border: Border(
              top: BorderSide(color: AppColors.ink),
              bottom: BorderSide(color: AppColors.line))),
      child: Row(
        children: [
          // An unrated manager is unmeasured, not bad.
          _stat(
              _m.avgRating == null ? '—' : _m.avgRating!.toStringAsFixed(1),
              _m.ratingCount == 0 ? 'Unrated' : 'Rating (${_m.ratingCount})',
              AppColors.brass,
              right: true),
          _stat('${_m.assignedParcels}', 'Parcels in all', AppColors.ink,
              right: true),
          _stat(_m.yearsExperience == null ? '—' : '${_m.yearsExperience}',
              'Years', AppColors.moss),
        ],
      ),
    );
  }

  List<Widget> _yours(List<String> parcelNames) => [
        _section('Manages for you'),
        Text(parcelNames.join(' · '),
            style: AppText.sans(
                size: 13, color: AppColors.ink, weight: FontWeight.w600)),
        const SizedBox(height: 12),
        OutlineActionButton(
          label: 'View performance',
          height: 44,
          fontSize: 9.5,
          track: .18,
          color: AppColors.ink,
          borderColor: AppColors.line2,
          onTap: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => ManagerPerformanceScreen(manager: _m))),
        ),
      ];

  Widget _section(String title) => Padding(
        padding: const EdgeInsets.only(top: 26, bottom: 10),
        child: Kicker(title, size: 9, track: .2),
      );

  Widget _tag(String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: AppColors.brassWash,
          borderRadius: BorderRadius.circular(3),
        ),
        child: Text(text,
            style: AppText.sans(
                size: 12, color: AppColors.brassDeep, weight: FontWeight.w600)),
      );

  Widget _row(String label, String value) => Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: AppColors.line))),
        child: Row(
          children: [
            Kicker(label, size: 9, track: .16, color: AppColors.label),
            const SizedBox(width: 16),
            Expanded(
              child: Text(value,
                  textAlign: TextAlign.right,
                  style: AppText.sans(
                      size: 13, color: AppColors.ink, weight: FontWeight.w600)),
            ),
          ],
        ),
      );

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
