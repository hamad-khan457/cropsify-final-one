import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../data/api/app_exception.dart';
import '../../l10n/l10n.dart';
import '../../data/models/support.dart';
import '../../state/app_state.dart';
import '../../manager_theme.dart';
// AppText.urdu: workers read their requests in Urdu, which Lexend cannot draw.
import '../../theme.dart' show AppText;
import '../../widgets/common.dart';
import '../../widgets/manager_ui.dart';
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
      backgroundColor: MColors.page,
      body: SafeArea(
        child: Column(
          children: [
            MTopBar(title: t == null ? l.ticketRequest : l.ticketRequestRef(t.ref)),
            Expanded(
              child: t == null
                  ? Center(
                      child: _error != null
                          ? Padding(padding: const EdgeInsets.all(24), child: MBanner(_error!, kind: MBannerKind.error))
                          : const SizedBox(
                              width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: MColors.forest)),
                    )
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(MShape.gutter, 4, MShape.gutter, 16),
                      children: [
                        MCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Wrap(spacing: 6, runSpacing: 6, children: [
                                MPill(supportTopicIn(t.topic, ur), tone: MTone.leaf),
                                MPill(t.statusIn(ur),
                                    tone: t.awaitingYou
                                        ? MTone.amber
                                        : t.isResolved
                                            ? MTone.neutral
                                            : MTone.leaf),
                              ]),
                              const SizedBox(height: 10),
                              Text(t.subject, style: styleFor(t.subject, MText.cardTitle())),
                              const SizedBox(height: 4),
                              Text(
                                t.isResolved
                                    ? l.ticketResolved(supportWhen(t.resolvedAt, ur: ur))
                                    : t.awaitingYou
                                        ? l.ticketWeHaveRepliedAnswer
                                        : l.ticketCropsifyTeamGetNotification,
                                style: ur
                                    ? AppText.urdu(size: 13, color: MColors.muted, height: 1.9)
                                    : MText.secondary(),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                        if (!_loaded && t.messages.isEmpty)
                          const Padding(
                            padding: EdgeInsets.all(20),
                            child: Center(
                              child: SizedBox(
                                  width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: MColors.forest)),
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
    const r = Radius.circular(18);
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * .78),
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
        decoration: BoxDecoration(
          color: mine ? MColors.forest : MColors.card,
          borderRadius: BorderRadius.only(
            topLeft: r,
            topRight: r,
            bottomLeft: mine ? r : const Radius.circular(6),
            bottomRight: mine ? const Radius.circular(6) : r,
          ),
          boxShadow: mine ? null : MShape.shadow,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!mine) ...[
              Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.support_agent, size: 14, color: MColors.forest),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(l.ticketCropsifySupport,
                      style: styleFor(l.ticketCropsifySupport, MText.pill(color: MColors.forest, weight: FontWeight.w600))),
                ),
              ]),
              const SizedBox(height: 4),
            ],
            Text(m.body,
                style: styleFor(m.body, MText.body(color: mine ? Colors.white : MColors.ink).copyWith(fontSize: 14))),
            if (m.attachmentId != null) ...[
              const SizedBox(height: 8),
              _SupportPhoto(attachmentId: m.attachmentId!),
            ],
            const SizedBox(height: 4),
            Text(supportWhen(m.createdAt, ur: _ur),
                style: MText.pill(color: mine ? MColors.heroText : MColors.muted, weight: FontWeight.w400)
                    .copyWith(fontSize: 11)),
          ],
        ),
      ),
    );
  }

  Widget _ratingCard(SupportTicket t) {
    if (t.rating != null) {
      return MCard(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            for (var i = 1; i <= 5; i++)
              Icon(i <= t.rating! ? Icons.star_rounded : Icons.star_outline_rounded,
                  size: 20, color: const Color(0xFFB8912F)),
            const SizedBox(width: 8),
            Expanded(child: Text(l.ticketRating, style: styleFor(l.ticketRating, MText.secondary()))),
          ],
        ),
      );
    }
    return MCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l.ticketHowDidWeDo, style: styleFor(l.ticketHowDidWeDo, MText.body(weight: FontWeight.w600))),
          const SizedBox(height: 10),
          Row(
            children: [
              for (var i = 1; i <= 5; i++) ...[
                Material(
                  color: i <= _stars ? MColors.brassWash : const Color(0xFFF1F1EE),
                  borderRadius: MShape.r(12),
                  child: InkWell(
                    borderRadius: MShape.r(12),
                    onTap: () => setState(() => _stars = i),
                    child: SizedBox(
                      width: 44,
                      height: 44,
                      child: Icon(i <= _stars ? Icons.star_rounded : Icons.star_outline_rounded,
                          size: 24, color: i <= _stars ? const Color(0xFFB8912F) : const Color(0xFFB3B8B3)),
                    ),
                  ),
                ),
                if (i < 5) const SizedBox(width: 6),
              ],
            ],
          ),
          if (_stars > 0) ...[
            const SizedBox(height: 12),
            TextField(
              controller: _note,
              style: MText.body(),
              decoration: InputDecoration(hintText: l.ticketAnythingWeCouldDo),
            ),
            const SizedBox(height: 12),
            MPrimaryButton(label: l.ticketSendRating, loading: _rating, onTap: _rating ? null : _rate),
          ],
        ],
      ),
    );
  }

  Widget _composer(SupportTicket t) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
        child: Container(
          padding: const EdgeInsets.fromLTRB(4, 4, 6, 4),
          decoration: BoxDecoration(
            color: MColors.card,
            borderRadius: MShape.r(MShape.card),
            boxShadow: MShape.navShadow,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_photoPath != null)
                Padding(
                  padding: const EdgeInsets.only(left: 10, top: 4),
                  child: Row(
                    children: [
                      const Icon(Icons.image_outlined, size: 16, color: MColors.forest),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(l.ticketPhotoAttached,
                            style: styleFor(l.ticketPhotoAttached, MText.pill(color: MColors.forest))),
                      ),
                      IconButton(
                        tooltip: 'Remove',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.close, size: 16, color: MColors.muted),
                        onPressed: () => setState(() => _photoPath = null),
                      ),
                    ],
                  ),
                ),
              Row(
                children: [
                  IconButton(
                    tooltip: 'Add a photo',
                    icon: const Icon(Icons.add_photo_alternate_outlined, size: 22, color: MColors.forest),
                    onPressed: _sending ? null : _pickPhoto,
                  ),
                  Expanded(
                    child: TextField(
                      controller: _reply,
                      minLines: 1,
                      maxLines: 4,
                      textCapitalization: TextCapitalization.sentences,
                      style: MText.body(),
                      cursorColor: MColors.forest,
                      decoration: InputDecoration(
                        isDense: true,
                        filled: false,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        hintText: t.isResolved ? l.ticketWriteAgainReopen : l.ticketWriteReply,
                        hintStyle: MText.body(color: MColors.muted),
                      ),
                    ),
                  ),
                  _sending
                      ? const Padding(
                          padding: EdgeInsets.all(12),
                          child: SizedBox(
                              width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: MColors.forest)),
                        )
                      : MIconButton(
                          icon: Icons.send_rounded,
                          tooltip: 'Send',
                          tone: const MTone(MColors.forest, Colors.white),
                          onTap: _send,
                        ),
                ],
              ),
            ],
          ),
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
              borderRadius: MShape.r(MShape.field),
              child: Image.memory(Uint8List.fromList(snap.data!), height: 150, fit: BoxFit.cover),
            );
          }
          return Container(
            height: 60,
            width: 120,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: MColors.quiet, borderRadius: MShape.r(MShape.field)),
            child: snap.hasError
                ? const Icon(Icons.broken_image_outlined, size: 20, color: MColors.muted)
                : const SizedBox(
                    width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 1.6, color: MColors.forest)),
          );
        },
      );
}
