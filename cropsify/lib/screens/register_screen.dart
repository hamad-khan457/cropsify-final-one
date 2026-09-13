import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../data/api/app_exception.dart';
import '../data/models/registration_draft.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../validators.dart';
import '../widgets/common.dart';
import 'otp_screen.dart';

class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key});
  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  int step = 1;
  final name = TextEditingController();
  final email = TextEditingController();
  final phone = TextEditingController();
  final cnic = TextEditingController();
  final pass = TextEditingController();
  final confirm = TextEditingController();
  String role = 'Landowner';
  final Map<String, String> errs = {};
  bool loading = false;

  static const roles = [
    ('Landowner', 'Own and oversee farmland remotely', 'I'),
    ('Manager', 'Run day-to-day field operations', 'II'),
    ('Worker', 'Carry out assigned field tasks', 'III'),
  ];

  void _formatCnic(String v) {
    var d = v.replaceAll(RegExp(r'\D'), '');
    if (d.length > 13) d = d.substring(0, 13);
    var out = d;
    if (d.length > 5) out = '${d.substring(0, 5)}-${d.substring(5)}';
    if (d.length > 12) out = '${d.substring(0, 5)}-${d.substring(5, 12)}-${d.substring(12)}';
    cnic.value = TextEditingValue(text: out, selection: TextSelection.collapsed(offset: out.length));
  }

  Future<void> _next() async {
    final e = <String, String>{};
    if (step == 1) {
      if (name.text.trim().isEmpty) e['name'] = 'Full name is required.';
      if (email.text.trim().isEmpty) {
        e['email'] = 'Email is required.';
      } else if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email.text)) {
        e['email'] = 'Enter a valid email address.';
      }
      final phoneErr = Validators.phone(phone.text);
      if (phoneErr != null) e['phone'] = phoneErr;
      final cnicErr = Validators.cnic(cnic.text);
      if (cnicErr != null) e['cnic'] = cnicErr;
      if (e.isNotEmpty) {
        setState(() => errs..clear()..addAll(e));
        return;
      }
      setState(() {
        errs.clear();
        step = 2;
      });
    } else {
      final passErr = Validators.password(pass.text);
      if (passErr != null) e['pass'] = passErr;
      final confirmErr = Validators.confirmPassword(confirm.text, pass.text);
      if (confirmErr != null) e['confirm'] = confirmErr;
      if (e.isNotEmpty) {
        setState(() => errs..clear()..addAll(e));
        return;
      }

      setState(() {
        errs.clear();
        loading = true;
      });

      try {
        // Returns the normalised email the pending registration is keyed on --
        // the OTP screen must use that, not the raw text the user typed.
        final normalised = await context.read<AppState>().registerAccount(
              fullName: name.text,
              email: email.text,
              phone: phone.text,
              cnic: cnic.text,
              password: pass.text,
              role: role,
            );
        if (!mounted) return;
        // The draft travels with the user so the address can be corrected from
        // the OTP screen without coming back through this form.
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => OtpScreen(
              target: normalised,
              role: role,
              draft: RegistrationDraft(
                fullName: name.text.trim(),
                email: normalised,
                phone: phone.text,
                cnic: cnic.text,
                password: pass.text,
                role: role,
              ),
            ),
          ),
        );
      } on AppException catch (ex) {
        if (!mounted) return;
        setState(() {
          // Map the server's per-field errors back onto the two-step form,
          // stepping back to page one when the offending field lives there.
          final mapped = <String, String>{};
          for (final fe in ex.fieldErrors ?? const <Map<String, String>>[]) {
            final key = switch (fe['field']) {
              'fullName' => 'name',
              'email' => 'email',
              'phone' => 'phone',
              'cnic' => 'cnic',
              'password' => 'pass',
              _ => null,
            };
            if (key != null) mapped[key] = fe['message'] ?? 'Invalid value.';
          }
          if (mapped.isEmpty) {
            // A duplicate (409) carries no field errors -- just a sentence.
            // Put it on the field it actually names, and go back to the step
            // that field lives on, or the user cannot fix it.
            final m = ex.message.toLowerCase();
            if (m.contains('email')) {
              mapped['email'] = ex.message;
            } else if (m.contains('phone')) {
              mapped['phone'] = ex.message;
            } else if (m.contains('cnic')) {
              mapped['cnic'] = ex.message;
            } else {
              mapped['pass'] = ex.message;
            }
          }
          errs
            ..clear()
            ..addAll(mapped);
          if (mapped.keys.any((k) => k != 'pass' && k != 'confirm')) step = 1;
        });
      } catch (ex) {
        if (mounted) setState(() => errs..clear()..addAll({'pass': 'Unexpected error: $ex'}));
      } finally {
        if (mounted) setState(() => loading = false);
      }
    }
  }

  @override
  void dispose() {
    for (final c in [name, email, phone, cnic, pass, confirm]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(28, 12, 28, 0),
              child: Row(
                children: [
                  BackSquareButton(onTap: () {
                    if (step == 2) {
                      setState(() => step = 1);
                    } else {
                      Navigator.of(context).maybePop();
                    }
                  }),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Kicker('Step $step of 2', color: AppColors.brass, size: 9.5),
                        const SizedBox(height: 3),
                        Text(step == 1 ? 'Your details' : 'Role and security',
                            maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.serif(size: 24)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(28, 22, 28, 0),
              child: Row(
                children: [
                  const Expanded(child: SizedBox(height: 2, child: ColoredBox(color: AppColors.forest))),
                  const SizedBox(width: 5),
                  Expanded(child: SizedBox(height: 2, child: ColoredBox(color: step >= 2 ? AppColors.forest : AppColors.line2))),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(28),
                children: [
                  if (step == 1) ..._step1() else ..._step2(),
                  const SizedBox(height: 34),
                  PrimaryButton(
                    label: step == 1
                        ? 'Continue'
                        : (loading ? 'Creating account' : 'Create account'),
                    loading: loading,
                    onTap: loading ? null : _next,
                  ),
                  const SizedBox(height: 18),
                  Center(
                    child: Text.rich(
                      TextSpan(
                        style: AppText.sans(size: 11, color: AppColors.faint, weight: FontWeight.w400, height: 1.6),
                        children: const [
                          TextSpan(text: 'By continuing you agree to our '),
                          TextSpan(text: 'Terms', style: TextStyle(color: AppColors.brass, fontWeight: FontWeight.w600)),
                          TextSpan(text: ' and '),
                          TextSpan(text: 'Privacy Policy', style: TextStyle(color: AppColors.brass, fontWeight: FontWeight.w600)),
                        ],
                      ),
                      textAlign: TextAlign.center,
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

  List<Widget> _step1() {
    return [
      UnderlineField(label: 'Full name', hint: 'Ahmed Raza', controller: name, error: errs['name']),
      const SizedBox(height: 24),
      UnderlineField(label: 'Email', hint: 'you@email.com', controller: email, error: errs['email'], keyboardType: TextInputType.emailAddress),
      const SizedBox(height: 24),
      UnderlineField(label: 'Phone', hint: '03xx-xxxxxxx', controller: phone, error: errs['phone'], keyboardType: TextInputType.phone),
      const SizedBox(height: 24),
      UnderlineField(label: 'CNIC', hint: 'XXXXX-XXXXXXX-X', controller: cnic, error: errs['cnic'], keyboardType: TextInputType.number, onChanged: _formatCnic),
    ];
  }

  List<Widget> _step2() {
    return [
      FieldLabel('Your role'),
      const SizedBox(height: 12),
      ...roles.map((r) {
        final on = role == r.$1;
        return InkWell(
          onTap: () => setState(() => role = r.$1),
          child: Container(
            decoration: BoxDecoration(
              border: const Border(bottom: BorderSide(color: AppColors.line2)),
              color: on ? AppColors.brassWash : Colors.transparent,
            ),
            padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 12),
            child: Row(
              children: [
                SizedBox(width: 18, child: Text(r.$3, style: AppText.serif(size: 16, color: on ? AppColors.brass : AppColors.faint))),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(r.$1, style: AppText.sans(size: 14.5, weight: FontWeight.w600)),
                      const SizedBox(height: 2),
                      Text(r.$2, style: AppText.sans(size: 12, color: AppColors.muted, weight: FontWeight.w400)),
                    ],
                  ),
                ),
                Container(
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: on ? AppColors.brass : const Color(0xFFCFC7B6))),
                  child: on
                      ? Center(child: Container(width: 7, height: 7, decoration: const BoxDecoration(shape: BoxShape.circle, color: AppColors.brass)))
                      : null,
                ),
              ],
            ),
          ),
        );
      }),
      const SizedBox(height: 24),
      UnderlineField(label: 'Password', hint: '8+ chars, a capital and a number', controller: pass, obscure: true, error: errs['pass']),
      const SizedBox(height: 24),
      UnderlineField(label: 'Confirm password', hint: 'Re-enter password', controller: confirm, obscure: true, error: errs['confirm']),
    ];
  }
}
