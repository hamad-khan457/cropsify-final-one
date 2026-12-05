import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/registration_draft.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import '../validators.dart';
import '../widgets/auth_ui.dart';
import '../widgets/manager_ui.dart';

/// Corrects the address a verification code was sent to.
///
/// A pending sign-up is keyed on its email, so changing it means submitting the
/// registration again with the same details. The backend supersedes the old
/// pending row, which is why re-using the same phone and CNIC is allowed here.
///
/// Pops the normalised new address on success.
class ChangeEmailScreen extends StatefulWidget {
  final RegistrationDraft draft;
  const ChangeEmailScreen({super.key, required this.draft});

  @override
  State<ChangeEmailScreen> createState() => _ChangeEmailScreenState();
}

class _ChangeEmailScreenState extends State<ChangeEmailScreen> {
  final email = TextEditingController();
  String? err;
  bool loading = false;

  @override
  void dispose() {
    email.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final invalid = Validators.email(email.text);
    if (invalid != null) {
      setState(() => err = invalid);
      return;
    }
    if (email.text.trim().toLowerCase() == widget.draft.email.toLowerCase()) {
      setState(() => err = 'That is the same address the code went to.');
      return;
    }

    setState(() {
      err = null;
      loading = true;
    });

    try {
      final updated = widget.draft.withEmail(email.text.trim());
      final normalised = await context.read<AppState>().registerAccount(
            fullName: updated.fullName,
            email: updated.email,
            phone: updated.phone,
            cnic: updated.cnic,
            password: updated.password,
            role: updated.role,
          );
      if (!mounted) return;
      Navigator.of(context).pop(normalised);
    } on AppException catch (e) {
      if (!mounted) return;
      setState(() => err = e.errorFor('email') ?? e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => err = 'Unexpected error: $e');
    } finally {
      if (mounted) setState(() => loading = false);
    }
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
                  icon: Icons.alternate_email_rounded,
                  kicker: 'Verification',
                  title: 'Change your email',
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 30, 20, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text.rich(
                        TextSpan(
                          style: MText.body(color: MColors.body).copyWith(fontSize: 14),
                          children: [
                            const TextSpan(text: 'We sent the code to '),
                            TextSpan(
                              text: widget.draft.email,
                              style: const TextStyle(color: MColors.forest, fontWeight: FontWeight.w700),
                            ),
                            const TextSpan(text: '. Enter the correct address and we will send a new code there.'),
                          ],
                        ),
                      ),
                      const SizedBox(height: 20),
                      AuthField(
                        controller: email,
                        label: 'New email',
                        hint: 'you@email.com',
                        icon: Icons.mail_outline_rounded,
                        error: err,
                        keyboardType: TextInputType.emailAddress,
                        textInputAction: TextInputAction.done,
                        onChanged: (_) => setState(() => err = null),
                      ),
                      const SizedBox(height: 16),
                      const MBanner(
                        'Your other details stay as you entered them. The previous code stops working straight away.',
                        icon: Icons.info_outline_rounded,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(20, 12, 20, 16 + MediaQuery.paddingOf(context).bottom),
            child: MPrimaryButton(
              label: loading ? 'Sending' : 'Send code to this email',
              icon: Icons.send_rounded,
              loading: loading,
              onTap: loading ? null : _submit,
            ),
          ),
        ],
      ),
    );
  }
}
