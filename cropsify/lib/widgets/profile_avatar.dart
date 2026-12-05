import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../manager_theme.dart';
import '../state/app_state.dart';
import 'common.dart' show styleFor;

/// The signed-in user's picture, or their initials when they have not set one.
/// Used by the shell headers, the profile and its editor.
///
/// The same for every role: a filled dark green circle with a light green
/// rim and white initials (Urdu initials in the Nastaliq face).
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
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: MColors.forest,
        border: Border.all(color: MColors.leafWash, width: 2),
        boxShadow: const [BoxShadow(color: Color(0x331E6B3F), blurRadius: 8, offset: Offset(0, 3))],
      ),
      child: photo == null
          ? Center(
              child: Text(app.initials,
                  style: styleFor(app.initials, MText.figure(size: initialsSize, color: Colors.white),
                      minUrdu: initialsSize, height: 1.4)))
          : Padding(
              padding: const EdgeInsets.all(2),
              child: ClipOval(child: Image.memory(photo, fit: BoxFit.cover, width: size, height: size)),
            ),
    );
  }
}
