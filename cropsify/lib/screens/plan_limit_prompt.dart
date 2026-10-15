import 'package:flutter/material.dart';

import '../data/api/app_exception.dart';
import '../theme.dart';
import 'settings_detail_screen.dart';

/// The server refused because the Free plan is full (402 PLAN_LIMIT): say so
/// in its words, and offer the way to Pro. Nothing was saved.
Future<void> showPlanLimit(BuildContext context, AppException e) async {
  final upgrade = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: AppColors.paper,
      title: Text('Upgrade to Pro', style: AppText.serif(size: 20)),
      content: Text(e.message,
          style: AppText.sans(size: 13, color: AppColors.body, weight: FontWeight.w400, height: 1.5)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Not now')),
        TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('See plans')),
      ],
    ),
  );
  if (upgrade == true && context.mounted) {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const SettingsDetailScreen(title: 'Billing & plan')),
    );
  }
}
