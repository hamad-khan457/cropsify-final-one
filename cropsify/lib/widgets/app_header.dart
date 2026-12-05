import 'package:flutter/material.dart';

import '../manager_theme.dart';
import 'manager_ui.dart';
import 'profile_avatar.dart';

/// The top of every landowner tab, drawn exactly like the manager's header
/// (`manager_shell.dart`): the signed-in person with a greeting, the AI
/// assistant on its own in brass, then messages, notifications and the menu in
/// one white capsule. On the main tab ([green]) it sits on a short dark green
/// panel with rounded bottom corners that runs up under the status bar.
///
/// The manager shell keeps its own private copy so the manager screens are not
/// touched by landowner work; keep the two in step when either changes.
class MAppHeader extends StatelessWidget {
  final String name;
  final int unreadMessages;
  final int unreadNotifications;
  final VoidCallback onAssistant;
  final VoidCallback onMessages;
  final VoidCallback onNotifications;
  final VoidCallback onMenu;

  /// Tapping the picture or name — the landowner opens Edit profile.
  final VoidCallback? onProfile;
  final bool green;

  const MAppHeader({
    super.key,
    this.green = false,
    required this.name,
    required this.unreadMessages,
    required this.unreadNotifications,
    required this.onAssistant,
    required this.onMessages,
    required this.onNotifications,
    required this.onMenu,
    this.onProfile,
  });

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    final row = Padding(
      padding: EdgeInsets.fromLTRB(MShape.gutter, top + 12, MShape.gutter, green ? 20 : 6),
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onProfile,
              child: Row(
                children: [
                  const ProfileAvatar(size: 46, initialsSize: 16),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Hello 👋', maxLines: 1, style: MText.pill(color: green ? MColors.heroText : MColors.muted)),
                        const SizedBox(height: 2),
                        Text(name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MText.cardTitle(color: green ? Colors.white : MColors.ink).copyWith(fontSize: 18)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          MIconButton(
            icon: Icons.auto_awesome_outlined,
            tooltip: 'AI assistant',
            tone: MTone.brass,
            onTap: onAssistant,
          ),
          const SizedBox(width: 8),
          DecoratedBox(
            decoration: BoxDecoration(
              color: MColors.card,
              borderRadius: MShape.r(999),
              boxShadow: MShape.iconButtonShadow,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _CapsuleButton(icon: Icons.mail_outline, tooltip: 'Messages', count: unreadMessages, onTap: onMessages),
                  _CapsuleButton(
                    icon: Icons.notifications_none,
                    tooltip: 'Notifications',
                    count: unreadNotifications,
                    onTap: onNotifications,
                  ),
                  _CapsuleButton(icon: Icons.menu, tooltip: 'Menu', onTap: onMenu),
                ],
              ),
            ),
          ),
        ],
      ),
    );
    if (!green) return row;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [MColors.forest, MColors.forestDeep],
        ),
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(28)),
        boxShadow: [BoxShadow(color: Color(0x331E6B3F), blurRadius: 18, offset: Offset(0, 6))],
      ),
      child: Stack(
        children: [
          const Positioned.fill(child: CustomPaint(painter: _HeaderShapes())),
          row,
        ],
      ),
    );
  }
}

/// The faint diagonal highlight and ring on the green header.
class _HeaderShapes extends CustomPainter {
  const _HeaderShapes();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    canvas.drawPath(
      Path()
        ..moveTo(w * .52, 0)
        ..lineTo(w, 0)
        ..lineTo(w, h)
        ..lineTo(w * .78, h)
        ..close(),
      Paint()..color = const Color(0x14FFFFFF),
    );
    canvas.drawCircle(
      Offset(w * .08, h * 1.05),
      h * .45,
      Paint()
        ..color = const Color(0x12FFFFFF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 14,
    );
  }

  @override
  bool shouldRepaint(_HeaderShapes oldDelegate) => false;
}

/// One button inside the header capsule, 40 × 44, with an unread count badge.
class _CapsuleButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final int count;
  final VoidCallback onTap;
  const _CapsuleButton({required this.icon, required this.tooltip, required this.onTap, this.count = 0});

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: count > 0 ? '$tooltip, $count unread' : tooltip,
      child: InkResponse(
        onTap: onTap,
        radius: 22,
        child: SizedBox(
          width: 40,
          height: 44,
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.center,
            children: [
              Icon(icon, size: 21, color: MColors.ink),
              if (count > 0)
                Positioned(
                  top: 6,
                  right: 2,
                  child: Container(
                    constraints: const BoxConstraints(minWidth: 17),
                    height: 17,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: MColors.badge,
                      borderRadius: MShape.r(99),
                      border: Border.all(color: Colors.white, width: 1.5),
                    ),
                    child: Text(count > 9 ? '9+' : '$count',
                        style: MText.pill(color: Colors.white, weight: FontWeight.w600).copyWith(fontSize: 10, height: 1)),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
