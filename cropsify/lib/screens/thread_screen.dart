import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:record/record.dart';

import '../data/api/app_exception.dart';
import '../data/models/farm_models.dart' show MessageModel;
import '../l10n/l10n.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/report_sheet.dart';
import '../widgets/voice_message.dart';

/// One conversation: text and voice messages between two people about one
/// parcel (landowner ↔ manager, or manager ↔ worker).
///
/// New messages appear by themselves: the server pushes them over the live
/// socket the moment they are sent ([AppState.messageArrivals]). If the socket
/// is down — no signal, or a backend without it — the screen falls back to
/// re-reading the conversation every few seconds until it is back.
///
/// Voice: tap the mic to start recording, then send or discard. Recordings are
/// .m4a (AAC), uploaded as an attachment and sent with their length.
class ThreadScreen extends StatefulWidget {
  final ThreadInfo thread;
  const ThreadScreen({super.key, required this.thread});
  @override
  State<ThreadScreen> createState() => _ThreadScreenState();
}

class _ThreadScreenState extends State<ThreadScreen> with WidgetsBindingObserver {
  static const _refreshEvery = Duration(seconds: 5);
  static const _maxRecording = Duration(minutes: 5);

  final input = TextEditingController();
  final scroll = ScrollController();
  final _recorder = AudioRecorder();

  /// The thread being shown. Starts as the row from the list — which carries no
  /// messages, only a preview of the last one — and is replaced by the full
  /// conversation once it loads.
  late ThreadInfo thread = widget.thread;
  bool _loading = false;
  Timer? _refresh;
  bool _foreground = true;
  late final AppState _app;
  StreamSubscription<MessageModel>? _arrivals;
  StreamSubscription<void>? _resynced;

  // Recording
  bool _recording = false;
  DateTime? _recordStart;
  Duration _recorded = Duration.zero;
  Timer? _recordTick;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load(scrollToEnd: true));
    _app = context.read<AppState>()..viewingThread(thread.id);
    _arrivals = _app.messageArrivals.listen(_onArrival);
    _resynced = _app.messagesResynced.listen((_) => _load(quiet: true));
    // Only while live delivery is down.
    _refresh = Timer.periodic(_refreshEvery, (_) {
      if (_foreground && !_loading && !_app.messagesLive) _load(quiet: true);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _refresh?.cancel();
    _arrivals?.cancel();
    _resynced?.cancel();
    _app.leftThread(thread.id);
    _recordTick?.cancel();
    _recorder.dispose();
    input.dispose();
    scroll.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) _load(quiet: true);
    // Leaving the app mid-recording keeps nothing half-made.
    if (!_foreground && _recording) _discardRecording();
  }

  /// Fetch the conversation. Opening it also marks the other side's messages
  /// read, server-side, so the badge clears without a second call.
  Future<void> _load({bool quiet = false, bool scrollToEnd = false}) async {
    if (!mounted) return;
    final before = thread.messages.length;
    if (!quiet) setState(() => _loading = true);
    try {
      final full = await context.read<AppState>().openThread(thread.id);
      if (!mounted) return;
      // Keep anything still on its way from this phone. Queued (offline)
      // messages already come back from openThread, so only in-flight ones.
      final sending = thread.messages.where((m) => m.sending && m.outboxId == null).toList();
      setState(() => thread = ThreadInfo(
            id: thread.id,
            name: widget.thread.name,
            sub: widget.thread.sub,
            initials: widget.thread.initials,
            role: widget.thread.role,
            messages: [...full.messages, ...sending],
          ));
      if (scrollToEnd || thread.messages.length > before) _scrollToEnd();
    } on AppException catch (e) {
      if (mounted && !quiet) showToast(context, e.message);
    } finally {
      if (mounted && !quiet) setState(() => _loading = false);
    }
  }

  /// A message pushed live. Added as it is: AppState marks it read, since it
  /// arrived while this conversation was on screen.
  void _onArrival(MessageModel m) {
    if (!mounted || m.threadId != thread.id) return;
    if (thread.messages.any((b) => b.id == m.id)) return;
    setState(() => thread.messages.add(m.toChatBubble(_app.user?.id)));
    _scrollToEnd();
  }

  void _send() {
    final t = input.text;
    if (t.trim().isEmpty) return;
    // Failure puts the bubble back and surfaces why.
    context.read<AppState>().sendThreadMessage(thread, t).catchError((e) {
      if (mounted && e is AppException) showToast(context, e.message);
    });
    input.clear();
    setState(() {});
    _scrollToEnd();
  }

  void _scrollToEnd() {
    Future.delayed(const Duration(milliseconds: 60), () {
      if (scroll.hasClients) {
        scroll.animateTo(scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
      }
    });
  }

  // ── Voice ────────────────────────────────────────────────────────────────

  Future<void> _startRecording() async {
    try {
      if (!await _recorder.hasPermission()) {
        if (mounted) showToast(context, 'Allow the microphone to send voice messages');
        return;
      }
      final dir = await getTemporaryDirectory();
      final path = '${dir.path}/voice_out_${DateTime.now().millisecondsSinceEpoch}.m4a';
      // Mono AAC at 64 kbps: clear speech at about 0.5 MB a minute.
      await _recorder.start(
        const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 64000, sampleRate: 44100, numChannels: 1),
        path: path,
      );
      _recordStart = DateTime.now();
      _recordTick = Timer.periodic(const Duration(milliseconds: 200), (_) {
        if (!mounted || _recordStart == null) return;
        final elapsed = DateTime.now().difference(_recordStart!);
        setState(() => _recorded = elapsed);
        if (elapsed >= _maxRecording) _sendRecording();
      });
      setState(() {
        _recording = true;
        _recorded = Duration.zero;
      });
    } catch (_) {
      if (mounted) showToast(context, 'Could not start recording');
    }
  }

  Future<void> _sendRecording() async {
    _recordTick?.cancel();
    final start = _recordStart;
    _recordStart = null;
    final path = await _recorder.stop();
    if (!mounted) return;
    setState(() => _recording = false);
    if (path == null || start == null) return;

    final durationMs = DateTime.now().difference(start).inMilliseconds;
    if (durationMs < 700) {
      showToast(context, 'Hold on a little longer — that was too short to send');
      _deleteQuietly(path);
      return;
    }
    _scrollToEnd();
    try {
      await context.read<AppState>().sendThreadVoice(thread, path, durationMs);
    } on AppException catch (e) {
      if (mounted) showToast(context, e.message);
    } finally {
      _deleteQuietly(path);
    }
  }

  Future<void> _discardRecording() async {
    _recordTick?.cancel();
    _recordStart = null;
    try {
      await _recorder.cancel(); // also deletes the file
    } catch (_) {}
    if (mounted) setState(() => _recording = false);
  }

  void _deleteQuietly(String path) {
    try {
      File(path).deleteSync();
    } catch (_) {}
  }

  // ── UI ───────────────────────────────────────────────────────────────────

  static String _roleLabel(String role) => switch (role) {
        'landowner' => 'Landowner',
        'manager' => 'Manager',
        'worker' => 'Worker',
        _ => '',
      };

  @override
  Widget build(BuildContext context) {
    context.watch<AppState>();
    final t = thread;
    final role = _roleLabel(widget.thread.role);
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
                        Text(widget.thread.name, style: AppText.serif(size: 20, height: 1.1)),
                        const SizedBox(height: 3),
                        Kicker(role.isEmpty ? widget.thread.sub : '$role · ${widget.thread.sub}',
                            size: 8.5, track: .14),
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
                        child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.forest),
                      ),
                    )
                  : t.messages.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(30),
                            child: Text(
                              'No messages yet. Say hello — or hold a quick voice note.',
                              textAlign: TextAlign.center,
                              style: AppText.sans(size: 12.5, color: AppColors.faint, weight: FontWeight.w400),
                            ),
                          ),
                        )
                      : ListView.builder(
                          controller: scroll,
                          padding: const EdgeInsets.fromLTRB(22, 20, 22, 20),
                          itemCount: t.messages.length,
                          itemBuilder: (context, i) => _bubble(t.messages[i]),
                        ),
            ),
            if (_recording) _recordingBar() else _composer(),
          ],
        ),
      ),
    );
  }

  Widget _bubble(ChatBubble m) {
    final fg = m.me ? AppColors.cream : AppColors.ink;
    final l = AppLocalizations.of(context);
    // Someone else's message, already on the server and not already hidden,
    // can be reported with a long press (FE-2).
    final reportable = !m.me && !m.hidden && m.id != null;
    return GestureDetector(
      onLongPress: reportable ? () => showReportSheet(context, target: ReportTarget.message, entityId: m.id!) : null,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Align(
          alignment: m.me ? Alignment.centerRight : Alignment.centerLeft,
          child: ConstrainedBox(
            // `max-width:80%` of the 22px-inset column.
            constraints: BoxConstraints(maxWidth: (MediaQuery.of(context).size.width - 44) * .8),
            child: Opacity(
              opacity: m.sending ? .7 : 1,
              child: Container(
                padding: m.voice
                    ? const EdgeInsets.symmetric(horizontal: 10, vertical: 8)
                    : const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
                decoration: BoxDecoration(
                  color: m.me ? AppColors.forest : AppColors.card,
                  border: Border.all(color: m.me ? AppColors.forest : AppColors.line),
                  borderRadius: BorderRadius.circular(3),
                ),
                child: Column(
                  crossAxisAlignment: m.me ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (m.hidden)
                      Text(l.moderationHiddenMessage,
                          style: AppText.sans(size: 13, color: fg.withOpacity(.6), weight: FontWeight.w400)
                              .copyWith(fontStyle: FontStyle.italic))
                    else if (m.voice)
                      VoiceMessage(bubble: m, tint: m.me ? AppColors.cream : AppColors.brass, text: fg)
                    else
                      Text(m.text, style: AppText.sans(size: 13.5, color: fg, weight: FontWeight.w400, height: 1.55)),
                    if (m.at != null) ...[
                      const SizedBox(height: 4),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (m.outboxId != null) ...[
                            Icon(Icons.schedule, size: 11, color: fg.withOpacity(.7)),
                            const SizedBox(width: 4),
                          ],
                          Text(m.outboxId != null ? '${_time(m.at!)} · waiting for signal' : _time(m.at!),
                              style: AppText.sans(size: 9.5, color: fg.withOpacity(.6), weight: FontWeight.w500)),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _composer() {
    final hasText = input.text.trim().isNotEmpty;
    return Container(
      padding: const EdgeInsets.fromLTRB(22, 14, 22, 30),
      decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.ink))),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: input,
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _send(),
              minLines: 1,
              maxLines: 4,
              textCapitalization: TextCapitalization.sentences,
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
          // Text typed → send it; nothing typed → record a voice message.
          InkWell(
            onTap: hasText ? _send : _startRecording,
            customBorder: const CircleBorder(),
            child: Container(
              width: 44,
              height: 44,
              decoration: const BoxDecoration(shape: BoxShape.circle, color: AppColors.forest),
              child: Icon(hasText ? Icons.arrow_forward : Icons.mic_none, size: 18, color: AppColors.cream),
            ),
          ),
        ],
      ),
    );
  }

  Widget _recordingBar() {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 22, 30),
      decoration: const BoxDecoration(
        color: AppColors.clayWash,
        border: Border(top: BorderSide(color: Color(0xFFE4CFC8))),
      ),
      child: Row(
        children: [
          IconButton(
            onPressed: _discardRecording,
            tooltip: 'Discard',
            icon: const Icon(Icons.delete_outline, color: AppColors.clay),
          ),
          Container(
            width: 9,
            height: 9,
            decoration: const BoxDecoration(shape: BoxShape.circle, color: AppColors.clay),
          ),
          const SizedBox(width: 10),
          Text('Recording  ${formatVoiceDuration(_recorded.inMilliseconds)}',
              style: AppText.sans(size: 13, color: AppColors.clay, weight: FontWeight.w600)),
          const Spacer(),
          InkWell(
            onTap: _sendRecording,
            customBorder: const CircleBorder(),
            child: Container(
              width: 44,
              height: 44,
              decoration: const BoxDecoration(shape: BoxShape.circle, color: AppColors.forest),
              child: const Icon(Icons.send, size: 17, color: AppColors.cream),
            ),
          ),
        ],
      ),
    );
  }

  static String _time(DateTime at) {
    final l = at.toLocal();
    final now = DateTime.now();
    final hh = l.hour % 12 == 0 ? 12 : l.hour % 12;
    final clock = '$hh:${l.minute.toString().padLeft(2, '0')} ${l.hour < 12 ? 'AM' : 'PM'}';
    final today = l.year == now.year && l.month == now.month && l.day == now.day;
    return today ? clock : '${l.day}/${l.month} $clock';
  }
}
