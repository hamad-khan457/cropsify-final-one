import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../data/api/app_exception.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../validators.dart';
import '../widgets/common.dart';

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
      // The backend answers the same way whether or not the address exists, so
      // there is nothing here to distinguish -- always show the sent state.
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
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(28, 12, 28, 0),
              child: Row(children: [BackSquareButton(onTap: () => Navigator.of(context).maybePop())]),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(34, 34, 34, 0),
                child: sent
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 52,
                            height: 52,
                            decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: AppColors.brass)),
                            child: const Icon(Icons.check, color: AppColors.ink, size: 24),
                          ),
                          const SizedBox(height: 26),
                          Text('Check your inbox', style: AppText.serif(size: 32, height: 1.14)),
                          const SizedBox(height: 12),
                          Text.rich(
                            TextSpan(
                              style: AppText.sans(size: 13.5, color: AppColors.body, weight: FontWeight.w400, height: 1.65),
                              children: [
                                const TextSpan(text: 'A password reset link is on its way to '),
                                TextSpan(text: target, style: const TextStyle(color: AppColors.ink, fontWeight: FontWeight.w600)),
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
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Kicker('Recovery', color: AppColors.brass, size: 9.5),
                          const SizedBox(height: 10),
                          Text('Reset password', style: AppText.serif(size: 34, height: 1.12)),
                          const SizedBox(height: 12),
                          if (_signedIn) ...[
                            Text.rich(
                              TextSpan(
                                style: AppText.sans(size: 13.5, color: AppColors.body, weight: FontWeight.w400, height: 1.6),
                                children: [
                                  const TextSpan(text: 'We will send a reset link to '),
                                  TextSpan(
                                      text: widget.signedInEmail,
                                      style: const TextStyle(color: AppColors.ink, fontWeight: FontWeight.w600)),
                                  const TextSpan(text: ', the email on your account.'),
                                ],
                              ),
                            ),
                            if (err != null) ...[
                              const SizedBox(height: 16),
                              Text(err!, style: AppText.sans(size: 11.5, color: AppColors.clay, weight: FontWeight.w500)),
                            ],
                          ] else ...[
                            Text('Enter your registered email and we will send a reset link.',
                                style: AppText.sans(size: 13.5, color: AppColors.body, weight: FontWeight.w400, height: 1.6)),
                            const SizedBox(height: 34),
                            UnderlineField(label: 'Email', hint: 'you@email.com', controller: email, error: err, keyboardType: TextInputType.emailAddress),
                          ],
                        ],
                      ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(34, 24, 34, 46),
              child: PrimaryButton(
                label: sent
                    ? (_signedIn ? 'Back to change password' : 'Back to sign in')
                    : (loading ? 'Sending' : 'Send reset link'),
                loading: loading,
                onTap: loading ? null : _action,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
