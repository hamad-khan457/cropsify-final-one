import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../data/api/app_exception.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import '../widgets/manager_ui.dart';
import '../widgets/auth_ui.dart';
import 'register_screen.dart';
import 'forgot_screen.dart';
import 'otp_screen.dart';
import 'app_shell.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _phone = TextEditingController();
  final _pass = TextEditingController();
  String? _err;
  bool _loading = false;
  bool _remember = true;

  /// Driven by the backend's ACCOUNT_LOCKED code, not by counting locally —
  /// the lock lives server-side and survives a reinstall.
  bool _locked = false;
  int? _lockMinutes;

  /// Set when the backend answers ACCOUNT_NOT_FOUND: nobody has signed up with
  /// this email or phone, so the fix is "Create account", not another password.
  String? _noAccount;

  void _clearErrors() => setState(() {
        _err = null;
        _noAccount = null;
      });

  void _openRegister() =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const RegisterScreen()));

  Future<void> _doLogin() async {
    if (_phone.text.trim().isEmpty || _pass.text.trim().isEmpty) {
      setState(() => _err = 'Enter both your phone or email and your password.');
      return;
    }
    setState(() {
      _err = null;
      _noAccount = null;
      _loading = true;
    });

    try {
      await context.read<AppState>().signIn(
            identifier: _phone.text,
            password: _pass.text,
          );
      if (!mounted) return;
      // AppShell reads the role that signIn just set, so this lands in the
      // right shell for whoever signed in.
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const AppShell()),
        (route) => false,
      );
    } on AppException catch (e) {
      if (!mounted) return;

      // Never verified their email — send them back to finish, rather than
      // leaving them stuck on a credentials error they cannot fix.
      if (e.needsVerification && e.email != null) {
        setState(() => _loading = false);
        Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => OtpScreen(target: e.email!)),
        );
        return;
      }

      setState(() {
        _locked = e.isLocked;
        _lockMinutes = e.lockedMinutes;
        _noAccount = e.isAccountNotFound ? e.message : null;
        _err = (e.isLocked || e.isAccountNotFound) ? null : e.message;
      });
    } catch (e) {
      // Anything not already normalised by the API layer -- surfacing it beats
      // a button that appears to do nothing.
      if (mounted) setState(() => _err = 'Unexpected error: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    _phone.dispose();
    _pass.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: MColors.page,
      body: ListView(
        padding: EdgeInsets.zero,
        children: [
          const AuthHero(
            icon: Icons.lock_open_rounded,
            title: 'Welcome back',
            subtitle: 'Sign in to oversee your estate remotely.',
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(20, 30, 20, 24 + MediaQuery.paddingOf(context).bottom),
            child: AutofillGroup(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_locked) ...[
                    MBanner(
                      'Account locked. Too many failed attempts — try again in ${_lockMinutes ?? 15} minutes '
                      'or reset your password.',
                      kind: MBannerKind.error,
                      icon: Icons.lock_clock_outlined,
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (_noAccount != null) ...[
                    MBanner(
                      _noAccount!,
                      kind: MBannerKind.warning,
                      icon: Icons.person_search_outlined,
                      actionLabel: 'Create account',
                      onAction: _openRegister,
                    ),
                    const SizedBox(height: 16),
                  ],
                  AuthField(
                    controller: _phone,
                    label: 'Phone or email',
                    hint: '03xx-xxxxxxx or you@email.com',
                    icon: Icons.alternate_email_rounded,
                    keyboardType: TextInputType.emailAddress,
                    textInputAction: TextInputAction.next,
                    autofillHints: const [AutofillHints.email, AutofillHints.telephoneNumber],
                    onChanged: (_) => _clearErrors(),
                  ),
                  const SizedBox(height: 14),
                  AuthField(
                    controller: _pass,
                    label: 'Password',
                    icon: Icons.lock_outline_rounded,
                    password: true,
                    textInputAction: TextInputAction.done,
                    autofillHints: const [AutofillHints.password],
                    onChanged: (_) => _clearErrors(),
                    onSubmitted: (_) => _loading ? null : _doLogin(),
                  ),
                  if (_err != null) ...[
                    const SizedBox(height: 12),
                    MBanner(_err!, kind: MBannerKind.error),
                  ],
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: InkWell(
                          borderRadius: MShape.r(10),
                          onTap: () => setState(() => _remember = !_remember),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Row(
                              children: [
                                AnimatedContainer(
                                  duration: const Duration(milliseconds: 150),
                                  width: 22,
                                  height: 22,
                                  decoration: BoxDecoration(
                                    borderRadius: MShape.r(6),
                                    border: Border.all(color: _remember ? MColors.forest : MColors.line, width: 1.6),
                                    color: _remember ? MColors.forest : MColors.card,
                                  ),
                                  child: _remember ? const Icon(Icons.check_rounded, size: 16, color: Colors.white) : null,
                                ),
                                const SizedBox(width: 10),
                                Flexible(
                                  child: Text('Keep me signed in',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: MText.secondary(color: MColors.body, weight: FontWeight.w500)),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      Flexible(
                        child: TextButton(
                          onPressed: () =>
                              Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ForgotScreen())),
                          child: Text('Forgot password?',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: MText.secondary(color: MColors.forest, weight: FontWeight.w700)),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  MPrimaryButton(
                    label: _loading ? 'Signing in' : 'Sign in',
                    icon: Icons.login_rounded,
                    loading: _loading,
                    onTap: _loading ? null : _doLogin,
                  ),
                  const SizedBox(height: 26),
                  const AuthDivider('New to Cropsify?'),
                  const SizedBox(height: 16),
                  MSecondaryButton(
                    label: 'Create account',
                    icon: Icons.person_add_alt_1_rounded,
                    color: MColors.forest,
                    onTap: _openRegister,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
