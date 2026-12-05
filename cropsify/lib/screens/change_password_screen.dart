import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../data/api/app_exception.dart';
import '../l10n/l10n.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import '../validators.dart';
import '../widgets/common.dart' show showToast, styleFor;
import '../widgets/manager_ui.dart';
import 'forgot_screen.dart';

/// Change the password while signed in. The current one is asked for first, so
/// a phone left unlocked cannot be used to take the account over.
class ChangePasswordScreen extends StatefulWidget {
  const ChangePasswordScreen({super.key});

  @override
  State<ChangePasswordScreen> createState() => _ChangePasswordScreenState();
}

class _ChangePasswordScreenState extends State<ChangePasswordScreen> {
  final _current = TextEditingController();
  final _new = TextEditingController();
  final _confirm = TextEditingController();
  Map<String, String> _errors = const {};
  bool _saving = false;

  /// Set after a reset from "Forgot password?": the password chosen there is
  /// now the current one, and the screen says so.
  bool _justReset = false;

  /// The sign-in screen's reset page, with the link going to this account's
  /// email. It pops `true` once the link is sent; this phone stays signed in.
  Future<void> _forgot() async {
    final email = context.read<AppState>().user?.email;
    if (email == null) return;
    final sent = await Navigator.of(context)
        .push<bool>(MaterialPageRoute(builder: (_) => ForgotScreen(signedInEmail: email)));
    if (sent == true && mounted) {
      _current.clear();
      setState(() {
        _justReset = true;
        _errors = const {};
      });
    }
  }

  @override
  void dispose() {
    _current.dispose();
    _new.dispose();
    _confirm.dispose();
    super.dispose();
  }

  /// English, or Urdu for a worker who chose it (see [AppState.workerUrdu]).
  AppLocalizations get l => AppLocalizations.of(context);

  Future<void> _submit() async {
    final errors = <String, String>{
      if (_current.text.isEmpty) 'currentPassword': l.passwordEnterCurrentPassword,
      if (Validators.password(_new.text) != null)
        // English keeps the validator's own wording, which names the rule missed.
        'newPassword': l.isUrdu ? l.passwordRule : Validators.password(_new.text)!,
      if (Validators.password(_new.text) == null && _new.text == _current.text)
        'newPassword': l.passwordChoosePasswordDifferentFrom,
      if (Validators.confirmPassword(_confirm.text, _new.text) != null)
        'confirm': l.isUrdu ? l.passwordMismatch : Validators.confirmPassword(_confirm.text, _new.text)!,
    };
    setState(() => _errors = errors);
    if (errors.isNotEmpty) return;

    setState(() => _saving = true);
    try {
      await context.read<AppState>().changePassword(currentPassword: _current.text, newPassword: _new.text);
      if (!mounted) return;
      showToast(context, l.passwordPasswordChanged);
      Navigator.of(context).pop();
    } on AppException catch (e) {
      if (!mounted) return;
      final fields = {
        for (final f in ['currentPassword', 'newPassword'])
          if (e.errorFor(f) != null) f: e.errorFor(f)!,
      };
      setState(() => _errors = fields);
      if (fields.isEmpty) showToast(context, e.isNetwork ? l.passwordNoConnectionPasswordWas : e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    void clear(String _) => setState(() => _errors = const {});
    TextStyle note([Color color = MColors.muted]) =>
        styleFor(l.passwordUse8MoreCharacters, MText.secondary(color: color), minUrdu: 13);
    return MPage(
      title: l.passwordChangePassword,
      bottom: MPrimaryButton(
        label: _saving ? l.profileSaving : l.passwordChangePassword,
        icon: Icons.lock_reset_rounded,
        loading: _saving,
        onTap: _saving ? null : _submit,
      ),
      children: [
        if (_justReset)
          MCard(
            color: MColors.leafWash,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.info_outline_rounded, size: 20, color: MColors.forest),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(l.passwordOnceHaveChosenNew,
                      style: styleFor(l.passwordOnceHaveChosenNew, MText.secondary(color: MColors.forest), minUrdu: 13)),
                ),
              ],
            ),
          ),
        MCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Align(alignment: AlignmentDirectional.centerStart, child: MIconBadge(Icons.lock_outline_rounded)),
              const SizedBox(height: 14),
              MTextField(
                label: l.passwordCurrentPassword,
                hint: '••••••••',
                controller: _current,
                obscure: true,
                error: _errors['currentPassword'],
                onChanged: clear,
              ),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton(
                  onPressed: _saving ? null : _forgot,
                  child: Text(l.passwordForgotPassword,
                      style: styleFor(
                          l.passwordForgotPassword,
                          MText.secondary(
                              color: _errors['currentPassword'] != null ? MColors.clay : MColors.forest,
                              weight: FontWeight.w600),
                          minUrdu: 13)),
                ),
              ),
              MTextField(
                label: l.passwordNewPassword,
                hint: l.passwordAtLeast8Characters,
                controller: _new,
                obscure: true,
                error: _errors['newPassword'],
                onChanged: clear,
              ),
              const SizedBox(height: 14),
              MTextField(
                label: l.passwordConfirmNewPassword,
                hint: l.passwordTypeAgain,
                controller: _confirm,
                obscure: true,
                error: _errors['confirm'],
                onChanged: clear,
              ),
              const SizedBox(height: 12),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Icon(Icons.shield_outlined, size: 18, color: MColors.forest),
                const SizedBox(width: 8),
                Expanded(child: Text(l.passwordUse8MoreCharacters, style: note())),
              ]),
            ],
          ),
        ),
      ],
    );
  }
}
