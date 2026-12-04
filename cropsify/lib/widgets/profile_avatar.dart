import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../manager_theme.dart';
import '../state/app_state.dart';
import '../theme.dart';

/// The signed-in user's picture, or their initials when they have not set one.
/// Used by the shell headers, the profile and its editor.
///
/// A manager's is a filled dark green circle with white initials (the manager
/// look); landowners and workers keep the brass ring.
class ProfileAvatar extends StatelessWidget {
  final double size;
  final double initialsSize;
  const ProfileAvatar({super.key, required this.size, required this.initialsSize});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final photo = app.profilePhoto;
    final manager = app.role == 'manager';
    return Container(
      width: size,
      height: size,
      decoration: manager
          ? BoxDecoration(
              shape: BoxShape.circle,
              color: MColors.forest,
              border: Border.all(color: MColors.leafWash, width: 2),
              boxShadow: const [BoxShadow(color: Color(0x331E6B3F), blurRadius: 8, offset: Offset(0, 3))],
            )
          : BoxDecoration(shape: BoxShape.circle, border: Border.all(color: AppColors.brass)),
      child: photo == null
          ? Center(
              child: Text(app.initials,
                  style: manager
                      ? MText.figure(size: initialsSize, color: Colors.white)
                      : AppText.serif(size: initialsSize)))
          : Padding(
              padding: const EdgeInsets.all(2),
              child: ClipOval(child: Image.memory(photo, fit: BoxFit.cover, width: size, height: size)),
            ),
    );
  }
}
