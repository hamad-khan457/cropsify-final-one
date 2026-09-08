import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

class WorkerTaskDetailScreen extends StatelessWidget {
  final WorkerTaskModel task;
  const WorkerTaskDetailScreen({super.key, required this.task});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final rtl = app.lang == 'ur';
    final title = rtl ? task.titleUr : task.titleEn;
    final parcel = rtl ? task.parcelUr : task.parcelEn;
    final ins = rtl ? task.insUr : task.insEn;

    return Directionality(
      textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
      child: Scaffold(
        backgroundColor: AppColors.paper,
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 4, 22, 12),
                child: Row(children: [
                  BackSquareButton(onTap: () => Navigator.of(context).maybePop()),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(task.status.label.toUpperCase(), style: AppText.kicker(color: task.status.color, size: 8.5)),
                        const SizedBox(height: 3),
                        Text(title, style: rtl ? AppText.urdu(size: 22) : AppText.serif(size: 22)),
                      ],
                    ),
                  ),
                  OutlinedButton(
                    onPressed: app.toggleLang,
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: AppColors.line2),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(3)),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    ),
                    child: Icon(Icons.language, size: 14, color: AppColors.forest),
                  ),
                ]),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                  children: [
                    Row(
                      children: [
                        Text(task.priority.label.toUpperCase(), style: AppText.kicker(color: task.priority.color, size: 8.5)),
                        const SizedBox(width: 10),
                        Container(width: 14, height: 1, color: AppColors.line2),
                        const SizedBox(width: 10),
                        Text(parcel.toUpperCase(), style: AppText.kicker(size: 8.5)),
                      ],
                    ),
                    const SizedBox(height: 22),
                    Kicker(rtl ? 'ہدایات' : 'Instructions'),
                    const SizedBox(height: 10),
                    Text(ins, style: rtl ? AppText.urdu(size: 16, height: 2.1) : AppText.sans(size: 14, weight: FontWeight.w400, height: 1.65)),
                    if (task.fbEn != null) ...[
                      const SizedBox(height: 22),
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(color: AppColors.brassWash, border: Border.all(color: AppColors.line2)),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Kicker(rtl ? 'رائے — ${task.fbBy}' : 'Feedback — ${task.fbBy}', color: AppColors.brassDeep),
                            const SizedBox(height: 8),
                            Text(rtl ? (task.fbUr ?? '') : (task.fbEn ?? ''), style: rtl ? AppText.urdu(size: 15) : AppText.sans(size: 13, weight: FontWeight.w400, height: 1.6)),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 26),
                    if (task.status == TaskStatus.assigned)
                      PrimaryButton(label: rtl ? 'کام شروع کریں' : 'Start task', height: 56, onTap: () {
                        context.read<AppState>().startWorkerTask(task);
                      }),
                    if (task.status == TaskStatus.inProgress) ...[
                      OutlineActionButton(label: rtl ? 'تصویر لیں' : 'Attach photo proof', height: 54, color: AppColors.forest, icon: Icons.add_a_photo_outlined, onTap: () {
                        showToast(context, rtl ? 'تصویر منسلک ہو گئی' : 'Photo attached');
                      }),
                      const SizedBox(height: 8),
                      PrimaryButton(label: rtl ? 'جمع کروائیں' : 'Submit for review', height: 56, onTap: () {
                        context.read<AppState>().submitWorkerTask(task);
                        Navigator.of(context).maybePop();
                      }),
                    ],
                    if (task.status == TaskStatus.submitted)
                      Text(rtl ? 'منیجر کے جائزے کا انتظار ہے۔' : 'Waiting for your manager to review this submission.',
                          style: AppText.sans(size: 12.5, color: AppColors.muted, weight: FontWeight.w400)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
