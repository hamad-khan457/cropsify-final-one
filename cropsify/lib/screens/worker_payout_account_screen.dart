import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/payout_model.dart';
import '../data/models/wage_model.dart' show PendingPayoutCode;
import '../l10n/l10n.dart';
import '../manager_theme.dart';
import '../state/app_state.dart';
import '../widgets/common.dart' show showToast;
import '../widgets/manager_ui.dart';
import '../widgets/worker_ui.dart';

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "8 Dec, 6:02 PM" in the phone's time: when a changed account starts receiving money.
String payoutWhen(DateTime d) {
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  return '${d.day} ${_months[d.month - 1]}, $h:${d.minute.toString().padLeft(2, '0')} ${d.hour < 12 ? 'AM' : 'PM'}';
}

/// Where a worker's wages are sent (`/payouts/account`), in two steps:
///
///   1. the method, the name on the account and its number;
///   2. the 6-digit code the server texts to the worker's **own** phone.
///
/// Only step 2 saves anything, so a manager who knows the worker's password
/// still cannot point the wages at their own wallet without the worker's SIM.
/// With no SMS gateway set up (a development server) the server hands the code
/// back, and it is shown here plainly marked as a test code.
class WorkerPayoutAccountScreen extends StatefulWidget {
  const WorkerPayoutAccountScreen({super.key});

  @override
  State<WorkerPayoutAccountScreen> createState() => _WorkerPayoutAccountScreenState();
}

class _WorkerPayoutAccountScreenState extends State<WorkerPayoutAccountScreen> {
  static const _methods = ['jazzcash', 'easypaisa', 'bank'];

  final _title = TextEditingController();
  final _number = TextEditingController();
  final _code = TextEditingController();

  bool _loading = true;
  bool _busy = false;
  String? _loadError;
  PayoutAccount? _current;
  PendingPayoutCode? _pending;
  String _method = 'jazzcash';
  String? _titleError;
  String? _numberError;
  String? _codeError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _title.dispose();
    _number.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final mine = await context.read<AppState>().myWagePayments();
      if (!mounted) return;
      setState(() {
        _current = mine.account;
        _pending = mine.pending;
        if (mine.account != null && _methods.contains(mine.account!.method)) _method = mine.account!.method;
        if (_title.text.isEmpty && mine.account != null) _title.text = mine.account!.accountTitle;
        _loading = false;
      });
    } on AppException catch (e) {
      if (mounted) setState(() { _loadError = e.message; _loading = false; });
    } catch (e) {
      if (mounted) setState(() { _loadError = '$e'; _loading = false; });
    }
  }

  Future<void> _sendCode(AppLocalizations l) async {
    final title = _title.text.trim();
    final number = _number.text.replaceAll(' ', '').trim();
    setState(() {
      _titleError = title.length < 3 ? l.payoutNeedTitle : null;
      _numberError = number.length < 10 ? l.payoutNeedNumber : null;
    });
    if (_titleError != null || _numberError != null) return;

    setState(() => _busy = true);
    try {
      final pending = await context
          .read<AppState>()
          .startWorkerPayoutAccount(method: _method, accountTitle: title, accountNumber: number);
      if (!mounted) return;
      _code.clear();
      setState(() {
        _pending = pending;
        _codeError = null;
      });
    } on AppException catch (e) {
      if (!mounted) return;
      final t = e.errorFor('accountTitle');
      final n = e.errorFor('accountNumber');
      setState(() {
        _titleError = t;
        _numberError = n;
      });
      if (t == null && n == null) showToast(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirm(AppLocalizations l) async {
    final pending = _pending;
    if (pending == null) return;
    final code = _code.text.trim();
    if (!RegExp(r'^\d{6}$').hasMatch(code)) {
      setState(() => _codeError = l.payoutNeedCode);
      return;
    }
    setState(() {
      _busy = true;
      _codeError = null;
    });
    try {
      final account = await context.read<AppState>().verifyWorkerPayoutAccount(requestId: pending.id, code: code);
      if (!mounted) return;
      showToast(context, l.payoutSaved(account?.summary ?? '${pending.methodLabel} ${pending.masked}'));
      Navigator.of(context).pop(true);
    } on AppException catch (e) {
      if (mounted) setState(() => _codeError = e.errorFor('code') ?? e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _methodLabel(String m, AppLocalizations l) => switch (m) {
        'jazzcash' => 'JazzCash',
        'easypaisa' => 'Easypaisa',
        _ => l.payoutMethodBank,
      };

  IconData _methodIcon(String m) => m == 'bank' ? Icons.account_balance_outlined : Icons.phone_android_rounded;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final List<Widget> children;
    Widget? bottom;

    if (_loading) {
      children = const [
        Padding(
          padding: EdgeInsets.only(top: 60),
          child: Center(child: CircularProgressIndicator(color: MColors.forest)),
        ),
      ];
    } else if (_loadError != null) {
      children = [
        MEmptyState(
          icon: Icons.cloud_off_rounded,
          tone: MTone.clay,
          message: _loadError!,
          actions: [MPrimaryButton(label: l.settingsRetry, icon: Icons.refresh, compact: true, onTap: _load)],
        ),
      ];
    } else if (_pending != null) {
      children = _codeStep(l, _pending!);
      bottom = MPrimaryButton(label: l.payoutConfirm, icon: Icons.check_rounded, loading: _busy, onTap: () => _confirm(l));
    } else {
      children = _formStep(l);
      bottom = MPrimaryButton(label: l.payoutSendCode, icon: Icons.sms_outlined, loading: _busy, onTap: () => _sendCode(l));
    }

    return MPage(title: l.payoutScreenTitle, bottom: bottom, children: children);
  }

  List<Widget> _formStep(AppLocalizations l) => [
        if (_current != null) _CurrentAccount(account: _current!, label: l.payoutCurrent, holdText: _holdText(l)),
        MCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l.payoutChooseMethod, style: wStyle(l.payoutChooseMethod, MText.cardTitle())),
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final m in _methods)
                  MChoiceChip(
                    label: _methodLabel(m, l),
                    icon: _methodIcon(m),
                    selected: _method == m,
                    onTap: () => setState(() {
                      _method = m;
                      _numberError = null;
                    }),
                  ),
              ]),
              const SizedBox(height: 18),
              MTextField(
                controller: _title,
                label: l.payoutAccountTitle,
                hint: l.payoutAccountTitleHint,
                error: _titleError,
              ),
              const SizedBox(height: 14),
              MTextField(
                controller: _number,
                label: _method == 'bank' ? l.payoutNumberBank : l.payoutNumberWallet,
                hint: _method == 'bank' ? 'PK00 XXXX 0000 0000 0000 0000' : '03XX XXXXXXX',
                keyboardType: _method == 'bank' ? TextInputType.text : TextInputType.phone,
                error: _numberError,
              ),
            ],
          ),
        ),
        MBanner(l.payoutWhyCode, icon: Icons.lock_outline_rounded),
      ];

  List<Widget> _codeStep(AppLocalizations l, PendingPayoutCode p) => [
        MCard(
          child: Row(children: [
            const MIconBadge(Icons.sms_outlined, tone: MTone.brass, size: 48),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${p.methodLabel} ${p.masked}', style: MText.cardTitle()),
                const SizedBox(height: 4),
                Text(l.payoutCodeSentTo(p.sentTo ?? ''),
                    style: wStyle(l.payoutCodeSentTo(p.sentTo ?? ''), MText.secondary(color: MColors.body))),
              ]),
            ),
          ]),
        ),
        if (p.sandboxCode != null)
          MBanner(l.payoutTestCode(p.sandboxCode!), kind: MBannerKind.warning, icon: Icons.science_outlined),
        MCard(
          child: MTextField(
            controller: _code,
            label: l.payoutCodeLabel,
            hint: '000000',
            keyboardType: TextInputType.number,
            error: _codeError,
          ),
        ),
        Center(
          child: TextButton.icon(
            onPressed: _busy
                ? null
                : () => setState(() {
                      _pending = null;
                      _codeError = null;
                    }),
            icon: const Icon(Icons.edit_outlined, size: 18, color: MColors.forest),
            label: Text(l.payoutResend, style: wStyle(l.payoutResend, MText.button(color: MColors.forest, size: 14))),
          ),
        ),
      ];

  String? _holdText(AppLocalizations l) {
    final a = _current;
    if (a == null || !a.onHold || a.usableFrom == null) return null;
    return l.payoutCardOnHold(payoutWhen(a.usableFrom!));
  }
}

class _CurrentAccount extends StatelessWidget {
  final PayoutAccount account;
  final String label;
  final String? holdText;
  const _CurrentAccount({required this.account, required this.label, this.holdText});

  @override
  Widget build(BuildContext context) {
    return MCard(
      child: Row(children: [
        MIconBadge(account.method == 'bank' ? Icons.account_balance_outlined : Icons.phone_android_rounded, size: 44),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: wStyle(label, MText.secondary())),
            Text(account.summary, style: MText.cardTitle()),
            Text(account.accountTitle, style: wStyle(account.accountTitle, MText.secondary())),
            if (holdText != null) ...[
              const SizedBox(height: 6),
              MPill(holdText!, tone: MTone.amber, icon: Icons.schedule_rounded),
            ],
          ]),
        ),
      ]),
    );
  }
}

/// The wallet's card: where wages go now, or the way to add an account.
class WorkerPayoutCard extends StatefulWidget {
  const WorkerPayoutCard({super.key});

  @override
  State<WorkerPayoutCard> createState() => _WorkerPayoutCardState();
}

class _WorkerPayoutCardState extends State<WorkerPayoutCard> {
  PayoutAccount? _account;
  PendingPayoutCode? _pending;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final mine = await context.read<AppState>().myWagePayments();
      if (mounted) setState(() { _account = mine.account; _pending = mine.pending; _loaded = true; });
    } catch (_) {
      // Offline or not signed in: still offer the way to add an account.
      if (mounted) setState(() => _loaded = true);
    }
  }

  Future<void> _open() async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const WorkerPayoutAccountScreen()));
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final a = _account;
    final String line;
    final String action;
    if (_pending != null) {
      line = l.payoutCardPending;
      action = l.payoutCardEnterCode;
    } else if (a != null) {
      line = a.onHold && a.usableFrom != null ? l.payoutCardOnHold(payoutWhen(a.usableFrom!)) : a.accountTitle;
      action = l.payoutCardChange;
    } else {
      line = l.payoutCardNone;
      action = l.payoutCardAdd;
    }
    return MCard(
      onTap: _loaded ? _open : null,
      highlight: _loaded && a == null && _pending == null ? MColors.brass : null,
      child: Row(children: [
        MIconBadge(
          a == null ? Icons.add_card_rounded : (a.method == 'bank' ? Icons.account_balance_outlined : Icons.phone_android_rounded),
          tone: _pending != null ? MTone.amber : (a == null ? MTone.brass : MTone.leaf),
          size: 44,
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(a == null ? l.payoutCardTitle : a.summary,
                style: wStyle(a == null ? l.payoutCardTitle : a.summary, MText.body(weight: FontWeight.w600))),
            const SizedBox(height: 2),
            Text(line, style: wStyle(line, MText.secondary())),
          ]),
        ),
        const SizedBox(width: 10),
        MPill(action, tone: _pending != null ? MTone.amber : MTone.leaf),
      ]),
    );
  }
}
