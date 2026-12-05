import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import '../widgets/manager_ui.dart';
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

    return MPage(
      title: 'Invite manager',
      bottom: sent == null
          ? MPrimaryButton(
              label: 'Send invitation',
              icon: Icons.send_rounded,
              loading: _sending,
              onTap: _sending || choices.isEmpty ? null : _send,
            )
          : null,
      children: sent != null ? _sentView(sent) : _form(app, choices),
    );
  }

  List<Widget> _form(AppState app, List<ParcelChoice> choices) {
    final existing = parcelId == null ? null : app.budgetForParcel(parcelId!);
    return [
      MCard(
        color: MColors.hero,
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            width: 46,
            height: 46,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: const Color(0x24FFFFFF), borderRadius: MShape.r(MShape.field)),
            child: const Icon(Icons.forward_to_inbox_rounded, color: Colors.white, size: 24),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'We email them the app download and the steps to register. When they sign up as a '
              'Manager with this email, the parcel you pick is assigned to them automatically.',
              style: MText.secondary(color: MColors.heroText),
            ),
          ),
        ]),
      ),
      MFormSection(
        number: 1,
        title: 'Who to invite',
        children: [
          MTextField(
            label: 'Email',
            hint: 'name@gmail.com',
            controller: email,
            keyboardType: TextInputType.emailAddress,
          ),
          MTextField(
            label: 'Mobile number (optional)',
            hint: '03XXXXXXXXX',
            controller: phone,
            keyboardType: TextInputType.phone,
          ),
        ],
      ),
      MFormSection(
        number: 2,
        title: 'Parcel',
        children: [
          if (choices.isEmpty)
            const MBanner('You have no parcels yet. Register one first — an invitation grants access to a parcel.',
                icon: Icons.layers_outlined)
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final c in choices)
                  MChoiceChip(
                    label: c.name,
                    icon: Icons.layers_outlined,
                    selected: parcelId == c.id,
                    onTap: () => setState(() => _pick(app, c.id)),
                  ),
              ],
            ),
        ],
      ),
      MFormSection(
        number: 3,
        title: 'Budget and salary',
        children: [
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const MFieldLabel('Parcel budget'),
            Text(
                existing == null
                    ? "This season's budget for the parcel. Their expenses are counted against it."
                    : "The parcel's ${existing.season} budget. Change it here if needed.",
                style: MText.secondary()),
            const SizedBox(height: 8),
            PkrField(controller: _budget, hint: '150,000'),
          ]),
          ManagerSalaryField(key: _salaryKey, parcelId: parcelId, controller: _salary),
        ],
      ),
      if (_error != null) MBanner(_error!, kind: MBannerKind.error),
    ];
  }

  List<Widget> _sentView(({String email, String parcelName, double budget}) sent) {
    return [
      MCard(
        color: MColors.hero,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            width: 56,
            height: 56,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: const Color(0x24FFFFFF), borderRadius: MShape.r(MShape.tile)),
            child: const Icon(Icons.mark_email_read_rounded, color: Colors.white, size: 30),
          ),
          const SizedBox(height: 14),
          const MPill('Invitation sent', tone: MTone(Color(0x24FFFFFF), Colors.white), icon: Icons.check_rounded),
          const SizedBox(height: 8),
          Text('Email sent to ${sent.email}', style: MText.pageTitle(color: Colors.white)),
        ]),
      ),
      MCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          MMeta(Icons.layers_outlined, sent.parcelName, color: MColors.forest, weight: FontWeight.w600),
          const SizedBox(height: 8),
          Text(
            'When they register in Cropsify as a Manager with this email address, '
            '${sent.parcelName} is assigned to them automatically. You will get a '
            'notification when they join.',
            style: MText.body(color: MColors.body).copyWith(fontSize: 14),
          ),
          const SizedBox(height: 10),
          Text(
            "${sent.parcelName}'s budget is set to PKR ${PkrField.format(sent.budget)}. "
            'The invitation expires in 7 days — if it does not arrive, ask them to '
            'check their spam folder.',
            style: MText.secondary(),
          ),
        ]),
      ),
      MPrimaryButton(label: 'Done', icon: Icons.check_rounded, onTap: () => Navigator.of(context).maybePop()),
      MSecondaryButton(
        label: 'Invite someone else',
        icon: Icons.person_add_alt_1_rounded,
        color: MColors.forest,
        onTap: () => setState(() {
          _sentTo = null;
          email.clear();
          phone.clear();
        }),
      ),
    ];
  }
}
