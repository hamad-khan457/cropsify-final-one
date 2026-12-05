import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/scan_result_model.dart';
import '../data/models/scan_treatment_model.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import '../widgets/common.dart' show showToast;
import '../widgets/manager_ui.dart';
import '../widgets/treatment_sheets.dart';
import 'crop_scan_screen.dart';

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
String _day(DateTime? d) => d == null ? '—' : '${d.day} ${_months[d.month - 1]} ${d.year}';

/// Detection and treatment history (FR6.5, M6 FE-5/6).
///
/// With a [parcelId] it is the parcel's record — every scan anyone filed there,
/// what was applied, how it was rated — plus the recurrence and prevention the
/// server derived from that record. Without one it is the user's own scans.
///
/// Nothing here is computed on the phone: seasons, recurrence and advice are the
/// server's, and an empty history shows no advice rather than a generic tip list.
class ScanHistoryScreen extends StatefulWidget {
  final String? parcelId;
  final String? parcelName;
  const ScanHistoryScreen({super.key, this.parcelId, this.parcelName});

  @override
  State<ScanHistoryScreen> createState() => _ScanHistoryScreenState();
}

class _ScanHistoryScreenState extends State<ScanHistoryScreen> {
  List<ScanResultModel>? _scans;
  List<ScanInsight> _insights = const [];
  PreventionAdvice _prevention = const PreventionAdvice();
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final app = context.read<AppState>();
    setState(() { _loading = true; _error = null; });
    try {
      final pid = widget.parcelId;
      final results = await Future.wait([
        if (pid != null) app.parcelScanHistory(pid) else app.loadScanHistory().then((_) => app.scanHistory ?? <ScanResultModel>[]),
        app.scanInsights(parcelId: pid),
        app.scanPrevention(parcelId: pid),
      ]);
      if (!mounted) return;
      setState(() {
        _scans = results[0] as List<ScanResultModel>;
        _insights = results[1] as List<ScanInsight>;
        _prevention = results[2] as PreventionAdvice;
      });
    } on AppException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// The newest later scan of the same parcel, to compare a treatment against.
  ScanResultModel? _laterScan(ScanResultModel scan, ScanTreatment t) {
    final after = t.appliedAt;
    if (after == null) return null;
    return (_scans ?? const <ScanResultModel>[])
        .where((s) => s.id != scan.id && s.parcelId == scan.parcelId && s.scanTime.isAfter(after))
        .fold<ScanResultModel?>(null, (best, s) => best == null || s.scanTime.isAfter(best.scanTime) ? s : best);
  }

  Future<void> _record(ScanResultModel scan) async {
    final saved = await showRecordTreatmentSheet(context, scanId: scan.id!, disease: scan.disease);
    if (saved && mounted) {
      showToast(context, 'Treatment recorded');
      _load();
    }
  }

  Future<void> _rate(ScanResultModel scan, ScanTreatment t) async {
    final later = _laterScan(scan, t);
    final saved = await showRateTreatmentSheet(
      context,
      treatment: t,
      disease: scan.disease,
      followUpScanId: later?.id,
      followUpScanLabel: later == null ? null : '${_day(later.scanTime)} (${later.disease})',
    );
    if (saved && mounted) {
      showToast(context, 'Rating saved');
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final scans = _scans;
    final recurring = _insights.where((i) => i.recurring).toList();

    return MPage(
      title: 'Disease history',
      onRefresh: _load,
      bottom: MPrimaryButton(
        label: 'New scan',
        icon: Icons.center_focus_weak,
        onTap: () async {
          await Navigator.of(context)
              .push(MaterialPageRoute(builder: (_) => CropScanScreen(parcelId: widget.parcelId)));
          if (mounted) _load();
        },
      ),
      children: [
        Row(children: [
          const Icon(Icons.place_outlined, size: 16, color: MColors.muted),
          const SizedBox(width: 6),
          Expanded(child: Text(widget.parcelName ?? 'Your scans', style: MText.secondary())),
        ]),
        if (_loading && scans == null)
          const Padding(
            padding: EdgeInsets.only(top: 30),
            child: Center(child: CircularProgressIndicator(strokeWidth: 2.2, color: MColors.forest)),
          ),
        if (_error != null) MBanner(_error!, kind: MBannerKind.error),
        if (recurring.isNotEmpty)
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const MSectionLabel('Keeps coming back', strong: true),
            const SizedBox(height: 8),
            for (final i in recurring) ...[
              MBanner(i.summary, kind: MBannerKind.warning, icon: Icons.repeat_rounded),
              const SizedBox(height: 8),
            ],
          ]),
        if (!_prevention.isEmpty) MCard(child: PreventionSection(advice: _prevention, showParcel: widget.parcelId == null)),
        if (scans != null)
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            MSectionLabel('Scans', strong: true, trailing: MPill('${scans.length}', tone: MTone.leaf)),
            const SizedBox(height: 8),
            if (scans.isEmpty)
              MEmptyState(
                icon: Icons.center_focus_weak,
                compact: true,
                message: widget.parcelId == null
                    ? 'No scans yet. Scan a leaf to start the record.'
                    : 'No scans filed on this parcel yet. Prevention advice appears once there is a '
                        'detection to base it on.',
              ),
            for (final s in scans) ...[
              _scanCard(s),
              const SizedBox(height: 10),
            ],
          ]),
      ],
    );
  }

  Widget _scanCard(ScanResultModel s) {
    final tone = s.isLowConfidence
        ? MTone.amber
        : switch (s.status) {
            ScanStatus.healthy => MTone.leaf,
            ScanStatus.warning => MTone.amber,
            ScanStatus.danger => MTone.clay,
          };
    // Recording a treatment against a guess or a healthy leaf would put a record
    // on the parcel for a disease nobody confirmed.
    final treatable = s.id != null && s.parcelId != null && s.status != ScanStatus.healthy && !s.isLowConfidence;

    return MCard(
      radius: MShape.tile,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              MIconBadge(s.status == ScanStatus.healthy ? Icons.eco_rounded : Icons.coronavirus_outlined,
                  size: 40, tone: tone),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(s.disease, style: MText.body(weight: FontWeight.w600).copyWith(fontSize: 16)),
                  Text(
                    [
                      _day(s.scanTime),
                      if (s.scannedByName != null) s.scannedByName!,
                      if (s.isLowConfidence) 'uncertain',
                    ].join(' · '),
                    style: MText.pill(color: MColors.muted, weight: FontWeight.w400),
                  ),
                ]),
              ),
              const SizedBox(width: 8),
              MPill('${s.confidence.toStringAsFixed(0)}%', tone: tone),
            ],
          ),
          for (final t in s.treatments) _treatmentRow(s, t),
          if (treatable) ...[
            const SizedBox(height: 10),
            MSecondaryButton(
              label: 'Record what was applied',
              icon: Icons.add_rounded,
              color: MColors.forest,
              compact: true,
              onTap: () => _record(s),
            ),
          ],
        ],
      ),
    );
  }

  Widget _treatmentRow(ScanResultModel s, ScanTreatment t) {
    final body = MText.secondary(color: MColors.body);
    final latest = t.latestFollowUp;
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: MColors.field, borderRadius: MShape.r(MShape.field)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            const Icon(Icons.healing_outlined, size: 16, color: MColors.forest),
            const SizedBox(width: 6),
            Expanded(child: Text('${t.method.label}: ${t.summary}', style: body.copyWith(fontWeight: FontWeight.w600))),
          ]),
          const SizedBox(height: 2),
          Text('Applied ${_day(t.appliedAt)}${t.appliedByName == null ? '' : ' by ${t.appliedByName}'}',
              style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
          if (t.notes != null) Text(t.notes!, style: body),
          for (final f in t.followUps)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: MPill(
                'Rated ${f.effectiveness}/5 · ${f.effectivenessLabel} — ${_day(f.ratedAt)}'
                '${f.ratedByName == null ? '' : ', ${f.ratedByName}'}'
                '${f.photoId == null ? '' : ' · photo'}',
                tone: f.effectiveness >= 4 ? MTone.leaf : MTone.amber,
              ),
            ),
          if (latest == null && t.rescanTaskId != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('Re-scan task raised for the manager', style: MText.pill(color: MColors.muted)),
            ),
          const SizedBox(height: 4),
          TextButton.icon(
            onPressed: () => _rate(s, t),
            style: TextButton.styleFrom(padding: EdgeInsets.zero, visualDensity: VisualDensity.compact),
            icon: const Icon(Icons.star_outline_rounded, size: 18, color: MColors.forest),
            label: Text(latest == null ? 'Did it work? Rate it' : 'Rate again',
                style: MText.secondary(color: MColors.forest, weight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }
}

/// Prevention advice from `/scan/prevention`, grouped by disease, each group
/// headed by the history fact behind it. Shared by the history screen and the
/// parcel detail. Shows nothing at all for an empty answer.
class PreventionSection extends StatelessWidget {
  final PreventionAdvice advice;

  /// Name the parcel on each group when the list spans several parcels.
  final bool showParcel;
  const PreventionSection({super.key, required this.advice, this.showParcel = false});

  @override
  Widget build(BuildContext context) {
    if (advice.isEmpty) return const SizedBox.shrink();
    final body = MText.secondary(color: MColors.body);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(children: [
          const MIconBadge(Icons.shield_outlined, size: 36),
          const SizedBox(width: 10),
          Expanded(
              child: Text('Prevent it next time', style: MText.body(weight: FontWeight.w600).copyWith(fontSize: 16))),
        ]),
        for (final group in advice.byDisease.values) ...[
          const SizedBox(height: 12),
          Text(
            showParcel ? '${group.first.disease} · ${group.first.parcelName}' : group.first.disease,
            style: MText.body(weight: FontWeight.w600).copyWith(fontSize: 14),
          ),
          Text('Because: ${group.first.basis}.', style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
          const SizedBox(height: 4),
          for (final item in group)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2, right: 8),
                    child: Icon(item.isRotation ? Icons.autorenew_rounded : Icons.check_circle_outline_rounded,
                        size: 16, color: MColors.forest),
                  ),
                  Expanded(
                    child: Text(item.text, style: item.isRotation ? body.copyWith(fontWeight: FontWeight.w600) : body),
                  ),
                ],
              ),
            ),
          if (group.first.source != null) ...[
            const SizedBox(height: 4),
            Text('Source: ${{for (final i in group) if (i.source != null) i.source!}.join(' · ')}',
                style: MText.pill(color: MColors.muted, weight: FontWeight.w400).copyWith(fontSize: 11)),
          ],
        ],
        for (final l in advice.limitations) ...[
          const SizedBox(height: 10),
          MBanner(l, kind: MBannerKind.warning),
        ],
      ],
    );
  }
}
