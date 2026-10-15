import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../data/api/app_exception.dart';
import '../../data/models/support.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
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

  Future<void> _pick(ImageSource source) async {
    try {
      final file = await _picker.pickImage(source: source, maxWidth: 1600, imageQuality: 85);
      if (file != null && mounted) setState(() => _photoPath = file.path);
    } catch (_) {
      if (mounted) showToast(context, 'Could not open the ${source == ImageSource.camera ? 'camera' : 'gallery'}');
    }
  }

  Future<void> _send() async {
    final errors = <String, String>{
      if (_topic == null) 'topic': 'Choose what this is about',
      if (_subject.text.trim().length < 3) 'subject': 'Give it a short title',
      if (_message.text.trim().length < 10) 'message': 'Tell us a little more (at least 10 characters)',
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
      showToast(context, 'Request #${t.ref} sent — we will reply here');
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
            ? 'No connection — nothing was sent. Try again, or call or email us.'
            : _fieldErrors.isEmpty
                ? e.message
                : null;
      });
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final lang = context.watch<AppState>().lang;
    final query = _subject.text.trim();
    final suggestions =
        query.length < 3 ? const <SupportFaq>[] : widget.faqs.where((f) => f.matches(query)).take(3).toList();

    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            SubScreenHeader(
              title: widget.report ? 'Report a problem' : 'Message support',
              subtitle: 'We usually reply within a working day',
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                children: [
                  const FieldLabel('What is it about?'),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final t in supportTopics)
                        _Chip(label: t.label, selected: _topic == t.key, onTap: () => setState(() => _topic = t.key)),
                    ],
                  ),
                  if (_fieldErrors['topic'] != null) _fieldError(_fieldErrors['topic']!),
                  const SizedBox(height: 24),
                  UnderlineField(
                    label: 'Title',
                    hint: widget.report ? 'e.g. App closes when I open the map' : 'e.g. Cannot add a worker',
                    controller: _subject,
                    error: _fieldErrors['subject'],
                    onChanged: (_) => setState(() {}),
                  ),
                  if (suggestions.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
                      decoration: BoxDecoration(color: AppColors.brassWash, border: Border.all(color: AppColors.line)),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Kicker('These might answer it', color: AppColors.brassDeep, size: 8.5, track: .18),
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
                  const SizedBox(height: 24),
                  const FieldLabel('Tell us more'),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _message,
                    minLines: 4,
                    maxLines: 10,
                    maxLength: 4000,
                    style: AppText.sans(size: 14, weight: FontWeight.w400, height: 1.5),
                    cursorColor: AppColors.brass,
                    decoration: InputDecoration(
                      hintText: widget.report
                          ? 'What were you doing, and what happened? Did it happen more than once?'
                          : 'What do you need help with?',
                      hintStyle: AppText.sans(size: 13.5, color: AppColors.faint, weight: FontWeight.w400),
                      filled: true,
                      fillColor: AppColors.field,
                      counterText: '',
                      errorText: _fieldErrors['message'],
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(3), borderSide: const BorderSide(color: AppColors.line)),
                      enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(3), borderSide: const BorderSide(color: AppColors.line)),
                      focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(3), borderSide: const BorderSide(color: AppColors.brass)),
                    ),
                  ),
                  const SizedBox(height: 20),
                  const FieldLabel('Photo or screenshot (optional)'),
                  const SizedBox(height: 10),
                  if (_photoPath != null)
                    Stack(
                      children: [
                        Image.file(File(_photoPath!), height: 160, width: double.infinity, fit: BoxFit.cover),
                        Positioned(
                          top: 6,
                          right: 6,
                          child: IconButton.filled(
                            style: IconButton.styleFrom(backgroundColor: AppColors.ink.withOpacity(.7)),
                            icon: const Icon(Icons.close, size: 16, color: AppColors.cream),
                            onPressed: () => setState(() => _photoPath = null),
                          ),
                        ),
                      ],
                    )
                  else
                    Row(
                      children: [
                        Expanded(
                          child: OutlineActionButton(
                            label: 'Camera',
                            icon: Icons.photo_camera_outlined,
                            height: 46,
                            fontSize: 10,
                            onTap: () => _pick(ImageSource.camera),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: OutlineActionButton(
                            label: 'Gallery',
                            icon: Icons.photo_library_outlined,
                            height: 46,
                            fontSize: 10,
                            onTap: () => _pick(ImageSource.gallery),
                          ),
                        ),
                      ],
                    ),
                  if (_fieldErrors['attachmentId'] != null) _fieldError(_fieldErrors['attachmentId']!),
                  const SizedBox(height: 22),
                  _diagnosticsNote(),
                  if (_error != null) ...[
                    const SizedBox(height: 14),
                    Text(_error!, style: AppText.sans(size: 12, color: AppColors.clay, weight: FontWeight.w500, height: 1.5)),
                  ],
                  const SizedBox(height: 18),
                  PrimaryButton(
                    label: _sending ? 'Sending…' : 'Send to Cropsify',
                    loading: _sending,
                    height: 54,
                    onTap: _sending ? null : _send,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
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
          child: Icon(Icons.info_outline, size: 14, color: AppColors.faint),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            parts.isEmpty
                ? 'Your phone model and app version are sent with this, to help us find the problem.'
                : 'Sent with this, to help us find the problem: ${parts.join(' · ')}.',
            style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400, height: 1.5),
          ),
        ),
      ],
    );
  }

  Widget _fieldError(String text) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(text, style: AppText.sans(size: 11.5, color: AppColors.clay, weight: FontWeight.w500)),
      );
}

class _Chip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _Chip({required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(99),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: selected ? AppColors.forest : Colors.transparent,
            border: Border.all(color: selected ? AppColors.forest : AppColors.hair),
            borderRadius: BorderRadius.circular(99),
          ),
          child: Text(label,
              style: AppText.sans(
                  size: 12, color: selected ? AppColors.cream : AppColors.ink, weight: FontWeight.w500)),
        ),
      );
}
