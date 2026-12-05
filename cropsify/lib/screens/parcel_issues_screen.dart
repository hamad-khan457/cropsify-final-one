import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/ml/treatment_guide.dart';
import '../data/models/scan_result_model.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import '../widgets/manager_ui.dart';
import '../widgets/treatment_guide_view.dart';

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "20 Nov 2026, 11:05 AM" in the phone's time.
String scanWhen(DateTime d) {
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  final m = d.minute.toString().padLeft(2, '0');
  return '${d.day} ${_months[d.month - 1]} ${d.year}, $h:$m ${d.hour < 12 ? 'AM' : 'PM'}';
}

MTone _tone(ScanResultModel s) => s.isLowConfidence
    ? MTone.amber
    : switch (s.status) {
        ScanStatus.healthy => MTone.leaf,
        ScanStatus.warning => MTone.amber,
        ScanStatus.danger => MTone.clay,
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
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: MColors.field,
        borderRadius: MShape.r(MShape.field),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ScanIssueScreen(scan: s))),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
            child: Row(
              children: [
                MIconBadge(s.status == ScanStatus.healthy ? Icons.eco_rounded : Icons.coronavirus_outlined,
                    size: 36, tone: tone),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(s.disease, style: MText.body(weight: FontWeight.w600).copyWith(fontSize: 14)),
                      Text('Scanned ${scanWhen(s.scanTime)}',
                          style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                MPill(s.isLowConfidence ? '${s.confidence.toStringAsFixed(0)}% · not sure' : '${s.confidence.toStringAsFixed(0)}%',
                    tone: tone),
                const Icon(Icons.chevron_right_rounded, size: 22, color: MColors.forest),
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
    final verdict = s.isLowConfidence
        ? 'Not sure'
        : switch (s.status) {
            ScanStatus.healthy => 'No disease found',
            ScanStatus.warning => 'Detected',
            ScanStatus.danger => 'Detected — act soon',
          };

    return MPage(
      title: 'Scan details',
      children: [
        MCard(
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            MIconBadge(s.status == ScanStatus.healthy ? Icons.eco_rounded : Icons.coronavirus_outlined, tone: tone),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                MPill(verdict, tone: tone),
                const SizedBox(height: 6),
                Text(s.disease, style: MText.pageTitle()),
                const SizedBox(height: 2),
                MMeta(Icons.schedule_rounded, 'Scanned ${scanWhen(s.scanTime)}'),
              ]),
            ),
          ]),
        ),
        _confidence(s, tone),
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const MSectionLabel('Cropsify suggests', strong: true),
          const SizedBox(height: 8),
          if (s.status == ScanStatus.healthy && !s.isLowConfidence)
            const MBanner('The leaf was healthy — nothing to treat.', kind: MBannerKind.success)
          else if (s.isLowConfidence)
            const MBanner(
              'The model was not sure enough to suggest a treatment. A wrong spray costs money and can harm '
              'the crop, so ask your manager to scan the leaf again in daylight, close to one affected leaf.',
              kind: MBannerKind.warning,
            )
          else if (!_loaded)
            Text('Looking up treatment…', style: MText.secondary())
          else if (_treatment == null)
            const NoTreatmentGuidance()
          else
            MCard(child: TreatmentGuideView(treatment: _treatment!, crop: s.crop)),
        ]),
      ],
    );
  }

  /// How sure the model was, against the level it needs before suggesting a treatment.
  Widget _confidence(ScanResultModel s, MTone tone) {
    final needed = ScanResultModel.lowConfidenceBelow.toStringAsFixed(0);
    return MCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text('Confidence score', style: MText.body(weight: FontWeight.w600))),
              Text('${s.confidence.toStringAsFixed(0)}%', style: MText.figure(size: 24, color: tone.fg)),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: MShape.r(999),
            child: LinearProgressIndicator(
              value: (s.confidence.clamp(0, 100) / 100).toDouble(),
              minHeight: 8,
              backgroundColor: MColors.track,
              valueColor: AlwaysStoppedAnimation(tone.fg),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            s.isLowConfidence
                ? 'Below the $needed% Cropsify needs before it suggests a treatment.'
                : 'How sure the model is that this is ${s.disease}. Cropsify suggests a treatment from $needed% up.',
            style: MText.secondary(),
          ),
        ],
      ),
    );
  }
}
