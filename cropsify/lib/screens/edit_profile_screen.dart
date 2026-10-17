import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import '../data/api/app_exception.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/profile_avatar.dart';
import 'change_password_screen.dart';
import 'update_email_screen.dart';

/// Opened by tapping the name on the profile: the picture, name and
/// qualification are edited here, and the email and password each have their
/// own screen because both need the current password (and the email a code).
class EditProfileScreen extends StatefulWidget {
  const EditProfileScreen({super.key});

  @override
  State<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends State<EditProfileScreen> {
  final _picker = ImagePicker();
  late final TextEditingController _name;
  late final TextEditingController _qualification;
  Map<String, String> _errors = const {};
  bool _saving = false;
  bool _photoBusy = false;

  @override
  void initState() {
    super.initState();
    final user = context.read<AppState>().user;
    _name = TextEditingController(text: user?.fullName ?? '');
    _qualification = TextEditingController(text: user?.qualification ?? '');
  }

  @override
  void dispose() {
    _name.dispose();
    _qualification.dispose();
    super.dispose();
  }

  bool get _changed {
    final user = context.read<AppState>().user;
    return _name.text.trim() != (user?.fullName ?? '') ||
        _qualification.text.trim() != (user?.qualification ?? '');
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    final errors = <String, String>{
      if (name.length < 2) 'fullName': 'Enter your name (at least 2 letters)',
      if (_qualification.text.trim().length > 120) 'qualification': 'Keep it under 120 characters',
    };
    setState(() => _errors = errors);
    if (errors.isNotEmpty) return;

    setState(() => _saving = true);
    try {
      await context.read<AppState>().updateProfile(fullName: name, qualification: _qualification.text);
      if (!mounted) return;
      showToast(context, 'Profile saved');
      Navigator.of(context).pop();
    } on AppException catch (e) {
      if (!mounted) return;
      final fields = {
        for (final f in ['fullName', 'qualification'])
          if (e.errorFor(f) != null) f: e.errorFor(f)!,
      };
      setState(() => _errors = fields);
      if (fields.isEmpty) showToast(context, e.isNetwork ? 'No connection — nothing was saved' : e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  // ---- Picture ----

  Future<void> _choosePhoto() async {
    final hasPhoto = context.read<AppState>().user?.photoId != null;
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.paper,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(6))),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 18, 22, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Kicker('Profile picture', size: 9, track: .2),
              const SizedBox(height: 8),
              _sheetRow(ctx, Icons.photo_camera_outlined, 'Take a photo', 'camera'),
              _sheetRow(ctx, Icons.photo_library_outlined, 'Choose from gallery', 'gallery'),
              if (hasPhoto) _sheetRow(ctx, Icons.delete_outline, 'Remove picture', 'remove', color: AppColors.clay),
            ],
          ),
        ),
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == 'remove') return _runPhoto(() => context.read<AppState>().removeProfilePhoto(), 'Picture removed');

    final source = choice == 'camera' ? ImageSource.camera : ImageSource.gallery;
    XFile? file;
    try {
      file = await _picker.pickImage(source: source, maxWidth: 800, maxHeight: 800, imageQuality: 85);
    } catch (_) {
      if (mounted) showToast(context, 'Could not open the ${choice == 'camera' ? 'camera' : 'gallery'}');
      return;
    }
    if (file == null || !mounted) return;
    final path = file.path;
    await _runPhoto(() => context.read<AppState>().setProfilePhoto(path), 'Picture updated');
  }

  Future<void> _runPhoto(Future<void> Function() action, String done) async {
    setState(() => _photoBusy = true);
    try {
      await action();
      if (mounted) showToast(context, done);
    } on AppException catch (e) {
      if (mounted) {
        showToast(context, e.isNetwork ? 'No connection — the picture was not changed' : (e.errorFor('file') ?? e.message));
      }
    } finally {
      if (mounted) setState(() => _photoBusy = false);
    }
  }

  Widget _sheetRow(BuildContext ctx, IconData icon, String label, String value, {Color color = AppColors.ink}) =>
      InkWell(
        onTap: () => Navigator.of(ctx).pop(value),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 2),
          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
          child: Row(children: [
            Icon(icon, size: 18, color: color == AppColors.ink ? AppColors.moss : color),
            const SizedBox(width: 15),
            Text(label, style: AppText.sans(size: 13.5, color: color, weight: FontWeight.w600)),
          ]),
        ),
      );

  // ---- Account rows ----

  Widget _accountRow(IconData icon, String label, String value, VoidCallback onTap) => InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 17, horizontal: 2),
          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
          child: Row(
            children: [
              Icon(icon, size: 17, color: AppColors.moss),
              const SizedBox(width: 15),
              Text(label, style: AppText.sans(size: 13, weight: FontWeight.w600)),
              const SizedBox(width: 12),
              Expanded(
                child: Text(value,
                    textAlign: TextAlign.end,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.sans(size: 11.5, color: AppColors.faint, weight: FontWeight.w400)),
              ),
              const SizedBox(width: 15),
              const Icon(Icons.chevron_right, size: 13, color: Color(0xFFC3CBC4)),
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            SubScreenHeader(title: 'Edit profile', onBack: () => Navigator.of(context).maybePop()),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 10, 22, 30),
                children: [
                  Center(
                    child: GestureDetector(
                      onTap: _photoBusy ? null : _choosePhoto,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          const ProfileAvatar(size: 96, initialsSize: 32),
                          if (_photoBusy)
                            Positioned.fill(
                              child: Container(
                                decoration: BoxDecoration(shape: BoxShape.circle, color: AppColors.paper.withOpacity(.7)),
                                child: const Center(
                                  child: SizedBox(
                                      width: 22,
                                      height: 22,
                                      child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.forest)),
                                ),
                              ),
                            ),
                          Positioned(
                            right: -2,
                            bottom: -2,
                            child: Container(
                              width: 32,
                              height: 32,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: AppColors.forest,
                                border: Border.all(color: AppColors.paper, width: 2),
                              ),
                              child: const Icon(Icons.photo_camera_outlined, size: 15, color: AppColors.cream),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Center(
                    child: TextButton(
                      onPressed: _photoBusy ? null : _choosePhoto,
                      child: Text(app.user?.photoId == null ? 'Add a picture' : 'Change picture',
                          style: AppText.sans(size: 12, color: AppColors.forest, weight: FontWeight.w600)),
                    ),
                  ),
                  const SizedBox(height: 18),
                  UnderlineField(
                    label: 'Full name',
                    hint: 'Your name',
                    controller: _name,
                    error: _errors['fullName'],
                    onChanged: (_) => setState(() => _errors = const {}),
                  ),
                  const SizedBox(height: 24),
                  UnderlineField(
                    label: 'Qualification',
                    hint: 'e.g. BSc (Hons) Agriculture',
                    controller: _qualification,
                    error: _errors['qualification'],
                    onChanged: (_) => setState(() => _errors = const {}),
                  ),
                  const SizedBox(height: 7),
                  Text('Your education or farming experience. Optional.',
                      style: AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400)),
                  const SizedBox(height: 26),
                  PrimaryButton(
                    label: _saving ? 'Saving' : 'Save changes',
                    loading: _saving,
                    onTap: _saving || !_changed ? null : _save,
                  ),
                  const SizedBox(height: 34),
                  const Kicker('Sign-in details', size: 9, track: .2),
                  const SizedBox(height: 6),
                  _accountRow(
                    Icons.mail_outline,
                    'Email',
                    app.user?.email ?? '',
                    () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const UpdateEmailScreen())),
                  ),
                  _accountRow(
                    Icons.lock_outline,
                    'Password',
                    'Change',
                    () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ChangePasswordScreen())),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
