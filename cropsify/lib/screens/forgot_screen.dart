import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../data/api/app_exception.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import '../validators.dart';
import '../widgets/auth_ui.dart';
import '../widgets/manager_ui.dart';

/// Reset a forgotten password with an emailed link.
///
/// Opened from the sign-in screen, or — with [signedInEmail] — from Change
/// password. Signed in, the link goes to the account's own address, this phone
/// stays signed in after the reset, and the screen pops `true` back to Change
/// password so the user can carry on with the password they just chose.
class ForgotScreen extends StatefulWidget {
  final String? signedInEmail;
  const ForgotScreen({super.key, this.signedInEmail});
  @override
  State<ForgotScreen> createState() => _ForgotScreenState();
}

class _ForgotScreenState extends State<ForgotScreen> {
  final email = TextEditingController();
  String? err;
  bool sent = false;
  bool loading = false;

  /// The address the code actually went to -- shown in the confirmation and
  /// handed to the reset screen, so a later edit of the field cannot desync it.
  String target = '';

  bool get _signedIn => widget.signedInEmail != null;

  Future<void> _action() async {
    if (sent) {
      // The new password is chosen on the page the emailed link opens, so
      // there is nothing further to do in the app.
      Navigator.of(context).pop(_signedIn ? true : null);
      return;
    }
    if (_signedIn) return _sendSignedIn();

    final emailErr = Validators.email(email.text);
    if (emailErr != null) {
      setState(() => err = emailErr);
      return;
    }

    setState(() {
      err = null;
      loading = true;
    });

    try {
      final address = email.text.trim().toLowerCase();
      await context.read<AppState>().forgotPassword(address);
      if (!mounted) return;
      // An email with no account is refused (404 ACCOUNT_NOT_FOUND) and lands
      // in the catch below, under the field; reaching here means it was sent.
      setState(() {
        target = address;
        sent = true;
      });
    } on AppException catch (e) {
      if (mounted) setState(() => err = e.message);
    } catch (e) {
      if (mounted) setState(() => err = 'Unexpected error: $e');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> _sendSignedIn() async {
    setState(() {
      err = null;
      loading = true;
    });
    try {
      final address = await context.read<AppState>().forgotPasswordSignedIn();
      if (!mounted) return;
      setState(() {
        target = address.isEmpty ? widget.signedInEmail! : address;
        sent = true;
      });
    } on AppException catch (e) {
      if (mounted) setState(() => err = e.isNetwork ? 'No connection — nothing was sent. Try again.' : e.message);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  void dispose() {
    email.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: MColors.page,
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: EdgeInsets.zero,
              children: [
                AuthHero(
                  onBack: () => Navigator.of(context).maybePop(),
                  icon: sent ? Icons.mark_email_read_outlined : Icons.lock_reset_rounded,
                  kicker: sent ? 'Link sent' : 'Recovery',
                  title: sent ? 'Check your inbox' : 'Reset password',
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 30, 20, 0),
                  child: sent
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              width: 60,
                              height: 60,
                              decoration: const BoxDecoration(color: MColors.leafWash, shape: BoxShape.circle),
                              child: const Icon(Icons.mark_email_read_rounded, color: MColors.forest, size: 30),
                            ),
                            const SizedBox(height: 18),
                            Text.rich(
                              TextSpan(
                                style: MText.body(color: MColors.body).copyWith(fontSize: 14),
                                children: [
                                  const TextSpan(text: 'A password reset link is on its way to '),
                                  TextSpan(
                                      text: target,
                                      style: const TextStyle(color: MColors.forest, fontWeight: FontWeight.w700)),
                                  TextSpan(
                                      text: _signedIn
                                          ? '. Open it and choose a new password — the link works once and '
                                              'expires in 30 minutes. Then come back here and enter it as your '
                                              'current password. This phone stays signed in; your other devices '
                                              'are signed out.'
                                          : '. Open it to choose a new password — the link '
                                              'works once and expires in 30 minutes.'),
                                ],
                              ),
                            ),
                          ],
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (_signedIn) ...[
                              Text.rich(
                                TextSpan(
                                  style: MText.body(color: MColors.body).copyWith(fontSize: 14),
                                  children: [
                                    const TextSpan(text: 'We will send a reset link to '),
                                    TextSpan(
                                        text: widget.signedInEmail,
                                        style: const TextStyle(color: MColors.forest, fontWeight: FontWeight.w700)),
                                    const TextSpan(text: ', the email on your account.'),
                                  ],
                                ),
                              ),
                              if (err != null) ...[
                                const SizedBox(height: 14),
                                MBanner(err!, kind: MBannerKind.error),
                              ],
                            ] else ...[
                              Text('Enter your registered email and we will send a reset link.',
                                  style: MText.body(color: MColors.body).copyWith(fontSize: 14)),
                              const SizedBox(height: 20),
                              AuthField(
                                controller: email,
                                label: 'Email',
                                hint: 'you@email.com',
                                icon: Icons.mail_outline_rounded,
                                error: err,
                                keyboardType: TextInputType.emailAddress,
                                textInputAction: TextInputAction.done,
                                autofillHints: const [AutofillHints.email],
                              ),
                            ],
                          ],
                        ),
                ),
              ],
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(20, 12, 20, 16 + MediaQuery.paddingOf(context).bottom),
            child: MPrimaryButton(
              label: sent
                  ? (_signedIn ? 'Back to change password' : 'Back to sign in')
                  : (loading ? 'Sending' : 'Send reset link'),
              icon: sent ? Icons.arrow_back_rounded : Icons.send_rounded,
              loading: loading,
              onTap: loading ? null : _action,
            ),
          ),
        ],
      ),
    );
  }
}
