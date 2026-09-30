import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../data/api/app_exception.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

class ThreadScreen extends StatefulWidget {
  final ThreadInfo thread;
  const ThreadScreen({super.key, required this.thread});
  @override
  State<ThreadScreen> createState() => _ThreadScreenState();
}

class _ThreadScreenState extends State<ThreadScreen> {
  final input = TextEditingController();
  final scroll = ScrollController();
  bool recording = false;

  /// The thread being shown. Starts as the row from the list — which carries no
  /// messages, only a preview of the last one — and is replaced by the full
  /// conversation once it loads.
  late ThreadInfo thread = widget.thread;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  /// Fetch the conversation. Opening it also marks the other side's messages
  /// read, server-side, so the badge clears without a second call.
  Future<void> _load() async {
    if (!mounted) return;
    setState(() => _loading = true);
    try {
      final full = await context.read<AppState>().openThread(thread.id);
      if (mounted) setState(() => thread = full);
    } on AppException catch (e) {
      if (mounted) showToast(context, e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
      _scrollToEnd();
    }
  }

  @override
  void dispose() {
    input.dispose();
    scroll.dispose();
    super.dispose();
  }

  void _send() {
    final t = input.text;
    if (t.trim().isEmpty) return;
    // Failure puts the bubble back and surfaces why.
    context.read<AppState>().sendThreadMessage(thread, t).catchError((e) {
      if (mounted && e is AppException) showToast(context, e.message);
    });
    input.clear();
    Future.delayed(const Duration(milliseconds: 60), () {
      if (scroll.hasClients) scroll.animateTo(scroll.position.maxScrollExtent, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
    });
  }

  void _scrollToEnd() {
    Future.delayed(const Duration(milliseconds: 60), () {
      if (scroll.hasClients) {
        scroll.animateTo(scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
      }
    });
  }

  /// First tap arms recording, second tap sends the voice note — mirroring the
  /// mock's single mic control.
  void _toggleVoice() {
    if (!recording) {
      setState(() => recording = true);
      return;
    }
    context.read<AppState>().sendThreadVoiceNote(thread);
    setState(() => recording = false);
    _scrollToEnd();
  }

  @override
  Widget build(BuildContext context) {
    context.watch<AppState>();
    final t = widget.thread;
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 4, 22, 14),
              child: Row(
                children: [
                  BackSquareButton(onTap: () => Navigator.of(context).maybePop()),
                  const SizedBox(width: 13),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(t.name, style: AppText.serif(size: 20, height: 1.1)),
                        const SizedBox(height: 3),
                        Kicker(t.sub, size: 8.5, track: .14),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const ThinDivider(),
            Expanded(
              // A spinner only while the conversation is still arriving and
              // there is nothing to show. Once anything has loaded, a refresh
              // must not blank out what the user is reading.
              child: _loading && t.messages.isEmpty
                  ? const Center(
                      child: SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: AppColors.forest),
                      ),
                    )
                  : ListView.builder(
                controller: scroll,
                padding: const EdgeInsets.fromLTRB(22, 20, 22, 20),
                itemCount: t.messages.length,
                itemBuilder: (context, i) {
                  final m = t.messages[i];
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: Align(
                      alignment: m.me ? Alignment.centerRight : Alignment.centerLeft,
                      child: ConstrainedBox(
                        // `max-width:80%` of the 22px-inset column.
                        constraints: BoxConstraints(
                            maxWidth: (MediaQuery.of(context).size.width - 44) * .8),
                        child: Container(
                          padding: m.voice
                              ? const EdgeInsets.symmetric(horizontal: 14, vertical: 11)
                              : const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
                          decoration: BoxDecoration(
                            color: m.me ? AppColors.forest : AppColors.card,
                            border: Border.all(color: m.me ? AppColors.forest : AppColors.line),
                            borderRadius: BorderRadius.circular(3),
                          ),
                          child: m.voice
                              ? _VoiceNote(dur: m.dur, wave: m.me ? AppColors.cream : AppColors.brass, color: m.me ? AppColors.cream : AppColors.ink)
                              : Text(m.text, style: AppText.sans(size: 13.5, color: m.me ? AppColors.cream : AppColors.ink, weight: FontWeight.w400, height: 1.55)),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            if (recording)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
                decoration: const BoxDecoration(
                  color: AppColors.clayWash,
                  border: Border(top: BorderSide(color: Color(0xFFE4CFC8))),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: const BoxDecoration(shape: BoxShape.circle, color: AppColors.clay),
                    ),
                    const SizedBox(width: 10),
                    Text('Recording… tap the mic to send',
                        style: AppText.sans(size: 12, color: AppColors.clay, weight: FontWeight.w600)),
                  ],
                ),
              ),
            Container(
              padding: const EdgeInsets.fromLTRB(22, 14, 22, 30),
              decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.ink))),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: input,
                      onSubmitted: (_) => _send(),
                      style: AppText.sans(size: 14, weight: FontWeight.w400),
                      decoration: InputDecoration(
                        isDense: true,
                        border: InputBorder.none,
                        hintText: 'Write a message…',
                        hintStyle: AppText.sans(size: 14, color: AppColors.faint, weight: FontWeight.w400),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  InkWell(
                    onTap: _toggleVoice,
                    child: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: recording ? AppColors.clayWash : Colors.transparent,
                        border: Border.all(color: recording ? AppColors.clay : AppColors.forest),
                      ),
                      child: Icon(Icons.mic_none,
                          size: 16, color: recording ? AppColors.clay : AppColors.forest),
                    ),
                  ),
                  const SizedBox(width: 12),
                  InkWell(
                    onTap: _send,
                    child: Container(
                      width: 40,
                      height: 40,
                      decoration: const BoxDecoration(shape: BoxShape.circle, color: AppColors.forest),
                      child: const Icon(Icons.arrow_forward, size: 15, color: AppColors.cream),
                    ),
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

/// The play glyph, eight-bar waveform and duration inside a voice bubble.
class _VoiceNote extends StatelessWidget {
  final String dur;
  final Color wave;
  final Color color;
  const _VoiceNote({required this.dur, required this.wave, required this.color});

  static const _bars = [7.0, 14.0, 20.0, 11.0, 16.0, 8.0, 13.0, 6.0];

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.play_arrow, size: 15, color: wave),
        const SizedBox(width: 11),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < _bars.length; i++) ...[
              if (i > 0) const SizedBox(width: 2.5),
              Container(
                width: 2,
                height: _bars[i],
                decoration: BoxDecoration(color: wave, borderRadius: BorderRadius.circular(2)),
              ),
            ],
          ],
        ),
        const SizedBox(width: 11),
        Text(dur,
            style: AppText.sans(
                size: 11, color: color.withOpacity(.85), weight: FontWeight.w500)),
      ],
    );
  }
}
