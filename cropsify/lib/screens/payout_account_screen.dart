import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/payout_model.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/form_fields.dart';

/// The manager's payout details: where Cropsify sends the money a landowner
/// pays them (`GET/PUT /payouts/account`).
///
/// The server checks the number (a 03XXXXXXXXX mobile for a wallet or Raast ID,
/// an IBAN with valid check digits for a bank), stores it encrypted and only
/// ever sends back the last four digits. A change asks for the password and
/// waits out a safety hold before money goes to the new account.
class PayoutAccountScreen extends StatefulWidget {
  const PayoutAccountScreen({super.key});

  @override
  State<PayoutAccountScreen> createState() => _PayoutAccountScreenState();
}

const _methods = <(String, String, String)>[
  ('easypaisa', 'Easypaisa', 'Mobile number, e.g. 03001234567'),
  ('jazzcash', 'JazzCash', 'Mobile number, e.g. 03001234567'),
  ('raast', 'Raast ID', 'Your Raast ID is your mobile number'),
  ('bank', 'Bank (IBAN)', 'PK36 HABB 0000 1234 5678 9012'),
];

class _PayoutAccountScreenState extends State<PayoutAccountScreen> {
  PayoutAccount? current;
  bool loading = true;
  bool editing = false;
  bool saving = false;
  String? error;
  Map<String, String> fieldErrors = {};

  String method = 'easypaisa';
  final _title = TextEditingController();
  final _number = TextEditingController();
  final _password = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _title.dispose();
    _number.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final a = await context.read<AppState>().payoutAccount();
      if (!mounted) return;
      setState(() {
        current = a;
        editing = a == null;
        if (a != null) {
          method = a.method;
          _title.text = a.accountTitle;
        }
      });
    } on AppException catch (e) {
      if (mounted) setState(() => error = e.message);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> _save() async {
    setState(() {
      saving = true;
      error = null;
      fieldErrors = {};
    });
    try {
      final saved = await context.read<AppState>().savePayoutAccount(
            method: method,
            accountTitle: _title.text,
            accountNumber: _number.text,
            password: current == null ? null : _password.text,
          );
      if (!mounted) return;
      setState(() {
        current = saved;
        editing = false;
        _number.clear();
        _password.clear();
      });
      showToast(
          context,
          saved?.onHold == true
              ? 'Saved. For your safety, money goes to the new account after the hold ends.'
              : 'Payout details saved');
    } on AppException catch (e) {
      if (!mounted) return;
      setState(() {
        fieldErrors = {
          for (final f in ['method', 'accountTitle', 'accountNumber', 'password'])
            if (e.errorFor(f) != null) f: e.errorFor(f)!,
        };
        if (fieldErrors.isEmpty) error = e.isNetwork ? 'Connect to the internet to save.' : e.message;
      });
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hint = _methods.firstWhere((m) => m.$1 == method).$3;
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(children: [
          SubScreenHeader(title: 'Payout details', onBack: () => Navigator.of(context).maybePop()),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
              children: [
                Text(
                  'When a landowner pays you through Cropsify, the money is sent here — '
                  'salary, and expenses you paid from your own pocket.',
                  style: AppText.sans(size: 12.5, color: AppColors.body, weight: FontWeight.w400, height: 1.5),
                ),
                const SizedBox(height: 20),
                if (loading) const Center(child: Padding(
                  padding: EdgeInsets.all(24),
                  child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.forest),
                )),
                if (!loading && current != null) _currentCard(current!),
                if (!loading && editing) ..._form(hint),
                if (error != null) ...[const SizedBox(height: 14), ErrorNotice(error!)],
              ],
            ),
          ),
        ]),
      ),
    );
  }

  Widget _currentCard(PayoutAccount a) => Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(color: AppColors.forest, borderRadius: context.corners.br),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('MONEY IS SENT TO', style: AppText.kicker(color: AppColors.brass, size: 8.5)),
          const SizedBox(height: 8),
          Text(a.summary, style: AppText.serif(size: 24, color: AppColors.cream)),
          const SizedBox(height: 4),
          Text(
            [a.accountTitle, if (a.bankName != null) a.bankName!].join(' · '),
            style: AppText.sans(size: 12, color: const Color(0xFFC7CFC3), weight: FontWeight.w400),
          ),
          if (a.onHold && a.usableFrom != null) ...[
            const SizedBox(height: 10),
            Text(
              'Safety hold until ${_when(a.usableFrom!)} — new details are not used straight away, '
              'so nobody can quietly redirect your money.',
              style: AppText.sans(size: 11, color: AppColors.brass, weight: FontWeight.w500, height: 1.4),
            ),
          ],
          if (!editing) ...[
            const SizedBox(height: 14),
            InkWell(
              onTap: () => setState(() => editing = true),
              child: const Kicker('CHANGE →', size: 9, color: AppColors.brass),
            ),
          ],
        ]),
      );

  List<Widget> _form(String hint) => [
        if (current != null) const SizedBox(height: 22),
        const FieldLabel('Where should we send it?'),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final (code, label, _) in _methods)
            ChoiceChip(
              label: Text(label),
              selected: method == code,
              onSelected: (_) => setState(() => method = code),
            ),
        ]),
        const SizedBox(height: 20),
        UnderlineField(
          label: 'Account title',
          hint: 'The name the account is registered in',
          controller: _title,
          error: fieldErrors['accountTitle'],
        ),
        const SizedBox(height: 18),
        UnderlineField(
          label: method == 'bank' ? 'IBAN' : 'Account number',
          hint: hint,
          controller: _number,
          keyboardType: method == 'bank' ? TextInputType.text : TextInputType.phone,
          error: fieldErrors['accountNumber'],
        ),
        if (current != null) ...[
          const SizedBox(height: 18),
          UnderlineField(
            label: 'Your password',
            hint: 'Needed to change where money goes',
            controller: _password,
            obscure: true,
            error: fieldErrors['password'],
          ),
        ],
        const SizedBox(height: 10),
        FieldHelp(current == null
            ? 'Check the number carefully — a payout sent to a wrong account cannot be pulled back.'
            : 'Your landowners are told when you change this, and the new account is used after a safety hold.'),
        const SizedBox(height: 18),
        PrimaryButton(label: 'Save payout details', height: 54, loading: saving, onTap: saving ? null : _save),
        if (current != null) ...[
          const SizedBox(height: 8),
          OutlineActionButton(
            label: 'Cancel',
            height: 46,
            color: AppColors.forest,
            borderColor: const Color(0xFFCFC7B6),
            onTap: saving ? null : () => setState(() => editing = false),
          ),
        ],
      ];

  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  String _when(DateTime d) =>
      '${d.day} ${_months[d.month - 1]}, ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}
