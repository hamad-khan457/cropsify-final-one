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
    Future.delayed(const Duration(milliseconds: 1600), () {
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
            const SubScreenHeader(title: 'Disease scan'),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                children: [
                  AspectRatio(
                    aspectRatio: 1,
                    child: Container(
                      decoration: BoxDecoration(
                        color: const Color(0xFF2A3D30),
                        border: Border.all(color: AppColors.line),
                      ),
                      alignment: Alignment.center,
                      child: Icon(
                        phase == _Phase.result ? Icons.eco_outlined : Icons.center_focus_weak,
                        size: 44,
                        color: phase == _Phase.result ? AppColors.amber : AppColors.brass,
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  if (phase == _Phase.idle) ...[
                    Text(
                      'Point the camera at an affected leaf. The model diagnoses common wheat, cotton and sugarcane diseases and recommends treatment.',
                      style: AppText.sans(size: 13, color: AppColors.muted, weight: FontWeight.w400, height: 1.6),
                    ),
                    const SizedBox(height: 22),
                    PrimaryButton(label: 'Capture & diagnose', height: 56, onTap: _scan),
                  ],
                  if (phase == _Phase.scanning)
                    Column(
                      children: [
                        const SizedBox(
                          width: 28,
                          height: 28,
                          child: CircularProgressIndicator(strokeWidth: 1.8, color: AppColors.brass),
                        ),
                        const SizedBox(height: 16),
                        Text('Analysing leaf…', style: AppText.serif(size: 20)),
                        const SizedBox(height: 6),
                        Text('CNN model · on-device',
                            style: AppText.sans(
                                size: 11, color: const Color(0xFFA7ADA2), weight: FontWeight.w400)),
                      ],
                    ),
                  if (phase == _Phase.result) ...[
                    Container(
                      padding: const EdgeInsets.only(top: 18, bottom: 6),
                      decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.ink))),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('DETECTED — 92% CONFIDENCE',
                              style: AppText.kicker(color: AppColors.clay, size: 8.5)),
                          const SizedBox(height: 8),
                          Text('Leaf rust (Puccinia)', style: AppText.serif(size: 28, height: 1.1)),
                        ],
                      ),
                    ),
                    Container(
                      margin: const EdgeInsets.only(top: 12),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      decoration: const BoxDecoration(
                        border: Border(
                          top: BorderSide(color: AppColors.line),
                          bottom: BorderSide(color: AppColors.line),
                        ),
                      ),
                      child: RichText(
                        text: TextSpan(
                          style: AppText.sans(
                              size: 13, color: AppColors.moss, weight: FontWeight.w400, height: 1.62),
                          children: [
                            TextSpan(
                              text: 'Recommended — ',
                              style: AppText.sans(size: 13, color: AppColors.ink, weight: FontWeight.w700),
                            ),
                            const TextSpan(
                              text:
                                  "apply a propiconazole-based fungicide within 48h. Avoid spraying before Thursday's forecast rain; the Saturday morning window is ideal.",
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    PrimaryButton(
                      label: 'Create treatment task',
                      height: 54,
                      onTap: () {
                        showToast(context, 'Treatment task created');
                        Navigator.of(context).maybePop();
                      },
                    ),
                    const SizedBox(height: 8),
                    OutlineActionButton(
                      label: 'Scan again',
                      height: 52,
                      color: AppColors.forest,
                      borderColor: const Color(0xFFCFC7B6),
                      onTap: _scan,
                    ),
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
