import 'package:flutter/material.dart';

import '../data/api/app_exception.dart';
import '../manager_theme.dart';
import '../widgets/manager_ui.dart';
import 'settings_detail_screen.dart';

/// The server refused because the Free plan is full (402 PLAN_LIMIT): say so
/// in its words, and offer the way to Pro. Nothing was saved.
Future<void> showPlanLimit(BuildContext context, AppException e) async {
  final upgrade = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: MColors.card,
      shape: RoundedRectangleBorder(borderRadius: MShape.r(MShape.card)),
      icon: const MIconBadge(Icons.workspace_premium_rounded),
      title: Text('Upgrade to Pro', style: MText.pageTitle()),
      content: Text(e.message, style: MText.body(color: MColors.body).copyWith(fontSize: 14)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text('Not now', style: MText.secondary(color: MColors.muted, weight: FontWeight.w600)),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          style: FilledButton.styleFrom(backgroundColor: MColors.forest, shape: const StadiumBorder()),
          child: Text('See plans', style: MText.button(size: 14)),
        ),
      ],
    ),
  );
  if (upgrade == true && context.mounted) {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const SettingsDetailScreen(title: 'Billing & plan')),
    );
  }
}
