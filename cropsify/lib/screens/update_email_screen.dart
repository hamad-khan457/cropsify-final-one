import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../data/api/app_exception.dart';
import '../l10n/l10n.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import '../theme.dart' show AppText;
import '../validators.dart';
import '../widgets/common.dart' show showToast, styleFor;
import '../widgets/manager_ui.dart';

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
  AppLocalizations get l => AppLocalizations.of(context);

  Future<void> _sendCode() async {
    final current = context.read<AppState>().user?.email ?? '';
    final errors = <String, String>{
      if (Validators.email(_email.text) != null)
        'newEmail': l.isUrdu ? l.emailInvalid : Validators.email(_email.text)!,
      if (Validators.email(_email.text) == null && _email.text.trim().toLowerCase() == current.toLowerCase())
        'newEmail': l.emailThatAlreadyEmail,
      if (_password.text.isEmpty) 'password': l.emailEnterPassword,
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
      showToast(context, l.emailCodeSent(sentTo));
    } on AppException catch (e) {
      _showError(e, ['newEmail', 'password']);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirm() async {
    if (!RegExp(r'^\d{6}$').hasMatch(_code.text.trim())) {
      setState(() => _errors = {'otp': l.emailEnter6DigitCode});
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
          l.emailUpdated(_sentTo ?? ''));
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
      showToast(context, e.isNetwork ? l.emailNoConnectionTryAgain : e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = context.watch<AppState>().user?.email ?? '';
    final sentTo = _sentTo;
    void clear(String _) => setState(() => _errors = const {});
    final ur = context.watch<AppState>().workerUrdu;
    final body = ur
        ? AppText.urdu(size: 14, color: MColors.body, height: 2)
        : MText.body(color: MColors.body).copyWith(fontSize: 14);
    // An email address stays left-to-right inside an Urdu sentence (LRI … PDI).
    TextSpan address(String a) => TextSpan(
        text: ur ? '$_lri$a$_pdi' : a, style: const TextStyle(color: MColors.forest, fontWeight: FontWeight.w600));
    TextStyle link(String text, Color color) =>
        styleFor(text, MText.secondary(color: color, weight: FontWeight.w600), minUrdu: 13, height: 1.5);

    return MPage(
      title: l.emailChangeEmail,
      onBack: () => sentTo == null ? Navigator.of(context).maybePop() : setState(() => _sentTo = null),
      bottom: MPrimaryButton(
        label: _busy
            ? (sentTo == null ? l.emailSending : l.emailChecking)
            : (sentTo == null ? l.emailSendCode : l.emailConfirmNewEmail),
        icon: sentTo == null ? Icons.send_rounded : Icons.check_rounded,
        loading: _busy,
        onTap: _busy ? null : (sentTo == null ? _sendCode : _confirm),
      ),
      children: sentTo == null
          ? [
              MCard(
                color: MColors.leafWash,
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const MIconBadge(Icons.alternate_email_rounded, tone: MTone(MColors.card, MColors.forest)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text.rich(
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
                  ),
                ]),
              ),
              MCard(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  MTextField(
                    label: l.emailNewEmail,
                    hint: 'you@email.com',
                    controller: _email,
                    error: _errors['newEmail'],
                    keyboardType: TextInputType.emailAddress,
                    onChanged: clear,
                  ),
                  const SizedBox(height: 14),
                  MTextField(
                    label: l.profilePassword,
                    hint: l.emailYourCurrentPassword,
                    controller: _password,
                    obscure: true,
                    error: _errors['password'],
                    onChanged: clear,
                  ),
                ]),
              ),
            ]
          : [
              MCard(
                color: MColors.leafWash,
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const MIconBadge(Icons.mark_email_unread_outlined, tone: MTone(MColors.card, MColors.forest)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text.rich(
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
                  ),
                ]),
              ),
              MCard(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  MTextField(
                    label: l.emailCode,
                    hint: '000000',
                    controller: _code,
                    error: _errors['otp'] ?? _errors['newEmail'],
                    keyboardType: TextInputType.number,
                    onChanged: clear,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    children: [
                      TextButton(
                        onPressed: _busy ? null : _sendCode,
                        child: Text(l.emailSendNewCode, style: link(l.emailSendNewCode, MColors.forest)),
                      ),
                      TextButton(
                        onPressed: _busy ? null : () => setState(() => _sentTo = null),
                        child: Text(l.emailUseDifferentEmail, style: link(l.emailUseDifferentEmail, MColors.muted)),
                      ),
                    ],
                  ),
                ]),
              ),
            ],
    );
  }
}

/// Left-to-right isolate (U+2066) and its closing mark (U+2069), built from
/// their codes so the invisible characters never sit raw in the source.
final _lri = String.fromCharCode(0x2066);
final _pdi = String.fromCharCode(0x2069);
