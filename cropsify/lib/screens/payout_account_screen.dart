import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/payout_model.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import '../widgets/common.dart' show showToast;
import '../widgets/manager_ui.dart';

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
    return MPage(
      title: 'Payout details',
      bottom: !loading && editing
          ? Row(children: [
              if (current != null) ...[
                Expanded(
                  child: MSecondaryButton(
                      label: 'Cancel', onTap: saving ? null : () => setState(() => editing = false)),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                flex: 2,
                child: MPrimaryButton(label: 'Save payout details', loading: saving, onTap: saving ? null : _save),
              ),
            ])
          : null,
      children: [
        if (loading)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: CircularProgressIndicator(strokeWidth: 2, color: MColors.forest),
            ),
          ),
        if (!loading && current != null) _currentCard(current!),
        if (!loading && current == null)
          Text(
            'When a landowner pays you through Cropsify, the money is sent here â€” salary, and expenses '
            'you paid from your own pocket.',
            style: MText.secondary(color: MColors.body),
          ),
        if (!loading && editing) _form(hint),
        if (error != null) MBanner(error!, kind: MBannerKind.error),
      ],
    );
  }

  IconData _methodIcon(String m) => m == 'bank' ? Icons.account_balance_outlined : Icons.smartphone;

  Widget _currentCard(PayoutAccount a) => MCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Money is sent to', style: MText.secondary()),
          const SizedBox(height: 10),
          Row(children: [
            MIconBadge(_methodIcon(a.method), tone: MTone.brass),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(a.summary, style: MText.body(weight: FontWeight.w600)),
                Text([a.accountTitle, if (a.bankName != null) a.bankName!].join(' Â· '), style: MText.secondary()),
              ]),
            ),
            if (!editing) MSecondaryButton(label: 'Change', compact: true, onTap: () => setState(() => editing = true)),
          ]),
          if (a.onHold && a.usableFrom != null) ...[
            const SizedBox(height: 12),
            MBanner(
              'Safety hold until ${_when(a.usableFrom!)} â€” new details are not used straight away, so nobody '
              'can quietly redirect your money.',
              kind: MBannerKind.warning,
              icon: Icons.shield_outlined,
            ),
          ],
        ]),
      );

  Widget _form(String hint) => MFormSection(
        title: 'Where should we send it?',
        children: [
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final (code, label, _) in _methods)
              MChoiceChip(
                label: label,
                selected: method == code,
                icon: _methodIcon(code),
                onTap: () => setState(() => method = code),
              ),
          ]),
          _field(_title, 'Account title', 'Name on the account', fieldErrors['accountTitle']),
          _field(_number, method == 'bank' ? 'IBAN' : 'Account number', hint, fieldErrors['accountNumber'],
              keyboard: method == 'bank' ? TextInputType.text : TextInputType.phone),
          if (current != null)
            _field(_password, 'Your password, to confirm', 'Password', fieldErrors['password'], obscure: true),
          MBanner(
            current == null
                ? 'Check the number carefully â€” a payout sent to a wrong account cannot be pulled back.'
                : 'Only you can change where your pay goes. Your landowners are told, and the new account is '
                    'used after a safety hold.',
            icon: Icons.shield_outlined,
          ),
        ],
      );

  Widget _field(TextEditingController c, String label, String hint, String? error,
          {TextInputType? keyboard, bool obscure = false}) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        MFieldLabel(label),
        TextField(
          controller: c,
          keyboardType: keyboard,
          obscureText: obscure,
          style: MText.body(),
          decoration: InputDecoration(hintText: hint, errorText: error, errorMaxLines: 3),
        ),
      ]);

  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  String _when(DateTime d) =>
      '${d.day} ${_months[d.month - 1]}, ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}
