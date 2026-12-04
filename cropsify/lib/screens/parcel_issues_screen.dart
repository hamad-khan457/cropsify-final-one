import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/ml/treatment_guide.dart';
import '../data/models/scan_result_model.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/treatment_guide_view.dart';

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "20 Nov 2026, 11:05 AM" in the phone's time.
String scanWhen(DateTime d) {
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  final m = d.minute.toString().padLeft(2, '0');
  return '${d.day} ${_months[d.month - 1]} ${d.year}, $h:$m ${d.hour < 12 ? 'AM' : 'PM'}';
}

Color _tone(ScanResultModel s) => s.isLowConfidence
    ? AppColors.amber
    : switch (s.status) {
        ScanStatus.healthy => AppColors.moss,
        ScanStatus.warning => AppColors.amber,
        ScanStatus.danger => AppColors.clay,
      };

/// One scan from the parcel's record, as the landowner sees it on the parcel:
/// the disease, when it was scanned and how sure the model was. Tapping it opens
/// [ScanIssueScreen].
class ScanIssueCard extends StatelessWidget {
  final ScanResultModel scan;
  const ScanIssueCard({super.key, required this.scan});

  @override
  Widget build(BuildContext context) {
    final s = scan;
    final tone = _tone(s);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: AppColors.card,
        shape: RoundedRectangleBorder(
          side: const BorderSide(color: AppColors.line),
          borderRadius: context.corners.br,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => ScanIssueScreen(scan: s))),
          child: Container(
            decoration: BoxDecoration(border: Border(left: BorderSide(color: tone, width: 3))),
            padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(s.disease, style: AppText.serif(size: 18, height: 1.2)),
                      const SizedBox(height: 4),
                      Text('Scanned ${scanWhen(s.scanTime)}',
                          style: AppText.sans(size: 11.5, color: AppColors.faint, weight: FontWeight.w500)),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text('${s.confidence.toStringAsFixed(0)}%', style: AppText.serif(size: 20, color: tone)),
                    Text(s.isLowConfidence ? 'not sure' : 'confidence',
                        style: AppText.sans(size: 10, color: AppColors.muted, weight: FontWeight.w500)),
                  ],
                ),
                const SizedBox(width: 2),
                const Icon(Icons.chevron_right, size: 18, color: AppColors.faint),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One scan, opened from its card: what the model found, how sure it was, and
/// the treatment Cropsify suggests — the same bundled guide the manager saw
/// when they scanned. Below the confidence threshold the result is a guess and
/// nothing is suggested, as on the scan screen.
class ScanIssueScreen extends StatefulWidget {
  final ScanResultModel scan;
  const ScanIssueScreen({super.key, required this.scan});

  @override
  State<ScanIssueScreen> createState() => _ScanIssueScreenState();
}

class _ScanIssueScreenState extends State<ScanIssueScreen> {
  Treatment? _treatment;
  bool _loaded = false;

  bool get _suggests => widget.scan.status != ScanStatus.healthy && !widget.scan.isLowConfidence;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!_suggests) return;
    Treatment? t;
    try {
      t = await context.read<AppState>().treatmentFor(widget.scan.rawLabel);
    } catch (_) {
      t = null;
    }
    if (mounted) setState(() { _treatment = t; _loaded = true; });
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.scan;
    final tone = _tone(s);
    final kicker = s.isLowConfidence
        ? 'NOT SURE'
        : switch (s.status) {
            ScanStatus.healthy => 'NO DISEASE FOUND',
            ScanStatus.warning => 'DETECTED',
            ScanStatus.danger => 'DETECTED — ACT SOON',
          };
    final muted = AppText.sans(size: 12.5, color: AppColors.muted, weight: FontWeight.w400, height: 1.55);

    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            const SubScreenHeader(title: 'Scan details'),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 30),
                children: [
                  Kicker(kicker, color: tone, size: 8.5),
                  const SizedBox(height: 8),
                  Text(s.disease, style: AppText.serif(size: 28, height: 1.1)),
                  const SizedBox(height: 6),
                  Text('Scanned ${scanWhen(s.scanTime)}',
                      style: AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400)),
                  const SizedBox(height: 18),
                  _confidence(s, tone),
                  const SizedBox(height: 26),
                  const SectionHeaderRow(title: 'Cropsify suggests', titleSize: 20),
                  const SizedBox(height: 10),
                  if (s.status == ScanStatus.healthy && !s.isLowConfidence)
                    Text('The leaf was healthy — nothing to treat.', style: muted)
                  else if (s.isLowConfidence)
                    const GuideNotice(
                      'The model was not sure enough to suggest a treatment. A wrong spray costs '
                      'money and can harm the crop, so ask your manager to scan the leaf again in '
                      'daylight, close to one affected leaf.',
                      AppColors.amber,
                      AppColors.amberWash,
                    )
                  else if (!_loaded)
                    Text('Looking up treatment…', style: muted)
                  else if (_treatment == null)
                    const NoTreatmentGuidance()
                  else
                    TreatmentGuideView(treatment: _treatment!, crop: s.crop),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// How sure the model was, against the level it needs before suggesting a treatment.
  Widget _confidence(ScanResultModel s, Color tone) {
    final needed = ScanResultModel.lowConfidenceBelow.toStringAsFixed(0);
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: AppColors.card,
        border: Border.all(color: AppColors.line),
        borderRadius: context.corners.br,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              const Expanded(child: Kicker('Confidence score', size: 8)),
              Text('${s.confidence.toStringAsFixed(0)}%', style: AppText.serif(size: 26, color: tone)),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: (s.confidence.clamp(0, 100) / 100).toDouble(),
              minHeight: 6,
              backgroundColor: AppColors.line,
              valueColor: AlwaysStoppedAnimation(tone),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            s.isLowConfidence
                ? 'Below the $needed% Cropsify needs before it suggests a treatment.'
                : 'How sure the model is that this is ${s.disease}. Cropsify suggests a '
                    'treatment from $needed% up.',
            style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400, height: 1.5),
          ),
        ],
      ),
    );
  }
}
