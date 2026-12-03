import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../data/api/app_exception.dart';
import '../../l10n/l10n.dart';
import '../../data/models/support.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import 'support_tickets_screen.dart' show supportWhen;

/// One request: the conversation with the team, a reply box, and — once it is
/// resolved — "How did we do?". Writing again on a resolved request reopens it.
///
/// Opened from the list, after sending, and from a `support_reply` /
/// `support_resolved` notification (which knows only the id).
class SupportTicketScreen extends StatefulWidget {
  final String ticketId;

  /// Shown at once while the full conversation loads.
  final SupportTicket? initial;

  const SupportTicketScreen({super.key, required this.ticketId, this.initial});

  @override
  State<SupportTicketScreen> createState() => _SupportTicketScreenState();
}

class _SupportTicketScreenState extends State<SupportTicketScreen> {
  late SupportTicket? _ticket = widget.initial;
  bool _loaded = false;
  String? _error;

  final _reply = TextEditingController();
  final _note = TextEditingController();
  final _picker = ImagePicker();
  String? _photoPath;
  bool _sending = false;
  int _stars = 0;
  bool _rating = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _reply.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final t = await context.read<AppState>().supportTicket(widget.ticketId);
      if (mounted) {
        setState(() {
          _ticket = t;
          _loaded = true;
          _error = null;
        });
      }
    } on AppException catch (e) {
      if (mounted) {
        setState(() => _error = e.isNetwork ? l.ticketNoConnectionShowingWhat : e.message);
      }
    }
  }

  /// The worker app in Urdu (see [AppState.workerUrdu]).
  bool get _ur => context.read<AppState>().workerUrdu;
  AppLocalizations get l => AppLocalizations.of(context);

  Future<void> _send() async {
    final text = _reply.text.trim();
    if (text.isEmpty) return;
    setState(() => _sending = true);
    try {
      final t = await context.read<AppState>().replySupportTicket(widget.ticketId, text, photoPath: _photoPath);
      if (!mounted) return;
      _reply.clear();
      FocusScope.of(context).unfocus();
      setState(() {
        _ticket = t;
        _photoPath = null;
      });
    } on AppException catch (e) {
      if (mounted) showToast(context, e.isNetwork ? l.ticketNoConnectionMessageWas : e.message);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _rate() async {
    if (_stars == 0) return;
    setState(() => _rating = true);
    try {
      final t = await context.read<AppState>().rateSupportTicket(widget.ticketId, _stars, note: _note.text);
      if (!mounted) return;
      setState(() => _ticket = t);
      showToast(context, l.ticketThankThatHelpsUs);
    } on AppException catch (e) {
      if (mounted) showToast(context, e.isNetwork ? l.settingsNoConnectionTryAgain : e.message);
    } finally {
      if (mounted) setState(() => _rating = false);
    }
  }

  Future<void> _pickPhoto() async {
    try {
      final file = await _picker.pickImage(source: ImageSource.gallery, maxWidth: 1600, imageQuality: 85);
      if (file != null && mounted) setState(() => _photoPath = file.path);
    } catch (_) {
      if (mounted) showToast(context, l.profileCouldNotOpenGallery);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = _ticket;
    final ur = context.watch<AppState>().workerUrdu;
    return Scaffold(
    backgroundColor: AppColors.paper,
    body: SafeArea(
      child: Column(
        children: [
          SubScreenHeader(
            title: t == null ? l.ticketRequest : l.ticketRequestRef(t.ref),
            subtitle: t == null ? null : '${supportTopicIn(t.topic, ur)} · ${t.statusIn(ur)}',
          ),
          Expanded(
            child: t == null
                ? Center(
                    child: _error != null
                        ? Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(_error!, textAlign: TextAlign.center),
                          )
                        : const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.forest)),
                  )
                : ListView(
                    padding: const EdgeInsets.fromLTRB(22, 4, 22, 16),
                    children: [
                      Text(t.subject, style: AppText.serif(size: 24, height: 1.15)),
                      const SizedBox(height: 6),
                      Text(
                        t.isResolved
                            ? l.ticketResolved(supportWhen(t.resolvedAt, ur: ur))
                            : t.awaitingYou
                                ? l.ticketWeHaveRepliedAnswer
                                : l.ticketCropsifyTeamGetNotification,
                        style: ur
                            ? AppText.urdu(size: 13, color: AppColors.muted, height: 1.9)
                            : AppText.sans(size: 12, color: AppColors.muted, weight: FontWeight.w400, height: 1.5),
                      ),
                      const SizedBox(height: 18),
                      if (!_loaded && t.messages.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(20),
                          child: Center(
                            child: SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.forest)),
                          ),
                        ),
                      for (final m in t.messages) _bubble(m),
                      if (t.isResolved) _ratingCard(t),
                    ],
                  ),
          ),
          if (t != null) _composer(t),
        ],
      ),
    ),
  );
  }

  Widget _bubble(SupportMessage m) {
    final mine = !m.fromStaff;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * .78),
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
        decoration: BoxDecoration(
          color: mine ? AppColors.forest : AppColors.card,
          border: mine ? null : Border.all(color: AppColors.line),
          borderRadius: context.corners.br,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!mine) ...[
              Kicker(l.ticketCropsifySupport, color: AppColors.brass, size: 8, track: .16),
              const SizedBox(height: 5),
            ],
            Text(m.body,
                style: AppText.sans(
                    size: 13, color: mine ? AppColors.cream : AppColors.ink, weight: FontWeight.w400, height: 1.5)),
            if (m.attachmentId != null) ...[
              const SizedBox(height: 8),
              _SupportPhoto(attachmentId: m.attachmentId!),
            ],
            const SizedBox(height: 5),
            Text(supportWhen(m.createdAt, ur: _ur),
                style: AppText.sans(
                    size: 9.5, color: mine ? AppColors.cream.withOpacity(.6) : AppColors.faint, weight: FontWeight.w400)),
          ],
        ),
      ),
    );
  }

  Widget _ratingCard(SupportTicket t) {
    if (t.rating != null) {
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Row(
          children: [
            for (var i = 1; i <= 5; i++)
              Icon(i <= t.rating! ? Icons.star : Icons.star_border, size: 16, color: AppColors.brass),
            const SizedBox(width: 8),
            Text(l.ticketRating,
                style: styleFor(l.ticketRating,
                    AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400))),
          ],
        ),
      );
    }
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: AppColors.card, border: Border.all(color: AppColors.hair), borderRadius: context.corners.br),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Kicker(l.ticketHowDidWeDo, color: AppColors.brass, size: 8.5, track: .18),
          const SizedBox(height: 10),
          Row(
            children: [
              for (var i = 1; i <= 5; i++)
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: () => setState(() => _stars = i),
                  icon: Icon(i <= _stars ? Icons.star : Icons.star_border, size: 28, color: AppColors.brass),
                ),
            ],
          ),
          if (_stars > 0) ...[
            UnderlineField(hint: l.ticketAnythingWeCouldDo, controller: _note),
            const SizedBox(height: 14),
            PrimaryButton(label: l.ticketSendRating, height: 46, loading: _rating, onTap: _rating ? null : _rate),
          ],
        ],
      ),
    );
  }

  Widget _composer(SupportTicket t) => Container(
        padding: const EdgeInsets.fromLTRB(14, 8, 10, 10),
        decoration: const BoxDecoration(
          color: AppColors.card,
          border: Border(top: BorderSide(color: AppColors.line)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_photoPath != null)
              Row(
                children: [
                  const Icon(Icons.image_outlined, size: 15, color: AppColors.moss),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(l.ticketPhotoAttached,
                        style: styleFor(l.ticketPhotoAttached,
                            AppText.sans(size: 11.5, color: AppColors.moss, weight: FontWeight.w500))),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.close, size: 15, color: AppColors.faint),
                    onPressed: () => setState(() => _photoPath = null),
                  ),
                ],
              ),
            Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.add_photo_alternate_outlined, size: 20, color: AppColors.moss),
                  onPressed: _sending ? null : _pickPhoto,
                ),
                Expanded(
                  child: TextField(
                    controller: _reply,
                    minLines: 1,
                    maxLines: 4,
                    textCapitalization: TextCapitalization.sentences,
                    style: AppText.sans(size: 13.5, weight: FontWeight.w400),
                    cursorColor: AppColors.brass,
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: t.isResolved
                          ? l.ticketWriteAgainReopen
                          : l.ticketWriteReply,
                      hintStyle: AppText.sans(size: 13, color: AppColors.faint, weight: FontWeight.w400),
                      border: InputBorder.none,
                    ),
                  ),
                ),
                _sending
                    ? const Padding(
                        padding: EdgeInsets.all(12),
                        child: SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.forest)),
                      )
                    : IconButton(
                        icon: const Icon(Icons.send, size: 20, color: AppColors.forest),
                        onPressed: _send,
                      ),
              ],
            ),
          ],
        ),
      );
}

/// A photo on a request, fetched with the session's token (the file is private).
class _SupportPhoto extends StatefulWidget {
  final String attachmentId;
  const _SupportPhoto({required this.attachmentId});

  @override
  State<_SupportPhoto> createState() => _SupportPhotoState();
}

class _SupportPhotoState extends State<_SupportPhoto> {
  late final Future<List<int>> _bytes = context.read<AppState>().supportPhoto(widget.attachmentId);

  @override
  Widget build(BuildContext context) => FutureBuilder<List<int>>(
        future: _bytes,
        builder: (context, snap) {
          if (snap.hasData) {
            return ClipRRect(
              borderRadius: context.corners.br,
              child: Image.memory(Uint8List.fromList(snap.data!), height: 150, fit: BoxFit.cover),
            );
          }
          return Container(
            height: 60,
            width: 120,
            alignment: Alignment.center,
            decoration: BoxDecoration(border: Border.all(color: AppColors.line), borderRadius: context.corners.brSmall),
            child: snap.hasError
                ? const Icon(Icons.broken_image_outlined, size: 18, color: AppColors.faint)
                : const SizedBox(
                    width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 1.6, color: AppColors.forest)),
          );
        },
      );
}
