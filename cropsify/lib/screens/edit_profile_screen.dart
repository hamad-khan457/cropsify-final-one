import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import '../data/api/app_exception.dart';
import '../l10n/l10n.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/profile_avatar.dart';
import 'change_password_screen.dart';
import 'update_email_screen.dart';

/// Opened by tapping the name on the profile: the picture, name and
/// qualification are edited here — and, for managers and workers, the area
/// they work in, which is how managers find workers near them, and the email and password each have their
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
  late final TextEditingController _area;
  late final TextEditingController _years;
  Map<String, String> _errors = const {};
  bool _saving = false;
  bool _photoBusy = false;

  @override
  void initState() {
    super.initState();
    final user = context.read<AppState>().user;
    _name = TextEditingController(text: user?.fullName ?? '');
    _qualification = TextEditingController(text: user?.qualification ?? '');
    final app = context.read<AppState>();
    _area = TextEditingController(text: app.myArea ?? '');
    _years = TextEditingController(text: app.myYearsExperience?.toString() ?? '');
    if (_hasArea) _loadWorkDetails();
  }

  /// Only managers and workers have an area and experience; they are what a
  /// landowner or manager weighs when hiring. A landowner's farms say where they are.
  bool get _hasArea => const ['manager', 'worker'].contains(context.read<AppState>().role);

  Future<void> _loadWorkDetails() async {
    final app = context.read<AppState>();
    try {
      await app.loadMyWorkDetails();
    } on AppException {
      return; // offline: the fields stay as they were
    }
    if (!mounted) return;
    // Not over something already typed.
    setState(() {
      if (_area.text.isEmpty) _area.text = app.myArea ?? '';
      if (_years.text.isEmpty) _years.text = app.myYearsExperience?.toString() ?? '';
    });
  }

  bool get _areaChanged => _hasArea && _area.text.trim() != (context.read<AppState>().myArea ?? '');

  /// The typed years, or null when the box is empty or not a whole number.
  int? get _typedYears => int.tryParse(_years.text.trim());

  /// An emptied box is not a change: the server keeps the last figure.
  bool get _yearsChanged =>
      _hasArea && _typedYears != null && _typedYears != context.read<AppState>().myYearsExperience;

  @override
  void dispose() {
    _name.dispose();
    _qualification.dispose();
    _area.dispose();
    _years.dispose();
    super.dispose();
  }

  bool get _detailsChanged {
    final user = context.read<AppState>().user;
    return _name.text.trim() != (user?.fullName ?? '') ||
        _qualification.text.trim() != (user?.qualification ?? '');
  }

  bool get _changed => _detailsChanged || _areaChanged || _yearsChanged;

  /// English, or Urdu for a worker who chose it (see [AppState.workerUrdu]).
  AppLocalizations get l => AppLocalizations.of(context);

  Future<void> _save() async {
    final name = _name.text.trim();
    final errors = <String, String>{
      if (name.length < 2) 'fullName': l.profileEnterNameAtLeast,
      if (_qualification.text.trim().length > 120) 'qualification': l.profileKeepUnder120Characters,
      if (_area.text.trim().length > 200) 'location': l.profileKeepUnder200Characters,
      if (_years.text.trim().isNotEmpty && (_typedYears == null || _typedYears! < 0 || _typedYears! > 80))
        'yearsExperience': l.profileEnterWholeYears0,
    };
    setState(() => _errors = errors);
    if (errors.isNotEmpty) return;

    setState(() => _saving = true);
    try {
      final app = context.read<AppState>();
      if (_detailsChanged) await app.updateProfile(fullName: name, qualification: _qualification.text);
      if (_areaChanged || _yearsChanged) {
        await app.updateMyWorkDetails(
          area: _areaChanged ? _area.text.trim() : null,
          yearsExperience: _yearsChanged ? _typedYears : null,
        );
      }
      if (!mounted) return;
      showToast(context, l.profileProfileSaved);
      Navigator.of(context).pop();
    } on AppException catch (e) {
      if (!mounted) return;
      final fields = {
        for (final f in ['fullName', 'qualification', 'location', 'yearsExperience'])
          if (e.errorFor(f) != null) f: e.errorFor(f)!,
      };
      setState(() => _errors = fields);
      if (fields.isEmpty) showToast(context, e.isNetwork ? l.profileNoConnectionNothingWas : e.message);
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
            Kicker(l.profileProfilePicture, size: 9, track: .2),
            const SizedBox(height: 8),
            _sheetRow(ctx, Icons.photo_camera_outlined, l.profileTakePhoto, 'camera'),
            _sheetRow(ctx, Icons.photo_library_outlined, l.profileChooseFromGallery, 'gallery'),
            if (hasPhoto)
              _sheetRow(ctx, Icons.delete_outline, l.profileRemovePicture, 'remove',
                  color: AppColors.clay),
          ],
        ),
      ),
    ),
    );
    if (choice == null || !mounted) return;
    if (choice == 'remove') return _runPhoto(() => context.read<AppState>().removeProfilePhoto(), l.profilePictureRemoved);

    final source = choice == 'camera' ? ImageSource.camera : ImageSource.gallery;
    XFile? file;
    try {
      file = await _picker.pickImage(source: source, maxWidth: 800, maxHeight: 800, imageQuality: 85);
    } catch (_) {
      if (mounted) {
        showToast(
            context,
            choice == 'camera'
                ? l.profileCouldNotOpenCamera
                : l.profileCouldNotOpenGallery);
      }
      return;
    }
    if (file == null || !mounted) return;
    final path = file.path;
    await _runPhoto(() => context.read<AppState>().setProfilePhoto(path), l.profilePictureUpdated);
  }

  Future<void> _runPhoto(Future<void> Function() action, String done) async {
    setState(() => _photoBusy = true);
    try {
      await action();
      if (mounted) showToast(context, done);
    } on AppException catch (e) {
      if (mounted) {
        showToast(context, e.isNetwork ? l.profileNoConnectionPictureWas : (e.errorFor('file') ?? e.message));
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
            Text(label, style: styleFor(label, AppText.sans(size: 13.5, color: color, weight: FontWeight.w600))),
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
              Text(label, style: styleFor(label, AppText.sans(size: 13, weight: FontWeight.w600))),
              const SizedBox(width: 12),
              Expanded(
                child: Text(value,
                    textAlign: TextAlign.end,
                    overflow: TextOverflow.ellipsis,
                    style: styleFor(value, AppText.sans(size: 11.5, color: AppColors.faint, weight: FontWeight.w400))),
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
    final ur = app.workerUrdu;
    // Help lines under the fields: Nastaliq for Urdu, the usual sans otherwise.
    TextStyle note() => ur
        ? AppText.urdu(size: 12, color: AppColors.muted, height: 1.9)
        : AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400, height: 1.5);
    return Scaffold(
    backgroundColor: AppColors.paper,
    body: SafeArea(
      child: Column(
        children: [
          SubScreenHeader(title: l.menuEditProfile, onBack: () => Navigator.of(context).maybePop()),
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
                    child: Text(
                        app.user?.photoId == null
                            ? l.profileAddPicture
                            : l.profileChangePicture,
                        style: ur
                            ? AppText.urdu(size: 13, color: AppColors.forest, height: 1.6)
                            : AppText.sans(size: 12, color: AppColors.forest, weight: FontWeight.w600)),
                  ),
                ),
                const SizedBox(height: 18),
                UnderlineField(
                  label: l.profileFullName,
                  hint: l.profileYourName,
                  controller: _name,
                  error: _errors['fullName'],
                  onChanged: (_) => setState(() => _errors = const {}),
                ),
                const SizedBox(height: 24),
                UnderlineField(
                  label: l.profileQualification,
                  hint: l.profileEGBscHons,
                  controller: _qualification,
                  error: _errors['qualification'],
                  onChanged: (_) => setState(() => _errors = const {}),
                ),
                const SizedBox(height: 7),
                Text(l.profileEducationFarmingExperienceOptional,
                    style: note()),
                if (_hasArea) ...[
                  const SizedBox(height: 24),
                  UnderlineField(
                    label: l.profileArea,
                    hint: l.profileEGShujabadMultan,
                    controller: _area,
                    error: _errors['location'],
                    onChanged: (_) => setState(() => _errors = const {}),
                  ),
                  const SizedBox(height: 7),
                  Text(
                      app.role == 'worker'
                          ? l.profileWhereLookWorkTown
                          : 'Where you work — town and district. Landowners see it, and workers near it are suggested to you.',
                      style: note()),
                  const SizedBox(height: 24),
                  UnderlineField(
                    label: l.profileExperienceYears,
                    hint: l.profileEG5,
                    controller: _years,
                    keyboardType: TextInputType.number,
                    error: _errors['yearsExperience'],
                    onChanged: (_) => setState(() => _errors = const {}),
                  ),
                  const SizedBox(height: 7),
                  Text(
                      app.role == 'worker'
                          ? l.profileHowManyYearsHave
                          : 'How many years you have managed farms. Shown to landowners choosing a manager.',
                      style: note()),
                ],
                const SizedBox(height: 26),
                PrimaryButton(
                  label: _saving ? l.profileSaving : l.profileSaveChanges,
                  loading: _saving,
                  onTap: _saving || !_changed ? null : _save,
                ),
                const SizedBox(height: 34),
                Kicker(l.profileSignInDetails, size: 9, track: .2),
                const SizedBox(height: 6),
                _accountRow(
                  Icons.mail_outline,
                  l.profileEmail,
                  app.user?.email ?? '',
                  () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const UpdateEmailScreen())),
                ),
                _accountRow(
                  Icons.lock_outline,
                  l.profilePassword,
                  l.profileChange,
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
