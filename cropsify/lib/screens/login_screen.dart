import 'package:flutter/material.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/marks.dart';
import 'register_screen.dart';
import 'forgot_screen.dart';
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
  // Mirrors the mock's lock-out state — shown after repeated failed attempts.
  final bool _locked = false;

  void _doLogin() {
    if (_phone.text.trim().isEmpty || _pass.text.trim().isEmpty) {
      setState(() => _err = 'Enter both your phone or email and your password.');
      return;
    }
    setState(() {
      _err = null;
      _loading = true;
    });
    Future.delayed(const Duration(milliseconds: 1000), () {
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const AppShell()),
        (route) => false,
      );
    });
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
                        borderRadius: BorderRadius.circular(3),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('ACCOUNT LOCKED', style: AppText.kicker(color: AppColors.clay, size: 9.5, letterSpacing: .2)),
                          const SizedBox(height: 6),
                          Text('Too many failed attempts. Try again in 15 minutes or reset your password.',
                              style: AppText.sans(size: 12.5, color: const Color(0xFF7A4A40), weight: FontWeight.w400, height: 1.5)),
                        ],
                      ),
                    ),
                  ],
                  UnderlineField(label: 'Phone or email', hint: '03xx-xxxxxxx', controller: _phone, onChanged: (_) => setState(() => _err = null)),
                  const SizedBox(height: 26),
                  UnderlineField(label: 'Password', hint: '••••••••', controller: _pass, obscure: true, onChanged: (_) => setState(() => _err = null)),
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
                    onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const RegisterScreen())),
                  ),
                  const SizedBox(height: 24),
                  Center(
                    child: Text(
                      'Demo — sign in with any details to enter as landowner',
                      textAlign: TextAlign.center,
                      style: AppText.sans(size: 11, color: AppColors.faint, weight: FontWeight.w400, height: 1.6),
                    ),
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
