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
import '../manager_theme.dart';
import '../widgets/common.dart' show showToast, styleFor;
import '../widgets/manager_ui.dart';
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
        if (mounted) showToast(context, AppLocalizations.of(context).chatAllowMic);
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
      if (mounted) showToast(context, AppLocalizations.of(context).chatCouldNotRecord);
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
      showToast(context, AppLocalizations.of(context).chatTooShort);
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

  static String _roleLabel(AppLocalizations l, String role) => switch (role) {
        'landowner' => l.msgRoleLandowner,
        'manager' => l.msgRoleManager,
        'worker' => l.msgRoleWorker,
        _ => '',
      };

  @override
  Widget build(BuildContext context) {
    context.watch<AppState>();
    final t = thread;
    final role = _roleLabel(AppLocalizations.of(context), widget.thread.role);
    return Scaffold(
      backgroundColor: MColors.page,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(MShape.gutter, 8, MShape.gutter, 8),
              child: Row(
                children: [
                  MIconButton(
                    icon: Icons.arrow_back_rounded,
                    tooltip: AppLocalizations.of(context).chatBack,
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
                  const SizedBox(width: 10),
                  MAvatar(widget.thread.initials, size: 42),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(widget.thread.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: styleFor(widget.thread.name, MText.cardTitle(), minUrdu: 15, height: 1.4)),
                        Text(role.isEmpty ? widget.thread.sub : '$role · ${widget.thread.sub}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: styleFor(widget.thread.sub, MText.pill(color: MColors.muted, weight: FontWeight.w400),
                                minUrdu: 11, height: 1.4)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              // A spinner only while the conversation is still arriving and
              // there is nothing to show. Once anything has loaded, a refresh
              // must not blank out what the user is reading.
              child: _loading && t.messages.isEmpty
                  ? const Center(
                      child: SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2.2, color: MColors.forest),
                      ),
                    )
                  : t.messages.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(MShape.gutter),
                            child: MEmptyState(
                              icon: Icons.chat_bubble_outline_rounded,
                              compact: true,
                              message: AppLocalizations.of(context).chatEmpty,
                            ),
                          ),
                        )
                      : ListView.builder(
                          controller: scroll,
                          padding: const EdgeInsets.fromLTRB(MShape.gutter, 12, MShape.gutter, 12),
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
    final fg = m.me ? Colors.white : MColors.ink;
    final l = AppLocalizations.of(context);
    // Someone else's message, already on the server and not already hidden,
    // can be reported with a long press (FE-2).
    final reportable = !m.me && !m.hidden && m.id != null;
    const r = Radius.circular(20);
    return GestureDetector(
      onLongPress: reportable ? () => showReportSheet(context, target: ReportTarget.message, entityId: m.id!) : null,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Align(
          alignment: m.me ? Alignment.centerRight : Alignment.centerLeft,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: (MediaQuery.of(context).size.width - 32) * .8),
            child: Opacity(
              opacity: m.sending ? .7 : 1,
              child: Container(
                padding: m.voice
                    ? const EdgeInsets.symmetric(horizontal: 10, vertical: 8)
                    : const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: m.me ? MColors.forest : MColors.card,
                  // A chat-bubble shape: the corner nearest the sender is tight.
                  borderRadius: BorderRadius.only(
                    topLeft: r,
                    topRight: r,
                    bottomLeft: m.me ? r : const Radius.circular(6),
                    bottomRight: m.me ? const Radius.circular(6) : r,
                  ),
                  boxShadow: m.me ? null : MShape.iconButtonShadow,
                ),
                child: Column(
                  crossAxisAlignment: m.me ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (m.hidden)
                      Text(l.moderationHiddenMessage,
                          style: styleFor(l.moderationHiddenMessage, MText.body(color: fg.withOpacity(.7)), minUrdu: 13)
                              .copyWith(fontStyle: FontStyle.italic))
                    else if (m.voice)
                      VoiceMessage(bubble: m, tint: m.me ? Colors.white : MColors.forest, text: fg)
                    else
                      Text(m.text, style: styleFor(m.text, MText.body(color: fg).copyWith(fontSize: 14.5), minUrdu: 14)),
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
                              style: MText.pill(color: fg.withOpacity(.65), weight: FontWeight.w400).copyWith(fontSize: 10.5)),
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
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
      child: Container(
        padding: const EdgeInsetsDirectional.fromSTEB(18, 6, 6, 6),
        decoration: BoxDecoration(color: MColors.card, borderRadius: MShape.r(28), boxShadow: MShape.navShadow),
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
                style: styleFor(input.text, MText.body(), minUrdu: 15),
                cursorColor: MColors.forest,
                decoration: InputDecoration(
                  isDense: true,
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  hintText: AppLocalizations.of(context).chatWriteHint,
                  hintStyle: styleFor(AppLocalizations.of(context).chatWriteHint, MText.body(color: MColors.muted), minUrdu: 15),
                ),
              ),
            ),
            const SizedBox(width: 8),
            // Text typed → send it; nothing typed → record a voice message.
            MIconButton(
              icon: hasText ? Icons.send_rounded : Icons.mic_none_rounded,
              tooltip: hasText ? AppLocalizations.of(context).chatSend : AppLocalizations.of(context).chatRecordVoice,
              tone: const MTone(MColors.forest, Colors.white),
              onTap: hasText ? _send : _startRecording,
            ),
          ],
        ),
      ),
    );
  }

  Widget _recordingBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
      child: Container(
        padding: const EdgeInsets.fromLTRB(4, 6, 6, 6),
        decoration: BoxDecoration(color: MColors.clayWash, borderRadius: MShape.r(28), boxShadow: MShape.navShadow),
        child: Row(
          children: [
            IconButton(
              onPressed: _discardRecording,
              tooltip: AppLocalizations.of(context).chatDiscard,
              icon: const Icon(Icons.delete_outline_rounded, color: MColors.clay),
            ),
            Container(
              width: 10,
              height: 10,
              decoration: const BoxDecoration(shape: BoxShape.circle, color: MColors.clay),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text('${AppLocalizations.of(context).chatRecording}  ${formatVoiceDuration(_recorded.inMilliseconds)}',
                  style: styleFor(AppLocalizations.of(context).chatRecording, MText.body(color: MColors.clay, weight: FontWeight.w600), minUrdu: 15)),
            ),
            MIconButton(
              icon: Icons.send_rounded,
              tooltip: AppLocalizations.of(context).chatSend,
              tone: const MTone(MColors.forest, Colors.white),
              onTap: _sendRecording,
            ),
          ],
        ),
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
