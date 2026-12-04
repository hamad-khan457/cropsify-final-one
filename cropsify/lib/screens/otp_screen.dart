import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../data/api/app_exception.dart';
import '../data/models/registration_draft.dart';
import '../state/app_state.dart';
import 'change_email_screen.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'app_shell.dart';

class OtpScreen extends StatefulWidget {
  final String target;
  final String role;

  /// The submitted sign-up details. Present only when this screen was reached
  /// from registration -- changing the address means re-submitting them, so
  /// without a draft there is nothing to change and the option is hidden.
  final RegistrationDraft? draft;

  const OtpScreen({
    super.key,
    required this.target,
    this.role = 'Landowner',
    this.draft,
  });
  @override
  State<OtpScreen> createState() => _OtpScreenState();
}

class _OtpScreenState extends State<OtpScreen> {
  final codes = List.filled(6, '');
  final controllers = List.generate(6, (_) => TextEditingController());
  final nodes = List.generate(6, (_) => FocusNode());
  /// Mirrors OTP_EXPIRES_MINUTES on the server (3 minutes, SRS FR1.12).
  static const _window = 180;

  /// Total codes a user may receive per window: the automatic one at sign-up
  /// plus OTP_MAX_RESEND_ATTEMPTS on the server.
  static const _maxSends = 3;

  int timer = _window;
  String? err;

  /// Codes issued so far. Registration already sent one before this screen
  /// opened, so it starts at 1 rather than 0.
  int sends = 1;
  String note = '';
  bool loading = false;
  Timer? _t;

  /// The code was burned by too many wrong guesses. It cannot be used again
  /// even though its clock may still be running, so the countdown is stopped
  /// and only a resend can move things forward.
  bool exhausted = false;

  /// Editable copies -- the address can change without leaving this screen.
  late String target = widget.target;
  late RegistrationDraft? draft = widget.draft;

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
    if (exhausted) return; // dead code: nothing to type until a resend
    setState(() {
      codes[i] = v;
      err = null;
    });
    if (v.isNotEmpty && i < 5) nodes[i + 1].requestFocus();
  }

  Future<void> _resend() async {
    if (timer > 0 || loading) return;
    setState(() {
      loading = true;
      err = null;
    });
    try {
      await context.read<AppState>().resendOtp(target);
      if (!mounted) return;
      setState(() {
        timer = _window;
        sends++;
        exhausted = false;
        err = null;
        note = sends >= _maxSends
            ? 'A new code has been sent — this was your last one for now.'
            : 'A new code has been sent — $sends of $_maxSends.';
        for (final c in controllers) {
          c.clear();
        }
        codes.setAll(0, List.filled(6, ''));
      });
      _startTimer();
    } on AppException catch (e) {
      // The server owns the resend cap (OTP_MAX_RESEND_ATTEMPTS), so surface
      // its message rather than counting locally. This is a failure, so it
      // belongs in `err` -- leaving it as a note reads like a new code arrived,
      // and the timer must stay stopped rather than implying a fresh window.
      if (mounted) {
        setState(() {
          err = e.statusCode == 429
              ? '${e.message} The code was not resent — wait a moment and try again.'
              : e.message;
          note = '';
        });
      }
    } catch (e) {
      if (mounted) setState(() => err = 'Unexpected error: $e');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  /// Opens the dedicated change-email page. On success the new address is
  /// already registered and a fresh code is out, so this screen just retargets
  /// itself rather than sending the user back through the form.
  Future<void> _changeEmail() async {
    final current = draft;
    if (current == null) return;
    final updated = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => ChangeEmailScreen(draft: current)),
    );
    if (updated == null || !mounted) return;
    setState(() {
      target = updated;
      draft = current.withEmail(updated);
      exhausted = false;
      err = null;
      note = 'A new code has been sent to $updated.';
      timer = _window;
      sends = 1;
      for (final c in controllers) {
        c.clear();
      }
      codes.setAll(0, List.filled(6, ''));
    });
    _startTimer();
  }

  Future<void> _verify() async {
    final code = codes.join();
    if (code.length < 6) {
      setState(() => err = 'Please enter all six digits.');
      return;
    }

    setState(() {
      err = null;
      loading = true;
    });

    try {
      // Verifying also signs the user in -- the backend returns a token pair,
      // and AppState takes the role from the server, not from widget.role.
      await context.read<AppState>().verifyOtp(email: target, otp: code);
      if (!mounted) return;
      showToast(context, 'Account verified — welcome to Cropsify');
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const AppShell()),
        (route) => false,
      );
    } on AppException catch (e) {
      if (!mounted) return;
      final left = e.details['attemptsRemaining'] as int?;
      setState(() {
        err = e.message;
        if (e.code == 'OTP_ATTEMPTS_EXCEEDED') {
          // The code is dead. Stop the clock and drop the countdown note --
          // leaving "1 attempt(s) remaining" beside this message contradicts it.
          exhausted = true;
          note = '';
          timer = 0;
          _t?.cancel();
          for (final c in controllers) {
            c.clear();
          }
          codes.setAll(0, List.filled(6, ''));
        } else {
          note = left != null && left > 0 ? '$left attempt(s) remaining.' : '';
          // Clear the boxes so the next attempt is typed fresh rather than
          // edited over a rejected code.
          for (final c in controllers) {
            c.clear();
          }
          codes.setAll(0, List.filled(6, ''));
        }
      });
    } catch (e) {
      if (mounted) setState(() => err = 'Unexpected error: $e');
    } finally {
      if (mounted) setState(() => loading = false);
    }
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
                  Text('Confirm your email', style: AppText.serif(size: 34, height: 1.12)),
                  const SizedBox(height: 12),
                  Text.rich(
                    TextSpan(
                      style: AppText.sans(size: 13.5, color: AppColors.body, weight: FontWeight.w400, height: 1.6),
                      children: [
                        const TextSpan(text: 'A six-digit code was sent to '),
                        TextSpan(
                          text: target.isEmpty ? 'you@email.com' : target,
                          style: const TextStyle(color: AppColors.ink, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 34),
                  Row(
                    // Gaps sit between the boxes, so all six are the same size.
                    children: [
                      for (final (i, box) in List.generate(6, (i) {
                        final filled = codes[i].isNotEmpty;
                        return Expanded(
                          child: AspectRatio(
                            aspectRatio: .82,
                            // A soft tile per digit; the border lives on the tile
                            // (brass once focused or filled), not on the field.
                            child: ListenableBuilder(
                              listenable: nodes[i],
                              builder: (context, field) => Container(
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: filled ? AppColors.brassWash : Colors.transparent,
                                  border: Border.all(
                                      color: filled || nodes[i].hasFocus ? AppColors.brass : const Color(0xFFCFC7B6),
                                      width: 1.5),
                                  borderRadius: context.corners.br,
                                ),
                                child: field,
                              ),
                              child: TextField(
                                controller: controllers[i],
                                focusNode: nodes[i],
                                textAlign: TextAlign.center,
                                keyboardType: TextInputType.number,
                                maxLength: 1,
                                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                                style: AppText.serif(size: 26),
                                onChanged: (v) => _onChanged(i, v),
                                decoration: const InputDecoration(
                                  counterText: '',
                                  isDense: true,
                                  contentPadding: EdgeInsets.zero,
                                  border: InputBorder.none,
                                ),
                              ),
                            ),
                          ),
                        );
                      }).indexed) ...[if (i > 0) const SizedBox(width: 10), box],
                    ],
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
                            children: exhausted
                                ? [
                                    TextSpan(
                                        text: 'Code cancelled',
                                        style: AppText.sans(
                                            size: 12.5,
                                            color: AppColors.clay,
                                            weight: FontWeight.w600)),
                                  ]
                                : [
                                    const TextSpan(text: 'Expires in '),
                                    TextSpan(
                                        text: _mmss(timer),
                                        style: AppText.serif(
                                            size: 16,
                                            color: timer < 30 ? AppColors.clay : AppColors.ink)),
                                  ],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      TextButton(
                        onPressed: (timer > 0 && !exhausted) || loading || sends >= _maxSends
                            ? null
                            : _resend,
                        child: Text(
                          sends >= _maxSends
                              ? 'No codes left'
                              : (timer > 0 && !exhausted ? 'Resend code' : 'Resend now'),
                          style: AppText.kicker(
                              color: (timer > 0 && !exhausted) || sends >= _maxSends
                                  ? const Color(0xFFB6BBB0)
                                  : AppColors.brass,
                              size: 9.5),
                        ),
                      ),
                    ],
                  ),
                  if (note.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(note, style: AppText.sans(size: 11.5, color: AppColors.amber, weight: FontWeight.w400)),
                  ],
                  if (draft != null) ...[
                    const SizedBox(height: 20),
                    const ThinDivider(color: AppColors.line2),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Wrong address? The code goes to your email, so it '
                            'has to be right.',
                            style: AppText.sans(
                                size: 12,
                                color: AppColors.muted,
                                weight: FontWeight.w400,
                                height: 1.5),
                          ),
                        ),
                        const SizedBox(width: 12),
                        TextButton(
                          onPressed: loading ? null : _changeEmail,
                          style: TextButton.styleFrom(
                              padding: EdgeInsets.zero, minimumSize: const Size(0, 32)),
                          child: Text('Change email',
                              style: AppText.sans(
                                  size: 12.5,
                                  color: AppColors.brass,
                                  weight: FontWeight.w600)),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(34, 24, 34, 46),
              child: Column(
                children: [
                  PrimaryButton(
                    label: loading
                        ? 'Verifying'
                        : (exhausted ? 'Request a new code' : 'Verify and continue'),
                    loading: loading,
                    // A burned code can never succeed, so stop offering to try.
                    onTap: loading || exhausted ? null : _verify,
                    background: complete && !exhausted
                        ? AppColors.forest
                        : const Color(0xFF8C9A8F),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
