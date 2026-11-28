import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../state/app_state.dart';
import '../theme.dart';

/// The signed-in user's picture in a brass ring, or their initials when they
/// have not set one. Used by the shell headers, the profile and its editor.
class ProfileAvatar extends StatelessWidget {
  final double size;
  final double initialsSize;
  const ProfileAvatar({super.key, required this.size, required this.initialsSize});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final photo = app.profilePhoto;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: AppColors.brass)),
      child: photo == null
          ? Center(child: Text(app.initials, style: AppText.serif(size: initialsSize)))
          : Padding(
              padding: const EdgeInsets.all(2),
              child: ClipOval(child: Image.memory(photo, fit: BoxFit.cover, width: size, height: size)),
            ),
    );
  }
}
