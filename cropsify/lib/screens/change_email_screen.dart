import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/registration_draft.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../validators.dart';
import '../widgets/common.dart';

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
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(28, 12, 28, 0),
              child: Row(
                children: [BackSquareButton(onTap: () => Navigator.of(context).maybePop())],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(34, 34, 34, 0),
                children: [
                  Kicker('Verification', color: AppColors.brass, size: 9.5),
                  const SizedBox(height: 10),
                  Text('Change your email', style: AppText.serif(size: 34, height: 1.12)),
                  const SizedBox(height: 12),
                  Text.rich(
                    TextSpan(
                      style: AppText.sans(
                          size: 13.5,
                          color: AppColors.body,
                          weight: FontWeight.w400,
                          height: 1.6),
                      children: [
                        const TextSpan(text: 'We sent the code to '),
                        TextSpan(
                          text: widget.draft.email,
                          style: const TextStyle(
                              color: AppColors.ink, fontWeight: FontWeight.w600),
                        ),
                        const TextSpan(
                            text: '. Enter the correct address and we will send a '
                                'new code there.'),
                      ],
                    ),
                  ),
                  const SizedBox(height: 34),
                  UnderlineField(
                    label: 'New email',
                    hint: 'you@email.com',
                    controller: email,
                    error: err,
                    keyboardType: TextInputType.emailAddress,
                    onChanged: (_) => setState(() => err = null),
                  ),
                  const SizedBox(height: 20),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(color: const Color(0xFFEFEADF), borderRadius: context.corners.br),
                    child: Row(
                      children: [
                        const Icon(Icons.info_outline, size: 16, color: AppColors.brassDeep),
                        const SizedBox(width: 11),
                        Expanded(
                          child: Text(
                            'Your other details stay as you entered them. The '
                            'previous code stops working straight away.',
                            style: AppText.sans(
                                size: 11.5,
                                color: AppColors.muted,
                                weight: FontWeight.w400,
                                height: 1.5),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(34, 24, 34, 46),
              child: PrimaryButton(
                label: loading ? 'Sending' : 'Send code to this email',
                loading: loading,
                onTap: loading ? null : _submit,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
