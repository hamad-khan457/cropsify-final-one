import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/form_fields.dart';
import '../widgets/manager_salary_field.dart';
import 'plan_limit_prompt.dart';

/// Invite someone who is **not** on Cropsify to manage a parcel (FR4.4).
///
/// Their email (where the invitation goes), an optional mobile number kept with
/// the invitation, the parcel, and the parcel's budget. The invitation link goes
/// to them by email only — the server waits for the mail server to accept it
/// before answering, and if it cannot be sent the invitation is withdrawn, the
/// budget is left as it was, and this screen says so. There are no permission
/// levels: every manager gets the same working rights (the server's default).
///
/// Someone who already has an account is assigned instead — the server returns a
/// 409 saying so, because emailing them a "create your account" link for an
/// account they already have is worse than doing nothing. For an existing
/// *manager* (code MANAGER_EXISTS) this screen pops with their email, and the
/// managers list searches for it so they can be opened and assigned there.
class InviteManagerScreen extends StatefulWidget {
  /// Pre-selects the parcel when opened from one.
  final String? parcelId;

  /// Fills the mobile number, when it was typed before opening this screen
  /// (the Managers tab's invite panel).
  final String? phone;
  const InviteManagerScreen({super.key, this.parcelId, this.phone});

  @override
  State<InviteManagerScreen> createState() => _InviteManagerScreenState();
}

/// The server's rule for a Pakistani mobile number (manager.validators.js).
final _mobile = RegExp(r'^03\d{9}$');

class _InviteManagerScreenState extends State<InviteManagerScreen> {
  final email = TextEditingController();
  final phone = TextEditingController();
  final _budget = TextEditingController();
  final _salary = TextEditingController();
  final _salaryKey = GlobalKey<ManagerSalaryFieldState>();

  String? parcelId;
  bool _sending = false;
  String? _error;

  /// Set once the invitation email has been sent: where it went, for which parcel.
  ({String email, String parcelName, double budget})? _sentTo;

  @override
  void initState() {
    super.initState();
    if (widget.phone != null) phone.text = widget.phone!;
    final app = context.read<AppState>();
    final choices = app.parcelChoices;
    final initial = widget.parcelId ?? (choices.length == 1 ? choices.first.id : null);
    if (initial != null) _pick(app, initial);
  }

  @override
  void dispose() {
    email.dispose();
    phone.dispose();
    _budget.dispose();
    _salary.dispose();
    super.dispose();
  }

  void _pick(AppState app, String id) {
    parcelId = id;
    final existing = app.budgetForParcel(id);
    _budget.text = existing == null ? '' : PkrField.format(existing.amountPkr);
  }

  Future<void> _send() async {
    final mail = email.text.trim();
    final mobile = phone.text.trim().replaceAll(RegExp(r'[\s-]'), '');

    if (mail.isEmpty) {
      setState(() => _error = 'Enter the email address to send the invitation to');
      return;
    }
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(mail)) {
      setState(() => _error = 'Enter a valid email address');
      return;
    }
    if (mobile.isNotEmpty && !_mobile.hasMatch(mobile)) {
      setState(() => _error = 'Enter the mobile number as 03XXXXXXXXX, or leave it blank');
      return;
    }
    if (parcelId == null) {
      setState(() => _error = 'Pick the parcel they will manage');
      return;
    }
    final budget = PkrField.parse(_budget.text);
    if (budget == null) {
      setState(() => _error = 'Enter the parcel budget in rupees');
      return;
    }

    setState(() { _sending = true; _error = null; });
    final app = context.read<AppState>();
    try {
      await app.inviteManager(
        parcelId: parcelId!,
        email: mail,
        phone: mobile.isEmpty ? null : mobile,
        budgetPkr: budget,
        monthlySalaryPkr: ManagerSalaryField.salaryToSend(_salary, _salaryKey.suggestion),
      );
      if (!mounted) return;
      final parcelName = app.parcelChoices
          .firstWhere((c) => c.id == parcelId,
              orElse: () => (id: '', name: 'the parcel', crop: null, canCreateTasks: true))
          .name;
      setState(() => _sentTo = (email: mail, parcelName: parcelName, budget: budget));
    } on AppException catch (e) {
      // Already a manager on Cropsify: they should be assigned, not invited.
      // Go back to the managers list with their email, which finds them there.
      if (e.code == 'MANAGER_EXISTS' && mounted) {
        Navigator.of(context).pop(e.details['contact'] as String? ?? mail);
        return;
      }
      if (e.isPlanLimit && mounted) {
        await showPlanLimit(context, e);
        return;
      }
      if (mounted) {
        setState(() => _error = e.errorFor('email')
            ?? e.errorFor('phone')
            ?? e.errorFor('budgetPkr')
            ?? e.errorFor('parcelId')
            ?? e.message);
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final choices = app.parcelChoices;
    final sent = _sentTo;

    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            const SubScreenHeader(title: 'Invite manager'),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 14, 22, 20),
                children: sent != null ? _sentView(sent) : _form(app, choices),
              ),
            ),
            if (sent == null)
              Container(
                padding: const EdgeInsets.fromLTRB(22, 14, 22, 30),
                decoration: const BoxDecoration(
                  color: AppColors.paper,
                  border: Border(top: BorderSide(color: AppColors.line)),
                ),
                child: PrimaryButton(
                  label: 'Send invitation',
                  height: 56,
                  loading: _sending,
                  onTap: _sending || choices.isEmpty ? null : _send,
                ),
              ),
          ],
        ),
      ),
    );
  }

  List<Widget> _form(AppState app, List<ParcelChoice> choices) {
    final existing = parcelId == null ? null : app.budgetForParcel(parcelId!);
    return [
      Text(
        'We will email them an invitation with the app download and the steps to '
        'register. When they register in Cropsify as a Manager with this email '
        'address, the parcel you choose is assigned to them automatically.',
        style: AppText.sans(size: 13, color: AppColors.body, weight: FontWeight.w400, height: 1.6),
      ),
      const SizedBox(height: 22),

      UnderlineField(
        label: 'Email',
        hint: 'name@gmail.com',
        controller: email,
        keyboardType: TextInputType.emailAddress,
      ),

      const SizedBox(height: 22),
      UnderlineField(
        label: 'Mobile number (optional)',
        hint: '03XXXXXXXXX',
        controller: phone,
        keyboardType: TextInputType.phone,
      ),

      const SizedBox(height: 26),
      const FieldLabel('Parcel'),
      const SizedBox(height: 10),
      if (choices.isEmpty)
        Text('You have no parcels yet. Register one first — an invitation grants '
            'access to a specific parcel.',
            style: AppText.sans(size: 12, color: AppColors.faint, weight: FontWeight.w400, height: 1.5))
      else
        ParcelChips(
          choices: choices,
          selectedId: parcelId,
          onSelected: (id) => setState(() => _pick(app, id)),
        ),

      const SizedBox(height: 26),
      const FieldLabel('Parcel budget'),
      const SizedBox(height: 6),
      FieldHelp(existing == null
          ? 'This season\'s budget for the parcel. Their expenses are counted against it.'
          : 'The parcel\'s ${existing.season} budget. Change it here if needed.'),
      const SizedBox(height: 8),
      PkrField(controller: _budget, hint: '150,000'),
      const SizedBox(height: 26),
      ManagerSalaryField(key: _salaryKey, parcelId: parcelId, controller: _salary),

      if (_error != null) ...[
        const SizedBox(height: 20),
        ErrorNotice(_error!),
      ],
    ];
  }

  List<Widget> _sentView(({String email, String parcelName, double budget}) sent) {
    return [
      const SizedBox(height: 8),
      const Icon(Icons.mark_email_read_outlined, size: 40, color: AppColors.moss),
      const SizedBox(height: 14),
      const Kicker('Invitation sent', color: AppColors.moss),
      const SizedBox(height: 10),
      Text('Email sent to ${sent.email}', style: AppText.serif(size: 24, height: 1.2)),
      const SizedBox(height: 12),
      Text(
        'When they register in Cropsify as a Manager with this email address, '
        '${sent.parcelName} is assigned to them automatically. You will get a '
        'notification when they join.',
        style: AppText.sans(size: 13, color: AppColors.body, weight: FontWeight.w400, height: 1.6),
      ),
      const SizedBox(height: 10),
      Text(
        '${sent.parcelName}\'s budget is set to PKR ${PkrField.format(sent.budget)}. '
        'The invitation expires in 7 days — if it does not arrive, ask them to '
        'check their spam folder.',
        style: AppText.sans(size: 11.5, color: AppColors.faint, weight: FontWeight.w400, height: 1.5),
      ),
      const SizedBox(height: 26),
      PrimaryButton(
        label: 'Done',
        height: 52,
        onTap: () => Navigator.of(context).maybePop(),
      ),
      const SizedBox(height: 10),
      OutlineActionButton(
        label: 'Invite someone else',
        height: 48,
        color: AppColors.forest,
        borderColor: AppColors.hair,
        onTap: () => setState(() {
          _sentTo = null;
          email.clear();
          phone.clear();
        }),
      ),
    ];
  }
}
