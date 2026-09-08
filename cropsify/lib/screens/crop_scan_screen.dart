import 'package:flutter/material.dart';
import '../theme.dart';
import '../widgets/common.dart';

class CropScanScreen extends StatefulWidget {
  const CropScanScreen({super.key});
  @override
  State<CropScanScreen> createState() => _CropScanScreenState();
}

enum _Phase { idle, scanning, result }

class _CropScanScreenState extends State<CropScanScreen> {
  _Phase phase = _Phase.idle;

  void _scan() {
    setState(() => phase = _Phase.scanning);
    Future.delayed(const Duration(milliseconds: 1800), () {
      if (mounted) setState(() => phase = _Phase.result);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            SubScreenHeader(title: 'Crop scan', subtitle: 'AI disease detection'),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                children: [
                  AspectRatio(
                    aspectRatio: 1,
                    child: Container(
                      decoration: BoxDecoration(color: const Color(0xFF2A3D30), border: Border.all(color: AppColors.line)),
                      alignment: Alignment.center,
                      child: phase == _Phase.scanning
                          ? Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const SizedBox(
                                  width: 30,
                                  height: 30,
                                  child: CircularProgressIndicator(strokeWidth: 1.8, color: AppColors.brass),
                                ),
                                const SizedBox(height: 16),
                                Text('Analysing leaf pattern…', style: AppText.kicker(color: AppColors.cream, size: 9.5)),
                              ],
                            )
                          : Icon(
                              phase == _Phase.result ? Icons.eco_outlined : Icons.center_focus_weak,
                              size: 44,
                              color: phase == _Phase.result ? AppColors.amber : AppColors.brass,
                            ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  if (phase == _Phase.idle) ...[
                    Text('Position the leaf or crop section in the frame, then capture to run AI disease detection.',
                        style: AppText.sans(size: 13, color: AppColors.muted, weight: FontWeight.w400, height: 1.6)),
                    const SizedBox(height: 22),
                    PrimaryButton(label: 'Capture & scan', height: 56, onTap: _scan),
                  ],
                  if (phase == _Phase.scanning)
                    Text('Comparing against the regional disease model…', style: AppText.sans(size: 13, color: AppColors.muted, weight: FontWeight.w400)),
                  if (phase == _Phase.result) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.ink), bottom: BorderSide(color: AppColors.line))),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('MODERATE CONFIDENCE — 78%', style: AppText.kicker(color: AppColors.amber, size: 8.5)),
                          const SizedBox(height: 8),
                          Text('Early-stage leaf rust', style: AppText.serif(size: 26)),
                          const SizedBox(height: 8),
                          Text('Isolated to the lower canopy on the scanned rows. Not yet estate-wide.',
                              style: AppText.sans(size: 12.5, color: AppColors.muted, weight: FontWeight.w400, height: 1.6)),
                        ],
                      ),
                    ),
                    const SizedBox(height: 18),
                    Kicker('Recommended action'),
                    const SizedBox(height: 10),
                    Text('Apply a targeted fungicide within 48 hours and re-scan the same rows in 5 days to confirm containment.',
                        style: AppText.sans(size: 13, color: AppColors.moss, weight: FontWeight.w400, height: 1.6)),
                    const SizedBox(height: 22),
                    PrimaryButton(label: 'Create treatment task', height: 54, onTap: () {
                      showToast(context, 'Treatment task created');
                      Navigator.of(context).maybePop();
                    }),
                    const SizedBox(height: 8),
                    OutlineActionButton(label: 'Scan another section', height: 52, color: AppColors.forest, onTap: () => setState(() => phase = _Phase.idle)),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
