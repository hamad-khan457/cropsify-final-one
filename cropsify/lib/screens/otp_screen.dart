import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'app_shell.dart';

class OtpScreen extends StatefulWidget {
  final String target;
  final String role;
  const OtpScreen({super.key, required this.target, this.role = 'Landowner'});
  @override
  State<OtpScreen> createState() => _OtpScreenState();
}

class _OtpScreenState extends State<OtpScreen> {
  final codes = List.filled(6, '');
  final controllers = List.generate(6, (_) => TextEditingController());
  final nodes = List.generate(6, (_) => FocusNode());
  int timer = 180;
  String? err;
  int resends = 0;
  String note = '';
  Timer? _t;

  @override
  void initState() {
    super.initState();
    _startTimer();
  }

  void _startTimer() {
    _t?.cancel();
    _t = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return;
      if (timer > 0) {
        setState(() => timer--);
      }
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    for (final c in controllers) {
      c.dispose();
    }
    for (final n in nodes) {
      n.dispose();
    }
    super.dispose();
  }

  String _mmss(int t) {
    final m = t ~/ 60, ss = t % 60;
    return '$m:${ss < 10 ? '0' : ''}$ss';
  }

  void _onChanged(int i, String v) {
    setState(() {
      codes[i] = v;
      err = null;
    });
    if (v.isNotEmpty && i < 5) nodes[i + 1].requestFocus();
  }

  void _resend() {
    if (timer > 0) return;
    if (resends >= 3) {
      setState(() => note = 'Maximum resend attempts reached. Try again later.');
      return;
    }
    setState(() {
      timer = 180;
      resends++;
      note = 'A new code has been sent — attempt $resends of 3.';
      for (final c in controllers) {
        c.clear();
      }
      codes.setAll(0, List.filled(6, ''));
    });
    _startTimer();
  }

  void _verify() {
    final code = codes.join();
    if (code.length < 6) {
      setState(() => err = 'Please enter all six digits.');
      return;
    }
    if (code != '123456') {
      setState(() => err = 'That code is incorrect. Check and try again.');
      return;
    }
    context.read<AppState>().setRole(widget.role.toLowerCase());
    showToast(context, 'Account verified — welcome to Cropsify');
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const AppShell()),
      (route) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final complete = codes.join().length == 6;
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
              child: ListView(
                padding: const EdgeInsets.fromLTRB(34, 34, 34, 0),
                children: [
                  Kicker('Verification', color: AppColors.brass, size: 9.5),
                  const SizedBox(height: 10),
                  Text('Confirm your number', style: AppText.serif(size: 34, height: 1.12)),
                  const SizedBox(height: 12),
                  Text.rich(
                    TextSpan(
                      style: AppText.sans(size: 13.5, color: AppColors.body, weight: FontWeight.w400, height: 1.6),
                      children: [
                        const TextSpan(text: 'A six-digit code was sent to '),
                        TextSpan(
                          text: widget.target.isEmpty ? '03xx-xxxxxxx' : widget.target,
                          style: const TextStyle(color: AppColors.ink, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 34),
                  Row(
                    children: List.generate(6, (i) {
                      final filled = codes[i].isNotEmpty;
                      return Expanded(
                        child: Padding(
                          padding: EdgeInsets.only(right: i < 5 ? 10 : 0),
                          child: AspectRatio(
                            aspectRatio: .82,
                            child: Container(
                              color: filled ? AppColors.brassWash : Colors.transparent,
                              child: TextField(
                                controller: controllers[i],
                                focusNode: nodes[i],
                                textAlign: TextAlign.center,
                                keyboardType: TextInputType.number,
                                maxLength: 1,
                                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                                style: AppText.serif(size: 26),
                                onChanged: (v) => _onChanged(i, v),
                                decoration: InputDecoration(
                                  counterText: '',
                                  border: UnderlineInputBorder(borderSide: BorderSide(color: filled ? AppColors.brass : const Color(0xFFCFC7B6), width: 1.5)),
                                  enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: filled ? AppColors.brass : const Color(0xFFCFC7B6), width: 1.5)),
                                  focusedBorder: const UnderlineInputBorder(borderSide: BorderSide(color: AppColors.brass, width: 1.5)),
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    }),
                  ),
                  if (err != null) ...[
                    const SizedBox(height: 16),
                    Text(err!, style: AppText.sans(size: 12, color: AppColors.clay, weight: FontWeight.w500)),
                  ],
                  const SizedBox(height: 28),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: Text.rich(
                          TextSpan(
                            style: AppText.sans(size: 12.5, color: AppColors.muted, weight: FontWeight.w400),
                            children: [
                              const TextSpan(text: 'Expires in '),
                              TextSpan(text: _mmss(timer), style: AppText.serif(size: 16, color: timer < 30 ? AppColors.clay : AppColors.ink)),
                            ],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      TextButton(
                        onPressed: timer > 0 ? null : _resend,
                        child: Text(
                          timer > 0 ? 'Resend code' : 'Resend now',
                          style: AppText.kicker(color: timer > 0 ? const Color(0xFFB6BBB0) : AppColors.brass, size: 9.5),
                        ),
                      ),
                    ],
                  ),
                  if (note.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(note, style: AppText.sans(size: 11.5, color: AppColors.amber, weight: FontWeight.w400)),
                  ],
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(34, 24, 34, 46),
              child: Column(
                children: [
                  PrimaryButton(label: 'Verify and continue', onTap: _verify, background: complete ? AppColors.forest : const Color(0xFF8C9A8F)),
                  const SizedBox(height: 16),
                  Text('Demo code — 123456', style: AppText.sans(size: 11, color: AppColors.faint, weight: FontWeight.w400)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
