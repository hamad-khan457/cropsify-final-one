import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';

/// Another person's picture in a brass ring — a manager in the hiring list,
/// on their profile — or their initials while it loads or when they have none.
/// The signed-in user's own picture is [ProfileAvatar].
class UserAvatar extends StatefulWidget {
  final String? photoId;
  final String initials;
  final double size;
  final double initialsSize;
  const UserAvatar({
    super.key,
    required this.photoId,
    required this.initials,
    required this.size,
    required this.initialsSize,
  });

  @override
  State<UserAvatar> createState() => _UserAvatarState();
}

class _UserAvatarState extends State<UserAvatar> {
  Future<Uint8List?>? _photo;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  @override
  void didUpdateWidget(UserAvatar old) {
    super.didUpdateWidget(old);
    if (old.photoId != widget.photoId) _fetch();
  }

  void _fetch() {
    final id = widget.photoId;
    _photo = id == null ? null : context.read<AppState>().userPhoto(id);
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: widget.size,
      height: widget.size,
      // A leaf-green disc with dark green initials until the photo loads.
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: MColors.leafWash,
        border: Border.all(color: MColors.forest.withOpacity(.35), width: 1.5),
      ),
      child: FutureBuilder<Uint8List?>(
        future: _photo,
        builder: (context, snap) {
          final photo = snap.data;
          if (photo == null) {
            return Center(
                child: Text(widget.initials,
                    style: MText.body(color: MColors.forest, weight: FontWeight.w700).copyWith(fontSize: widget.initialsSize)));
          }
          return Padding(
            padding: const EdgeInsets.all(2),
            child: ClipOval(
              child: Image.memory(photo, fit: BoxFit.cover, width: widget.size, height: widget.size),
            ),
          );
        },
      ),
    );
  }
}
