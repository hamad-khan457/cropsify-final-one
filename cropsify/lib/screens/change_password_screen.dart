import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../data/api/app_exception.dart';
import '../l10n/l10n.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../validators.dart';
import '../widgets/common.dart';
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
    final ur = context.watch<AppState>().workerUrdu;
    TextStyle note() => ur
        ? AppText.urdu(size: 12, color: AppColors.muted, height: 1.9)
        : AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400, height: 1.5);
    return Scaffold(
    backgroundColor: AppColors.paper,
    body: SafeArea(
      child: Column(
        children: [
          SubScreenHeader(title: l.passwordChangePassword, onBack: () => Navigator.of(context).maybePop()),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(22, 18, 22, 30),
              children: [
                if (_justReset) ...[
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(color: const Color(0xFFEFEADF), borderRadius: context.corners.br),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.info_outline, size: 16, color: AppColors.brassDeep),
                        const SizedBox(width: 11),
                        Expanded(
                          child: Text(
                            l.passwordOnceHaveChosenNew,
                            style: note(),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 22),
                ],
                UnderlineField(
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
                            AppText.sans(
                                size: 12,
                                color: _errors['currentPassword'] != null ? AppColors.clay : AppColors.forest,
                                weight: FontWeight.w600),
                            minUrdu: 13)),
                  ),
                ),
                const SizedBox(height: 8),
                UnderlineField(
                  label: l.passwordNewPassword,
                  hint: l.passwordAtLeast8Characters,
                  controller: _new,
                  obscure: true,
                  error: _errors['newPassword'],
                  onChanged: clear,
                ),
                const SizedBox(height: 24),
                UnderlineField(
                  label: l.passwordConfirmNewPassword,
                  hint: l.passwordTypeAgain,
                  controller: _confirm,
                  obscure: true,
                  error: _errors['confirm'],
                  onChanged: clear,
                ),
                const SizedBox(height: 12),
                Text(
                    l.passwordUse8MoreCharacters,
                    style: note()),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 12, 22, 30),
            child: PrimaryButton(
              label: _saving ? l.profileSaving : l.passwordChangePassword,
              loading: _saving,
              onTap: _saving ? null : _submit,
            ),
          ),
        ],
      ),
    ),
  );
  }
}
