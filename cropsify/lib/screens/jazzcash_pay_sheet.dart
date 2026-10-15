import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../data/api/app_exception.dart';
import '../data/models/billing.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// Pay for Pro (or renew it) from a JazzCash mobile account.
///
/// The landowner gives their JazzCash number and the last six digits of their
/// CNIC; JazzCash then asks them on the phone to approve with their MPIN, and
/// this sheet waits for that. Neither value is kept on the phone or the server.
/// Pops with the result when the payment went through or is still pending; a
/// declined payment stays here with JazzCash's reason, so it can be retried.
Future<BillingPaymentResult?> showJazzCashPaySheet(BuildContext context, Billing billing) {
  return showModalBottomSheet<BillingPaymentResult>(
    context: context,
    backgroundColor: AppColors.paper,
    isScrollControlled: true,
    isDismissible: true,
    builder: (_) => _JazzCashPaySheet(billing: billing),
  );
}

class _JazzCashPaySheet extends StatefulWidget {
  final Billing billing;
  const _JazzCashPaySheet({required this.billing});

  @override
  State<_JazzCashPaySheet> createState() => _JazzCashPaySheetState();
}

class _JazzCashPaySheetState extends State<_JazzCashPaySheet> {
  final _mobile = TextEditingController();
  final _cnic = TextEditingController();
  bool _busy = false;
  String? _mobileError;
  String? _cnicError;
  String? _problem;

  @override
  void dispose() {
    _mobile.dispose();
    _cnic.dispose();
    super.dispose();
  }

  Future<void> _pay() async {
    setState(() {
      _busy = true;
      _mobileError = null;
      _cnicError = null;
      _problem = null;
    });
    final app = context.read<AppState>();
    try {
      final r = await app.payWithJazzCash(
        mobileNumber: _mobile.text.trim(),
        cnicLast6: _cnic.text.trim(),
      );
      if (!mounted) return;
      if (r.isFailed) {
        setState(() => _problem = r.message ?? 'JazzCash declined the payment. Nothing was charged.');
      } else if (r.status == null) {
        // The request never reached JazzCash: nothing to wait for.
        setState(() => _problem = 'The payment was not sent. Please try again.');
      } else {
        Navigator.pop(context, r);
      }
    } on AppException catch (e) {
      if (!mounted) return;
      setState(() {
        _mobileError = e.errorFor('mobileNumber');
        _cnicError = e.errorFor('cnicLast6');
        if (_mobileError == null && _cnicError == null) {
          _problem = e.isNetwork ? 'No connection — try again when online.' : e.message;
        }
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _pkr(int n) {
    final s = n.toString();
    final buf = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
      buf.write(s[i]);
    }
    return 'PKR $buf';
  }

  @override
  Widget build(BuildContext context) {
    final b = widget.billing;
    final renewing = b.isPaid;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(22, 20, 22, 16 + MediaQuery.of(context).viewInsets.bottom),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Kicker('JazzCash', color: AppColors.brass, size: 8.5, track: .18),
              const SizedBox(height: 6),
              Text(renewing ? 'Renew Cropsify Pro' : 'Upgrade to Pro', style: AppText.serif(size: 24)),
              const SizedBox(height: 6),
              Text(
                '${_pkr(b.proPricePkr)} for ${b.proPeriodDays} days'
                '${renewing ? ', added after your current end date' : ''}. '
                'Pro does not renew by itself.',
                style: AppText.sans(size: 12.5, color: AppColors.body, weight: FontWeight.w400, height: 1.5),
              ),
              const SizedBox(height: 18),
              UnderlineField(
                label: 'JazzCash mobile number',
                hint: '03XX XXXXXXX',
                controller: _mobile,
                keyboardType: TextInputType.phone,
                error: _mobileError,
              ),
              const SizedBox(height: 16),
              UnderlineField(
                label: 'Last 6 digits of your CNIC',
                hint: '123456',
                controller: _cnic,
                keyboardType: TextInputType.number,
                error: _cnicError,
              ),
              if (_problem != null) ...[
                const SizedBox(height: 14),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.amberWash,
                    border: Border.all(color: AppColors.amber.withOpacity(.4)),
                  ),
                  child: Text(_problem!,
                      style: AppText.sans(size: 12, color: AppColors.ink, weight: FontWeight.w500, height: 1.5)),
                ),
              ],
              const SizedBox(height: 20),
              PrimaryButton(
                label: 'Pay ${_pkr(b.proPricePkr)}',
                height: 54,
                loading: _busy,
                onTap: _busy ? null : _pay,
              ),
              const SizedBox(height: 10),
              Text(
                _busy
                    ? 'Approve ${_pkr(b.proPricePkr)} on your phone with your JazzCash MPIN. '
                        'Keep this screen open.'
                    : 'JazzCash will ask you to approve the payment with your MPIN. '
                        'Cropsify never sees your MPIN and does not keep your CNIC.',
                style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400, height: 1.5),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
