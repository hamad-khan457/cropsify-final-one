import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../data/api/app_exception.dart';
import '../data/models/registration_draft.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import '../validators.dart';
import '../widgets/auth_ui.dart';
import '../widgets/manager_ui.dart';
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

  void _back() {
    if (step == 2) {
      setState(() => step = 1);
    } else {
      Navigator.of(context).maybePop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: MColors.page,
      body: ListView(
        padding: EdgeInsets.zero,
        children: [
          AuthHero(
            onBack: _back,
            icon: step == 1 ? Icons.person_add_alt_1_rounded : Icons.verified_user_outlined,
            kicker: 'Step $step of 2',
            title: step == 1 ? 'Your details' : 'Role and security',
            subtitle: step == 1
                ? 'Create your Cropsify account.'
                : 'Choose how you will use Cropsify, then set a password.',
            footer: Row(
              children: [
                for (var i = 1; i <= 2; i++) ...[
                  if (i > 1) const SizedBox(width: 6),
                  Expanded(
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 250),
                      height: 5,
                      decoration: BoxDecoration(
                        color: step >= i ? const Color(0xFF9FE0B5) : const Color(0x33FFFFFF),
                        borderRadius: MShape.r(3),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(20, 30, 20, 24 + MediaQuery.paddingOf(context).bottom),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (step == 1) ..._step1() else ..._step2(),
                const SizedBox(height: 24),
                MPrimaryButton(
                  label: step == 1 ? 'Continue' : (loading ? 'Creating account' : 'Create account'),
                  icon: step == 1 ? Icons.arrow_forward_rounded : Icons.check_rounded,
                  loading: loading,
                  onTap: loading ? null : _next,
                ),
                const SizedBox(height: 16),
                Text.rich(
                  TextSpan(
                    style: MText.pill(color: MColors.muted, weight: FontWeight.w400),
                    children: const [
                      TextSpan(text: 'By continuing you agree to our '),
                      TextSpan(text: 'Terms', style: TextStyle(color: MColors.forest, fontWeight: FontWeight.w700)),
                      TextSpan(text: ' and '),
                      TextSpan(
                          text: 'Privacy Policy', style: TextStyle(color: MColors.forest, fontWeight: FontWeight.w700)),
                    ],
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _step1() {
    return [
      AuthField(
        controller: name,
        label: 'Full name',
        hint: 'Ahmed Raza',
        icon: Icons.person_outline_rounded,
        error: errs['name'],
        textInputAction: TextInputAction.next,
        autofillHints: const [AutofillHints.name],
      ),
      const SizedBox(height: 14),
      AuthField(
        controller: email,
        label: 'Email',
        hint: 'you@email.com',
        icon: Icons.mail_outline_rounded,
        error: errs['email'],
        keyboardType: TextInputType.emailAddress,
        textInputAction: TextInputAction.next,
        autofillHints: const [AutofillHints.email],
      ),
      const SizedBox(height: 14),
      AuthField(
        controller: phone,
        label: 'Phone',
        hint: '03xx-xxxxxxx',
        icon: Icons.phone_iphone_rounded,
        error: errs['phone'],
        keyboardType: TextInputType.phone,
        textInputAction: TextInputAction.next,
        autofillHints: const [AutofillHints.telephoneNumber],
      ),
      const SizedBox(height: 14),
      AuthField(
        controller: cnic,
        label: 'CNIC',
        hint: 'XXXXX-XXXXXXX-X',
        icon: Icons.badge_outlined,
        error: errs['cnic'],
        keyboardType: TextInputType.number,
        onChanged: _formatCnic,
      ),
    ];
  }

  static const _roleIcons = {
    'Landowner': Icons.landscape_rounded,
    'Manager': Icons.engineering_rounded,
    'Worker': Icons.agriculture_rounded,
  };

  List<Widget> _step2() {
    return [
      Padding(
        padding: const EdgeInsets.only(left: 4, bottom: 10),
        child: Text('I am a…', style: MText.body(weight: FontWeight.w700).copyWith(fontSize: 16)),
      ),
      for (final r in roles) ...[
        _roleCard(r.$1, r.$2),
        const SizedBox(height: 10),
      ],
      const SizedBox(height: 10),
      AuthField(
        controller: pass,
        label: 'Password',
        hint: '8+ chars, a capital and a number',
        icon: Icons.lock_outline_rounded,
        password: true,
        error: errs['pass'],
        textInputAction: TextInputAction.next,
        autofillHints: const [AutofillHints.newPassword],
      ),
      const SizedBox(height: 14),
      AuthField(
        controller: confirm,
        label: 'Confirm password',
        hint: 'Re-enter password',
        icon: Icons.lock_reset_rounded,
        password: true,
        error: errs['confirm'],
        textInputAction: TextInputAction.done,
      ),
      const SizedBox(height: 10),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Padding(
          padding: EdgeInsets.only(top: 1, left: 4, right: 8),
          child: Icon(Icons.shield_outlined, size: 16, color: MColors.forest),
        ),
        Expanded(
          child: Text('Use at least 8 characters, with a capital letter and a number.',
              style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
        ),
      ]),
    ];
  }

  /// One role, as a large card: an icon, the name and what it is for, and a
  /// tick once chosen.
  Widget _roleCard(String name, String description) {
    final on = role == name;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      decoration: BoxDecoration(
        color: on ? MColors.leafWash : MColors.card,
        borderRadius: MShape.r(MShape.tile),
        border: Border.all(color: on ? MColors.forest : MColors.cardBorder, width: on ? 2 : 1),
        boxShadow: on ? null : MShape.iconButtonShadow,
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: MShape.r(MShape.tile),
          onTap: () => setState(() => role = name),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: on ? MColors.forest : MColors.leafWash,
                    borderRadius: MShape.r(MShape.field),
                  ),
                  child: Icon(_roleIcons[name], color: on ? Colors.white : MColors.forest, size: 26),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name, style: MText.body(color: on ? MColors.forest : MColors.ink, weight: FontWeight.w700)),
                      const SizedBox(height: 2),
                      Text(description, style: MText.secondary()),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(on ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                    color: on ? MColors.forest : MColors.line, size: 24),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
