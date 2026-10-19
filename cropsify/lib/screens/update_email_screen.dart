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

  /// English, or Urdu for a worker who chose it (see [AppState.workerUrdu]).
  String _t(String en, String ur) => context.read<AppState>().workerUrdu ? ur : en;

  Future<void> _sendCode() async {
    final current = context.read<AppState>().user?.email ?? '';
    final errors = <String, String>{
      if (Validators.email(_email.text) != null)
        'newEmail': _t(Validators.email(_email.text)!, 'درست ای میل لکھیں۔'),
      if (Validators.email(_email.text) == null && _email.text.trim().toLowerCase() == current.toLowerCase())
        'newEmail': _t('That is already your email.', 'یہ پہلے سے آپ کی ای میل ہے۔'),
      if (_password.text.isEmpty) 'password': _t('Enter your password.', 'اپنا پاس ورڈ لکھیں۔'),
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
      showToast(context, _t('Code sent to $sentTo', 'کوڈ $sentTo پر بھیج دیا گیا'));
    } on AppException catch (e) {
      _showError(e, ['newEmail', 'password']);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirm() async {
    if (!RegExp(r'^\d{6}$').hasMatch(_code.text.trim())) {
      setState(() => _errors = {'otp': _t('Enter the 6-digit code.', '6 ہندسوں کا کوڈ لکھیں۔')});
      return;
    }
    setState(() {
      _errors = const {};
      _busy = true;
    });
    try {
      await context.read<AppState>().confirmEmailChange(_code.text);
      if (!mounted) return;
      showToast(context,
          _t('Email updated — sign in with $_sentTo from now on', 'ای میل بدل گئی — اب $_sentTo سے سائن ان کریں'));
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
      showToast(context, e.isNetwork ? _t('No connection — try again when you have signal', 'سگنل نہیں — سگنل آنے پر دوبارہ کوشش کریں') : e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = context.watch<AppState>().user?.email ?? '';
    final sentTo = _sentTo;
    void clear(String _) => setState(() => _errors = const {});
    final ur = context.watch<AppState>().workerUrdu;
    final body = ur
        ? AppText.urdu(size: 14, color: AppColors.body, height: 2)
        : AppText.sans(size: 13, color: AppColors.body, weight: FontWeight.w400, height: 1.6);
    // An email address stays left-to-right inside an Urdu sentence (LRI … PDI).
    TextSpan address(String a) => TextSpan(
        text: ur ? '\u2066$a\u2069' : a,
        style: const TextStyle(color: AppColors.ink, fontWeight: FontWeight.w600));

    return Directionality(
      textDirection: ur ? TextDirection.rtl : TextDirection.ltr,
      child: Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            SubScreenHeader(
              title: _t('Change email', 'ای میل بدلیں'),
              onBack: () => sentTo == null ? Navigator.of(context).maybePop() : setState(() => _sentTo = null),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 18, 22, 30),
                children: sentTo == null
                    ? [
                        Text.rich(
                          TextSpan(
                            style: body,
                            children: ur
                                ? [
                                    const TextSpan(text: 'آپ '),
                                    address(current),
                                    const TextSpan(
                                        text: ' سے سائن ان کرتے ہیں۔ نئی ای میل پر کوڈ بھیجا جائے گا تاکہ پتا چلے کہ وہ آپ کی ہے۔'),
                                  ]
                                : [
                                    const TextSpan(text: 'You sign in with '),
                                    address(current),
                                    const TextSpan(text: '. We will send a code to the new address to check it is yours.'),
                                  ],
                          ),
                        ),
                        const SizedBox(height: 28),
                        UnderlineField(
                          label: _t('New email', 'نئی ای میل'),
                          hint: 'you@email.com',
                          controller: _email,
                          error: _errors['newEmail'],
                          keyboardType: TextInputType.emailAddress,
                          onChanged: clear,
                        ),
                        const SizedBox(height: 24),
                        UnderlineField(
                          label: _t('Password', 'پاس ورڈ'),
                          hint: _t('Your current password', 'آپ کا موجودہ پاس ورڈ'),
                          controller: _password,
                          obscure: true,
                          error: _errors['password'],
                          onChanged: clear,
                        ),
                      ]
                    : [
                        Text.rich(
                          TextSpan(
                            style: body,
                            children: ur
                                ? [
                                    address(sentTo),
                                    const TextSpan(text: ' پر بھیجا گیا 6 ہندسوں کا کوڈ لکھیں۔ یہ چند منٹ میں ختم ہو جاتا ہے۔'),
                                  ]
                                : [
                                    const TextSpan(text: 'Enter the 6-digit code we sent to '),
                                    address(sentTo),
                                    const TextSpan(text: '. It expires in a few minutes.'),
                                  ],
                          ),
                        ),
                        const SizedBox(height: 28),
                        UnderlineField(
                          label: _t('Code', 'کوڈ'),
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
                              child: Text(_t('Send a new code', 'نیا کوڈ بھیجیں'),
                                  style: ur
                                      ? AppText.urdu(size: 13, color: AppColors.forest, height: 1.5)
                                      : AppText.sans(size: 12, color: AppColors.forest, weight: FontWeight.w600)),
                            ),
                            const Spacer(),
                            TextButton(
                              onPressed: _busy ? null : () => setState(() => _sentTo = null),
                              child: Text(_t('Use a different email', 'دوسری ای میل'),
                                  style: ur
                                      ? AppText.urdu(size: 13, color: AppColors.muted, height: 1.5)
                                      : AppText.sans(size: 12, color: AppColors.muted, weight: FontWeight.w500)),
                            ),
                          ],
                        ),
                      ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 12, 22, 30),
              child: PrimaryButton(
                label: _busy
                    ? (sentTo == null ? _t('Sending', 'بھیج رہے ہیں') : _t('Checking', 'جانچ رہے ہیں'))
                    : (sentTo == null ? _t('Send code', 'کوڈ بھیجیں') : _t('Confirm new email', 'نئی ای میل پکی کریں')),
                loading: _busy,
                onTap: _busy ? null : (sentTo == null ? _sendCode : _confirm),
              ),
            ),
          ],
        ),
      ),
    ),
    );
  }
}
