import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../data/api/app_exception.dart';
import '../../l10n/l10n.dart';
import '../../data/models/support.dart';
import '../../state/app_state.dart';
import '../../manager_theme.dart';
// AppText.urdu: workers write requests in Urdu, which Lexend cannot draw.
import '../../theme.dart' show AppText;
import '../../widgets/common.dart';
import '../../widgets/manager_ui.dart';
import 'help_center.dart';
import 'support_ticket_screen.dart';

/// A request to the Cropsify team, or — with [report] — a problem report.
///
/// While the title is typed, FAQs that match it are offered first: an answer
/// now beats a reply tomorrow. What the phone knows about itself is shown
/// before sending, and sent with the request.
class NewTicketScreen extends StatefulWidget {
  /// The help centre's FAQs, for the answers offered while typing.
  final List<SupportFaq> faqs;
  final String? initialTopic;
  final bool report;

  const NewTicketScreen({super.key, this.faqs = const [], this.initialTopic, this.report = false});

  @override
  State<NewTicketScreen> createState() => _NewTicketScreenState();
}

class _NewTicketScreenState extends State<NewTicketScreen> {
  final _subject = TextEditingController();
  final _message = TextEditingController();
  final _picker = ImagePicker();
  final Set<String> _openFaqs = {};

  late String? _topic = widget.initialTopic;
  String? _photoPath;
  bool _sending = false;
  String? _error;
  Map<String, String> _fieldErrors = const {};
  Map<String, Object?>? _diagnostics;

  @override
  void initState() {
    super.initState();
    context.read<AppState>().supportDiagnostics().then((d) {
      if (mounted) setState(() => _diagnostics = d);
    });
  }

  @override
  void dispose() {
    _subject.dispose();
    _message.dispose();
    super.dispose();
  }

  /// The worker app in Urdu (see [AppState.workerUrdu]).
  bool get _ur => context.read<AppState>().workerUrdu;
  AppLocalizations get l => AppLocalizations.of(context);

  Future<void> _pick(ImageSource source) async {
    try {
      final file = await _picker.pickImage(source: source, maxWidth: 1600, imageQuality: 85);
      if (file != null && mounted) setState(() => _photoPath = file.path);
    } catch (_) {
      if (mounted) {
        showToast(
            context,
            source == ImageSource.camera
                ? l.profileCouldNotOpenCamera
                : l.profileCouldNotOpenGallery);
      }
    }
  }

  Future<void> _send() async {
    final errors = <String, String>{
      if (_topic == null) 'topic': l.ticketChooseWhatAbout,
      if (_subject.text.trim().length < 3) 'subject': l.ticketGiveShortTitle,
      if (_message.text.trim().length < 10)
        'message': l.ticketTellUsLittleMore,
    };
    setState(() {
      _fieldErrors = errors;
      _error = null;
    });
    if (errors.isNotEmpty) return;

    setState(() => _sending = true);
    final app = context.read<AppState>();
    try {
      final t = await app.createSupportTicket(
        topic: _topic!,
        subject: _subject.text,
        message: _message.text,
        photoPath: _photoPath,
      );
      if (!mounted) return;
      showToast(context, l.ticketRequestRefSentWe(t.ref));
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => SupportTicketScreen(ticketId: t.id, initial: t)),
      );
    } on AppException catch (e) {
      if (!mounted) return;
      setState(() {
        _fieldErrors = {
          for (final f in ['topic', 'subject', 'message', 'attachmentId'])
            if (e.errorFor(f) != null) f: e.errorFor(f)!,
        };
        _error = e.isNetwork
            ? l.ticketNoConnectionNothingWas
            : _fieldErrors.isEmpty
                ? e.message
                : null;
      });
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  TextStyle _label() => _ur ? AppText.urdu(size: 13, color: MColors.body, height: 1.7) : MText.label(color: MColors.body);

  @override
  Widget build(BuildContext context) {
    final lang = context.watch<AppState>().lang;
    final ur = _ur;
    final query = _subject.text.trim();
    final suggestions =
        query.length < 3 ? const <SupportFaq>[] : widget.faqs.where((f) => f.matches(query)).take(3).toList();

    return MPage(
      title: widget.report ? l.helpReportProblem : l.helpMessageSupport,
      bottom: MPrimaryButton(
        label: _sending ? l.ticketSending : l.ticketSendCropsify,
        icon: Icons.send_outlined,
        loading: _sending,
        onTap: _sending ? null : _send,
      ),
      children: [
        MBanner(l.ticketWeUsuallyReplyWithin, icon: Icons.schedule),
        MCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l.ticketWhatAbout, style: _label()),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final t in supportTopics)
                    _Chip(
                        label: supportTopicIn(t.key, ur),
                        selected: _topic == t.key,
                        onTap: () => setState(() => _topic = t.key)),
                ],
              ),
              if (_fieldErrors['topic'] != null) _fieldError(_fieldErrors['topic']!),
              const SizedBox(height: 16),
              Text(l.ticketTitle, style: _label()),
              const SizedBox(height: 6),
              TextField(
                controller: _subject,
                style: MText.body(),
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: widget.report ? l.ticketEGAppCloses : l.ticketEGCannotAdd,
                  errorText: _fieldErrors['subject'],
                ),
              ),
              if (suggestions.isNotEmpty) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.fromLTRB(8, 10, 8, 4),
                  decoration: BoxDecoration(color: MColors.quiet, borderRadius: MShape.r(MShape.field)),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: Text(l.ticketTheseMightAnswer, style: MText.label(color: MColors.forest)),
                      ),
                      for (final f in suggestions)
                        FaqTile(
                          faq: f,
                          lang: lang,
                          open: _openFaqs.contains(f.id),
                          onTap: () => setState(
                              () => _openFaqs.contains(f.id) ? _openFaqs.remove(f.id) : _openFaqs.add(f.id)),
                        ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Text(l.ticketTellUsMore, style: _label()),
              const SizedBox(height: 6),
              TextField(
                controller: _message,
                minLines: 4,
                maxLines: 10,
                maxLength: 4000,
                style: MText.body(),
                cursorColor: MColors.forest,
                decoration: InputDecoration(
                  hintText: widget.report ? l.ticketWhatWereDoingWhat : l.ticketWhatDoNeedHelp,
                  counterText: '',
                  errorText: _fieldErrors['message'],
                ),
              ),
            ],
          ),
        ),
        MCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l.ticketPhotoScreenshotOptional, style: _label()),
              const SizedBox(height: 10),
              if (_photoPath != null)
                Stack(
                  children: [
                    ClipRRect(
                      borderRadius: MShape.r(16),
                      child: Image.file(File(_photoPath!), height: 160, width: double.infinity, fit: BoxFit.cover),
                    ),
                    Positioned(
                      top: 6,
                      right: 6,
                      child: IconButton.filled(
                        tooltip: 'Remove',
                        style: IconButton.styleFrom(backgroundColor: const Color(0xB314241A)),
                        icon: const Icon(Icons.close, size: 16, color: Colors.white),
                        onPressed: () => setState(() => _photoPath = null),
                      ),
                    ),
                  ],
                )
              else
                Row(
                  children: [
                    Expanded(
                      child: MSecondaryButton(
                        label: l.ticketCamera,
                        icon: Icons.photo_camera_outlined,
                        color: MColors.forest,
                        onTap: () => _pick(ImageSource.camera),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: MSecondaryButton(
                        label: l.ticketGallery,
                        icon: Icons.photo_library_outlined,
                        color: MColors.forest,
                        onTap: () => _pick(ImageSource.gallery),
                      ),
                    ),
                  ],
                ),
              if (_fieldErrors['attachmentId'] != null) _fieldError(_fieldErrors['attachmentId']!),
            ],
          ),
        ),
        _diagnosticsNote(),
        if (_error != null) MBanner(_error!, kind: MBannerKind.error),
      ],
    );
  }

  /// What goes with the request — said up front, not sent behind the user's back.
  Widget _diagnosticsNote() {
    final d = _diagnostics;
    final parts = d == null
        ? const <String>[]
        : [
            [d['device'], d['os']].whereType<String>().join(' · '),
            'app ${d['appVersion']}',
            if (d['online'] == false) 'offline',
            if ((d['pendingSync'] as int? ?? 0) > 0) '${d['pendingSync']} waiting to sync',
          ];
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(top: 1),
          child: Icon(Icons.info_outline, size: 16, color: MColors.forest),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            _ur
                ? 'مسئلہ ڈھونڈنے میں مدد کے لیے آپ کے فون کا ماڈل اور ایپ کا ورژن ساتھ بھیجا جاتا ہے۔'
                : parts.isEmpty
                    ? 'Your phone model and app version are sent with this, to help us find the problem.'
                    : 'Sent with this, to help us find the problem: ${parts.join(' · ')}.',
            style: _ur
                ? AppText.urdu(size: 12, color: MColors.muted, height: 1.9)
                : MText.pill(color: MColors.muted, weight: FontWeight.w400),
          ),
        ),
      ],
    );
  }

  Widget _fieldError(String text) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(text, style: styleFor(text, MText.pill(color: MColors.clay), minUrdu: 12)),
      );
}

/// A topic choice: forest with a tick when picked, highlighted while pressed.
class _Chip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _Chip({required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) => Material(
        color: selected ? MColors.forest : MColors.card,
        shape: StadiumBorder(side: BorderSide(color: selected ? MColors.forest : MColors.line)),
        child: InkWell(
          customBorder: const StadiumBorder(),
          highlightColor: MColors.leafWash,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 40),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (selected) ...[
                    const Icon(Icons.check, size: 16, color: Colors.white),
                    const SizedBox(width: 6),
                  ],
                  Flexible(
                    child: Text(label,
                        style: styleFor(
                            label,
                            MText.body(color: selected ? Colors.white : MColors.ink, weight: FontWeight.w500)
                                .copyWith(fontSize: 14),
                            minUrdu: 13,
                            height: 1.6)),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}
