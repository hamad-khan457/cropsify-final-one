import 'package:flutter/material.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// Invitation form for bringing a manager onto the estate. When opened from a
/// manager card the name is prefilled; the invite itself is sent by email.
class InviteManagerScreen extends StatefulWidget {
  final ManagerProfile? manager;
  const InviteManagerScreen({super.key, this.manager});
  @override
  State<InviteManagerScreen> createState() => _InviteManagerScreenState();
}

class _InviteManagerScreenState extends State<InviteManagerScreen> {
  late final name = TextEditingController(text: widget.manager?.name ?? '');
  final email = TextEditingController();
  final phone = TextEditingController();

  @override
  void dispose() {
    name.dispose();
    email.dispose();
    phone.dispose();
    super.dispose();
  }

  void _send() {
    if (name.text.trim().isEmpty) {
      showToast(context, 'Enter the manager’s name');
      return;
    }
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email.text.trim())) {
      showToast(context, 'Enter a valid email address');
      return;
    }
    if (phone.text.trim().isEmpty) {
      showToast(context, 'Enter a phone number');
      return;
    }
    showToast(context, 'Invitation link emailed to ${email.text.trim()}');
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            const SubScreenHeader(title: 'Invite manager'),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 14, 22, 20),
                children: [
                  Text(
                    "Enter the manager's details. An invitation link will be emailed so they can register and join your estate.",
                    style: AppText.sans(size: 13, color: AppColors.body, weight: FontWeight.w400, height: 1.6),
                  ),
                  const SizedBox(height: 22),
                  UnderlineField(label: 'Full name', hint: 'e.g. Farhan Malik', controller: name),
                  const SizedBox(height: 22),
                  UnderlineField(
                    label: 'Email',
                    hint: 'name@gmail.com',
                    controller: email,
                    keyboardType: TextInputType.emailAddress,
                  ),
                  const SizedBox(height: 22),
                  UnderlineField(
                    label: 'Phone',
                    hint: '03xx-xxxxxxx',
                    controller: phone,
                    keyboardType: TextInputType.phone,
                  ),
                  const SizedBox(height: 22),
                  Container(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.line))),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Padding(
                          padding: EdgeInsets.only(top: 1),
                          child: Icon(Icons.mail_outline, size: 16, color: AppColors.brass),
                        ),
                        const SizedBox(width: 11),
                        Expanded(
                          child: Text(
                            'A secure registration link (valid 7 days) will be sent to their email. They set their own password on sign-up.',
                            style: AppText.sans(size: 12, color: AppColors.muted, weight: FontWeight.w400, height: 1.55),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(22, 14, 22, 30),
              decoration: const BoxDecoration(
                color: AppColors.paper,
                border: Border(top: BorderSide(color: AppColors.line)),
              ),
              child: PrimaryButton(label: 'Send invitation link', height: 56, onTap: _send),
            ),
          ],
        ),
      ),
    );
  }
}
