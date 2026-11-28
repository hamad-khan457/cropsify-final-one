import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/scan_result_model.dart';
import '../data/models/scan_treatment_model.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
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

    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            SubScreenHeader(
              title: 'Disease history',
              subtitle: widget.parcelName ?? 'Your scans',
            ),
            Expanded(
              child: RefreshIndicator(
                color: AppColors.brass,
                onRefresh: _load,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                  children: [
                    if (_loading && scans == null)
                      const Padding(
                        padding: EdgeInsets.only(top: 40),
                        child: Center(
                          child: SizedBox(
                            width: 26, height: 26,
                            child: CircularProgressIndicator(strokeWidth: 1.8, color: AppColors.brass),
                          ),
                        ),
                      ),
                    if (_error != null) _notice(_error!, AppColors.clay, AppColors.clayWash),

                    if (recurring.isNotEmpty) ...[
                      const SectionHeaderRow(title: 'Keeps coming back', titleSize: 20),
                      const SizedBox(height: 12),
                      for (final i in recurring)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: _notice(i.summary, AppColors.amber, AppColors.amberWash),
                        ),
                      const SizedBox(height: 14),
                    ],

                    if (!_prevention.isEmpty) ...[
                      PreventionSection(advice: _prevention, showParcel: widget.parcelId == null),
                      const SizedBox(height: 22),
                    ],

                    if (scans != null) ...[
                      SectionHeaderRow(
                        title: 'Scans',
                        titleSize: 20,
                        trailing: Kicker('${scans.length}'),
                      ),
                      const SizedBox(height: 4),
                      if (scans.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 18),
                          child: Text(
                            widget.parcelId == null
                                ? 'No scans yet. Scan a leaf to start the record.'
                                : 'No scans filed on this parcel yet. Prevention advice appears '
                                    'once there is a detection to base it on.',
                            style: AppText.sans(size: 12.5, color: AppColors.muted, weight: FontWeight.w400, height: 1.55),
                          ),
                        ),
                      for (final s in scans) _scanCard(s),
                    ],
                    const SizedBox(height: 16),
                    PrimaryButton(
                      label: 'New scan',
                      height: 52,
                      icon: Icons.center_focus_weak,
                      onTap: () async {
                        await Navigator.of(context).push(MaterialPageRoute(
                            builder: (_) => CropScanScreen(parcelId: widget.parcelId)));
                        if (mounted) _load();
                      },
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _scanCard(ScanResultModel s) {
    final tone = s.isLowConfidence
        ? AppColors.amber
        : switch (s.status) {
            ScanStatus.healthy => AppColors.moss,
            ScanStatus.warning => AppColors.amber,
            ScanStatus.danger => AppColors.clay,
          };
    // Recording a treatment against a guess or a healthy leaf would put a record
    // on the parcel for a disease nobody confirmed.
    final treatable = s.id != null && s.parcelId != null &&
        s.status != ScanStatus.healthy && !s.isLowConfidence;

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 16),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: Text(s.disease, style: AppText.serif(size: 18, height: 1.2))),
              Text('${s.confidence.toStringAsFixed(0)}%',
                  style: AppText.sans(size: 12, color: tone, weight: FontWeight.w700)),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            [
              _day(s.scanTime),
              if (s.scannedByName != null) s.scannedByName!,
              if (s.isLowConfidence) 'uncertain',
            ].join(' · '),
            style: AppText.sans(size: 11, color: AppColors.faint, weight: FontWeight.w500),
          ),
          for (final t in s.treatments) _treatmentRow(s, t),
          if (treatable) ...[
            const SizedBox(height: 10),
            InkWell(
              onTap: () => _record(s),
              child: Text('+ Record what was applied',
                  style: AppText.sans(size: 12, color: AppColors.brassDeep, weight: FontWeight.w600)),
            ),
          ],
        ],
      ),
    );
  }

  Widget _treatmentRow(ScanResultModel s, ScanTreatment t) {
    final body = AppText.sans(size: 12, color: AppColors.body, weight: FontWeight.w400, height: 1.5);
    final latest = t.latestFollowUp;
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.only(left: 12),
      decoration: const BoxDecoration(border: Border(left: BorderSide(color: AppColors.brass, width: 2))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${t.method.label}: ${t.summary}', style: body.copyWith(fontWeight: FontWeight.w600)),
          Text('Applied ${_day(t.appliedAt)}${t.appliedByName == null ? '' : ' by ${t.appliedByName}'}',
              style: AppText.sans(size: 11, color: AppColors.faint, weight: FontWeight.w400)),
          if (t.notes != null) Text(t.notes!, style: body),
          for (final f in t.followUps)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Rated ${f.effectiveness}/5 · ${f.effectivenessLabel} — ${_day(f.ratedAt)}'
                '${f.ratedByName == null ? '' : ', ${f.ratedByName}'}'
                '${f.photoId == null ? '' : ' · photo'}',
                style: AppText.sans(
                    size: 11.5,
                    color: f.effectiveness >= 4 ? AppColors.moss : AppColors.amber,
                    weight: FontWeight.w600),
              ),
            ),
          if (latest == null && t.rescanTaskId != null)
            Text('Re-scan task raised for the manager',
                style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w500)),
          const SizedBox(height: 4),
          InkWell(
            onTap: () => _rate(s, t),
            child: Text(latest == null ? 'Did it work? Rate it' : 'Rate again',
                style: AppText.sans(size: 11.5, color: AppColors.brassDeep, weight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }

  Widget _notice(String text, Color ink, Color wash) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: wash,
        border: Border.all(color: ink.withOpacity(.35)),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Text(text, style: AppText.sans(size: 12, color: ink, weight: FontWeight.w500, height: 1.55)),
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
    final body = AppText.sans(size: 12.5, color: AppColors.body, weight: FontWeight.w400, height: 1.55);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeaderRow(title: 'Prevent it next time', titleSize: 20),
        for (final group in advice.byDisease.values) ...[
          const SizedBox(height: 14),
          Text(
            showParcel ? '${group.first.disease} · ${group.first.parcelName}' : group.first.disease,
            style: AppText.sans(size: 13.5, color: AppColors.ink, weight: FontWeight.w600),
          ),
          const SizedBox(height: 2),
          Text('Because: ${group.first.basis}.',
              style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w500, height: 1.5)),
          const SizedBox(height: 6),
          for (final item in group)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(item.isRotation ? '↻  ' : '•  ', style: body),
                  Expanded(
                    child: Text(item.text,
                        style: item.isRotation ? body.copyWith(fontWeight: FontWeight.w600) : body),
                  ),
                ],
              ),
            ),
          if (group.first.source != null) ...[
            const SizedBox(height: 4),
            Text('Source: ${{for (final i in group) if (i.source != null) i.source!}.join(' · ')}',
                style: AppText.sans(size: 10.5, color: AppColors.faint, weight: FontWeight.w400, height: 1.5)),
          ],
        ],
        for (final l in advice.limitations) ...[
          const SizedBox(height: 10),
          Text(l, style: AppText.sans(size: 11.5, color: AppColors.amber, weight: FontWeight.w500, height: 1.5)),
        ],
      ],
    );
  }
}
