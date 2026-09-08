import 'package:flutter/material.dart';
import '../data/sample_data.dart';
import '../theme.dart';
import '../widgets/common.dart';

class NotificationsScreen extends StatelessWidget {
  const NotificationsScreen({super.key});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 4, 22, 16),
              child: Row(
                children: [
                  BackSquareButton(onTap: () => Navigator.of(context).maybePop()),
                  const SizedBox(width: 14),
                  Expanded(child: Text('Notifications', style: AppText.serif(size: 24))),
                  Text('Read all', style: AppText.kicker(color: AppColors.brass, size: 9)),
                ],
              ),
            ),
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.fromLTRB(22, 0, 22, 30),
                itemCount: SampleData.notifs.length,
                itemBuilder: (context, i) {
                  final n = SampleData.notifs[i];
                  return Container(
                    padding: const EdgeInsets.symmetric(vertical: 18),
                    decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(padding: const EdgeInsets.only(top: 2), child: Icon(n.icon, size: 17, color: n.tone)),
                        const SizedBox(width: 15),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Text('${n.tag.toUpperCase()} — ${n.time}', style: AppText.kicker(size: 8.5)),
                                  const SizedBox(width: 9),
                                  if (n.unread)
                                    Container(width: 5, height: 5, decoration: const BoxDecoration(shape: BoxShape.circle, color: AppColors.clay)),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(n.title, style: AppText.serif(size: 19, height: 1.28)),
                              const SizedBox(height: 4),
                              Text(n.body, style: AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400, height: 1.55)),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
