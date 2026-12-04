import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../data/api/app_exception.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/marks.dart';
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
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: ListView(
          padding: EdgeInsets.zero,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(34, 24, 34, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const CropsifyMark.compact(),
                  const SizedBox(height: 30),
                  Text('Welcome back', style: AppText.serif(size: 38, height: 1.1)),
                  const SizedBox(height: 10),
                  Text('Sign in to oversee your estate remotely.',
                      style: AppText.sans(size: 13.5, color: AppColors.body, weight: FontWeight.w400, height: 1.6)),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(34),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_locked) ...[
                    Container(
                      padding: const EdgeInsets.all(14),
                      margin: const EdgeInsets.only(bottom: 20),
                      decoration: BoxDecoration(
                        color: AppColors.clayWash,
                        border: Border.all(color: const Color(0xFFE4CFC8)),
                        borderRadius: context.corners.br,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('ACCOUNT LOCKED', style: AppText.kicker(color: AppColors.clay, size: 9.5, letterSpacing: .2)),
                          const SizedBox(height: 6),
                          Text(
                              'Too many failed attempts. Try again in ${_lockMinutes ?? 15} minutes or reset your password.',
                              style: AppText.sans(size: 12.5, color: const Color(0xFF7A4A40), weight: FontWeight.w400, height: 1.5)),
                        ],
                      ),
                    ),
                  ],
                  if (_noAccount != null) ...[
                    Container(
                      padding: const EdgeInsets.all(14),
                      margin: const EdgeInsets.only(bottom: 20),
                      decoration: BoxDecoration(
                        color: AppColors.brassWash,
                        border: Border.all(color: const Color(0xFFDCCBA3)),
                        borderRadius: context.corners.br,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('NO ACCOUNT FOUND', style: AppText.kicker(color: AppColors.brassDeep, size: 9.5, letterSpacing: .2)),
                          const SizedBox(height: 6),
                          Text(_noAccount!,
                              style: AppText.sans(size: 12.5, color: AppColors.ink, weight: FontWeight.w400, height: 1.5)),
                          const SizedBox(height: 4),
                          TextButton(
                            onPressed: _openRegister,
                            style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(0, 32)),
                            child: Text('Create account →',
                                style: AppText.sans(size: 12.5, color: AppColors.brassDeep, weight: FontWeight.w600)),
                          ),
                        ],
                      ),
                    ),
                  ],
                  UnderlineField(label: 'Phone or email', hint: '03xx-xxxxxxx', controller: _phone, onChanged: (_) => _clearErrors()),
                  const SizedBox(height: 26),
                  UnderlineField(label: 'Password', hint: '••••••••', controller: _pass, obscure: true, onChanged: (_) => _clearErrors()),
                  if (_err != null) ...[
                    const SizedBox(height: 12),
                    Text(_err!, style: AppText.sans(size: 12, color: AppColors.clay, weight: FontWeight.w500)),
                  ],
                  const SizedBox(height: 24),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: InkWell(
                          onTap: () => setState(() => _remember = !_remember),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 16,
                                height: 16,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(context.corners.small / 2),
                                  border: Border.all(color: _remember ? AppColors.forest : AppColors.hair),
                                  color: _remember ? AppColors.forest : Colors.transparent,
                                ),
                                child: _remember ? const Icon(Icons.check, size: 10, color: AppColors.cream) : null,
                              ),
                              const SizedBox(width: 10),
                              Flexible(
                                child: Text('Keep me signed in',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppText.sans(size: 12.5, color: AppColors.body, weight: FontWeight.w400)),
                              ),
                            ],
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ForgotScreen())),
                        style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(0, 32)),
                        child: Text('Forgot password', style: AppText.sans(size: 12.5, color: AppColors.brass, weight: FontWeight.w600)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 30),
                  PrimaryButton(label: _loading ? 'Signing in' : 'Sign in', onTap: _loading ? null : _doLogin, loading: _loading),
                  const SizedBox(height: 30),
                  Row(
                    children: [
                      const Expanded(child: ThinDivider(color: AppColors.line2)),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        child: Text('New here', style: AppText.kicker(size: 9.5, letterSpacing: .2)),
                      ),
                      const Expanded(child: ThinDivider(color: AppColors.line2)),
                    ],
                  ),
                  const SizedBox(height: 18),
                  OutlineActionButton(
                    label: 'Create account',
                    height: 54,
                    borderColor: AppColors.hair,
                    onTap: _openRegister,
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
