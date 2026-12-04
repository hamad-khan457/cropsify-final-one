import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import '../data/api/app_exception.dart';
import '../l10n/l10n.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
// AppText.urdu: workers edit their profile in Urdu, which Lexend cannot draw.
import '../theme.dart' show AppText;
import '../widgets/common.dart' show showToast, styleFor;
import '../widgets/manager_ui.dart';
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
      showDragHandle: true,
      builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              child: Text(l.profileProfilePicture, style: MText.cardTitle()),
            ),
            _sheetRow(ctx, Icons.photo_camera_outlined, l.profileTakePhoto, 'camera'),
            _sheetRow(ctx, Icons.photo_library_outlined, l.profileChooseFromGallery, 'gallery'),
            if (hasPhoto)
              _sheetRow(ctx, Icons.delete_outline, l.profileRemovePicture, 'remove',
                  color: MColors.clay),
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

  Widget _sheetRow(BuildContext ctx, IconData icon, String label, String value, {Color color = MColors.ink}) =>
      MMenuRow(
        icon: icon,
        label: Text(label,
            style: styleFor(label, MText.body(color: color, weight: FontWeight.w500))),
        trailing: const SizedBox.shrink(),
        onTap: () => Navigator.of(ctx).pop(value),
      );

  // ---- Account rows ----

  /// The sign-in row last tapped, kept highlighted.
  String? _selected;

  Widget _accountRow(String key, IconData icon, String label, String value, VoidCallback onTap) => MMenuRow(
        icon: icon,
        label: Text(label, style: styleFor(label, MText.body(weight: FontWeight.w500))),
        value: value,
        valueStyle: styleFor(value, MText.secondary()),
        selected: _selected == key,
        onTap: () {
          setState(() => _selected = key);
          onTap();
        },
      );

  /// A labelled rounded text box, with the label in Urdu's font when needed.
  Widget _field(String label, String hint, TextEditingController c, String? error, bool ur,
      {TextInputType? keyboard, String? help}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: ur ? AppText.urdu(size: 13, color: MColors.body, height: 1.7) : MText.label(color: MColors.body)),
        const SizedBox(height: 6),
        TextField(
          controller: c,
          keyboardType: keyboard,
          style: MText.body(),
          onChanged: (_) => setState(() => _errors = const {}),
          decoration: InputDecoration(hintText: hint, errorText: error, errorMaxLines: 3),
        ),
        if (help != null) ...[
          const SizedBox(height: 6),
          Text(help,
              style: ur
                  ? AppText.urdu(size: 12, color: MColors.muted, height: 1.9)
                  : MText.pill(color: MColors.muted, weight: FontWeight.w400)),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final ur = app.workerUrdu;
    return MPage(
      title: l.menuEditProfile,
      bottom: MPrimaryButton(
        label: _saving ? l.profileSaving : l.profileSaveChanges,
        loading: _saving,
        onTap: _saving || !_changed ? null : _save,
      ),
      children: [
        MCard(
          onTap: _photoBusy ? null : _choosePhoto,
          child: Column(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  const ProfileAvatar(size: 96, initialsSize: 32),
                  if (_photoBusy)
                    Positioned.fill(
                      child: Container(
                        decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.white.withOpacity(.7)),
                        child: const Center(
                          child: SizedBox(
                              width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: MColors.forest)),
                        ),
                      ),
                    ),
                  Positioned(
                    right: -2,
                    bottom: -2,
                    child: Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: MColors.forest,
                        border: Border.all(color: Colors.white, width: 2.5),
                      ),
                      child: const Icon(Icons.photo_camera_outlined, size: 16, color: Colors.white),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                  app.user?.photoId == null ? l.profileAddPicture : l.profileChangePicture,
                  style: ur
                      ? AppText.urdu(size: 13, color: MColors.forest, height: 1.6)
                      : MText.secondary(color: MColors.forest, weight: FontWeight.w600)),
            ],
          ),
        ),
        MCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _field(l.profileFullName, l.profileYourName, _name, _errors['fullName'], ur),
              const SizedBox(height: 16),
              _field(l.profileQualification, l.profileEGBscHons, _qualification, _errors['qualification'], ur,
                  help: l.profileEducationFarmingExperienceOptional),
              if (_hasArea) ...[
                const SizedBox(height: 16),
                _field(l.profileArea, l.profileEGShujabadMultan, _area, _errors['location'], ur,
                    help: app.role == 'worker'
                        ? l.profileWhereLookWorkTown
                        : 'Where you work — town and district. Landowners see it, and workers near it are suggested to you.'),
                const SizedBox(height: 16),
                _field(l.profileExperienceYears, l.profileEG5, _years, _errors['yearsExperience'], ur,
                    keyboard: TextInputType.number,
                    help: app.role == 'worker'
                        ? l.profileHowManyYearsHave
                        : 'How many years you have managed farms. Shown to landowners choosing a manager.'),
              ],
            ],
          ),
        ),
        MMenuGroup(
          title: l.profileSignInDetails,
          rows: [
            _accountRow(
              'email',
              Icons.mail_outline,
              l.profileEmail,
              app.user?.email ?? '',
              () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const UpdateEmailScreen())),
            ),
            _accountRow(
              'password',
              Icons.lock_outline,
              l.profilePassword,
              l.profileChange,
              () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ChangePasswordScreen())),
            ),
          ],
        ),
      ],
    );
  }
}
