import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../data/api/app_exception.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../validators.dart';
import '../widgets/common.dart';

/// Move a signed-in account to a new email, in two steps: the new address and
/// the password, then the code mailed to that address. The account keeps its
/// old email until the code is confirmed, so a typo cannot lock anyone out.
///
/// Not to be confused with `change_email_screen.dart`, which corrects the
/// address of a sign-up that has not been verified yet.
class UpdateEmailScreen extends StatefulWidget {
  const UpdateEmailScreen({super.key});

  @override
  State<UpdateEmailScreen> createState() => _UpdateEmailScreenState();
}

class _UpdateEmailScreenState extends State<UpdateEmailScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _code = TextEditingController();
  Map<String, String> _errors = const {};
  bool _busy = false;

  /// Set once the code has been sent: the screen then asks for the code.
  String? _sentTo;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _sendCode() async {
    final current = context.read<AppState>().user?.email ?? '';
    final errors = <String, String>{
      if (Validators.email(_email.text) != null) 'newEmail': Validators.email(_email.text)!,
      if (Validators.email(_email.text) == null && _email.text.trim().toLowerCase() == current.toLowerCase())
        'newEmail': 'That is already your email.',
      if (_password.text.isEmpty) 'password': 'Enter your password.',
    };
    setState(() => _errors = errors);
    if (errors.isNotEmpty) return;

    setState(() => _busy = true);
    try {
      final sentTo =
          await context.read<AppState>().requestEmailChange(newEmail: _email.text, password: _password.text);
      if (!mounted) return;
      _code.clear();
      setState(() => _sentTo = sentTo);
      showToast(context, 'Code sent to $sentTo');
    } on AppException catch (e) {
      _showError(e, ['newEmail', 'password']);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirm() async {
    if (!RegExp(r'^\d{6}$').hasMatch(_code.text.trim())) {
      setState(() => _errors = {'otp': 'Enter the 6-digit code.'});
      return;
    }
    setState(() {
      _errors = const {};
      _busy = true;
    });
    try {
      await context.read<AppState>().confirmEmailChange(_code.text);
      if (!mounted) return;
      showToast(context, 'Email updated — sign in with $_sentTo from now on');
      Navigator.of(context).pop();
    } on AppException catch (e) {
      // A dead code (expired or too many tries) means starting again from step one.
      if (e.statusCode == 429 || e.code == 'OTP_EXPIRED') {
        if (mounted) setState(() => _sentTo = null);
      }
      _showError(e, ['otp', 'newEmail']);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showError(AppException e, List<String> fields) {
    if (!mounted) return;
    final found = {
      for (final f in fields)
        if (e.errorFor(f) != null) f: e.errorFor(f)!,
    };
    setState(() => _errors = found);
    // A code error after going back to step one has no field to sit under.
    if (found.isEmpty || (_sentTo == null && found.containsKey('otp'))) {
      showToast(context, e.isNetwork ? 'No connection — try again when you have signal' : e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = context.watch<AppState>().user?.email ?? '';
    final sentTo = _sentTo;
    void clear(String _) => setState(() => _errors = const {});

    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            SubScreenHeader(
              title: 'Change email',
              onBack: () => sentTo == null ? Navigator.of(context).maybePop() : setState(() => _sentTo = null),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 18, 22, 30),
                children: sentTo == null
                    ? [
                        Text.rich(
                          TextSpan(
                            style: AppText.sans(size: 13, color: AppColors.body, weight: FontWeight.w400, height: 1.6),
                            children: [
                              const TextSpan(text: 'You sign in with '),
                              TextSpan(
                                  text: current,
                                  style: const TextStyle(color: AppColors.ink, fontWeight: FontWeight.w600)),
                              const TextSpan(text: '. We will send a code to the new address to check it is yours.'),
                            ],
                          ),
                        ),
                        const SizedBox(height: 28),
                        UnderlineField(
                          label: 'New email',
                          hint: 'you@email.com',
                          controller: _email,
                          error: _errors['newEmail'],
                          keyboardType: TextInputType.emailAddress,
                          onChanged: clear,
                        ),
                        const SizedBox(height: 24),
                        UnderlineField(
                          label: 'Password',
                          hint: 'Your current password',
                          controller: _password,
                          obscure: true,
                          error: _errors['password'],
                          onChanged: clear,
                        ),
                      ]
                    : [
                        Text.rich(
                          TextSpan(
                            style: AppText.sans(size: 13, color: AppColors.body, weight: FontWeight.w400, height: 1.6),
                            children: [
                              const TextSpan(text: 'Enter the 6-digit code we sent to '),
                              TextSpan(
                                  text: sentTo,
                                  style: const TextStyle(color: AppColors.ink, fontWeight: FontWeight.w600)),
                              const TextSpan(text: '. It expires in a few minutes.'),
                            ],
                          ),
                        ),
                        const SizedBox(height: 28),
                        UnderlineField(
                          label: 'Code',
                          hint: '000000',
                          controller: _code,
                          error: _errors['otp'] ?? _errors['newEmail'],
                          keyboardType: TextInputType.number,
                          onChanged: clear,
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            TextButton(
                              onPressed: _busy ? null : _sendCode,
                              child: Text('Send a new code',
                                  style: AppText.sans(size: 12, color: AppColors.forest, weight: FontWeight.w600)),
                            ),
                            const Spacer(),
                            TextButton(
                              onPressed: _busy ? null : () => setState(() => _sentTo = null),
                              child: Text('Use a different email',
                                  style: AppText.sans(size: 12, color: AppColors.muted, weight: FontWeight.w500)),
                            ),
                          ],
                        ),
                      ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 12, 22, 30),
              child: PrimaryButton(
                label: _busy ? (sentTo == null ? 'Sending' : 'Checking') : (sentTo == null ? 'Send code' : 'Confirm new email'),
                loading: _busy,
                onTap: _busy ? null : (sentTo == null ? _sendCode : _confirm),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
