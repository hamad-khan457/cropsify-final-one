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

  /// The worker app in Urdu (see [AppState.workerUrdu]).
  bool get _ur => context.read<AppState>().workerUrdu;
  String _t(String en, String ur) => _ur ? ur : en;

  Future<void> _pick(ImageSource source) async {
    try {
      final file = await _picker.pickImage(source: source, maxWidth: 1600, imageQuality: 85);
      if (file != null && mounted) setState(() => _photoPath = file.path);
    } catch (_) {
      if (mounted) {
        showToast(
            context,
            source == ImageSource.camera
                ? _t('Could not open the camera', 'کیمرہ نہیں کھل سکا')
                : _t('Could not open the gallery', 'گیلری نہیں کھل سکی'));
      }
    }
  }

  Future<void> _send() async {
    final errors = <String, String>{
      if (_topic == null) 'topic': _t('Choose what this is about', 'چنیں کہ بات کس بارے میں ہے'),
      if (_subject.text.trim().length < 3) 'subject': _t('Give it a short title', 'ایک چھوٹا سا عنوان لکھیں'),
      if (_message.text.trim().length < 10)
        'message': _t('Tell us a little more (at least 10 characters)', 'تھوڑا اور بتائیں (کم از کم 10 حروف)'),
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
      showToast(context, _t('Request #${t.ref} sent — we will reply here', 'درخواست #${t.ref} بھیج دی گئی — جواب یہیں آئے گا'));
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
            ? _t('No connection — nothing was sent. Try again, or call or email us.',
                'سگنل نہیں — کچھ نہیں بھیجا گیا۔ دوبارہ کوشش کریں، یا فون یا ای میل کریں۔')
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
    final ur = _ur;
    final query = _subject.text.trim();
    final suggestions =
        query.length < 3 ? const <SupportFaq>[] : widget.faqs.where((f) => f.matches(query)).take(3).toList();

    return Directionality(
      textDirection: ur ? TextDirection.rtl : TextDirection.ltr,
      child: Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            SubScreenHeader(
              title: widget.report ? _t('Report a problem', 'مسئلہ بتائیں') : _t('Message support', 'ہمیں پیغام بھیجیں'),
              subtitle: _t('We usually reply within a working day', 'ہم عموماً ایک کاروباری دن میں جواب دیتے ہیں'),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                children: [
                  FieldLabel(_t('What is it about?', 'بات کس بارے میں ہے؟')),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final t in supportTopics)
                        _Chip(label: supportTopicIn(t.key, ur), selected: _topic == t.key, onTap: () => setState(() => _topic = t.key)),
                    ],
                  ),
                  if (_fieldErrors['topic'] != null) _fieldError(_fieldErrors['topic']!),
                  const SizedBox(height: 24),
                  UnderlineField(
                    label: _t('Title', 'عنوان'),
                    hint: widget.report
                        ? _t('e.g. App closes when I open the map', 'مثلاً حاضری لگاتے وقت ایپ بند ہو جاتی ہے')
                        : _t('e.g. Cannot add a worker', 'مثلاً میری اجرت غلط ہے'),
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
                          Kicker(_t('These might answer it', 'شاید یہ جواب کام آئیں'), color: AppColors.brassDeep, size: 8.5, track: .18),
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
                  FieldLabel(_t('Tell us more', 'تفصیل بتائیں')),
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
                          ? _t('What were you doing, and what happened? Did it happen more than once?',
                              'آپ کیا کر رہے تھے، اور کیا ہوا؟ کیا ایسا ایک سے زیادہ بار ہوا؟')
                          : _t('What do you need help with?', 'آپ کو کس چیز میں مدد چاہیے؟'),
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
                  FieldLabel(_t('Photo or screenshot (optional)', 'تصویر یا سکرین شاٹ (اختیاری)')),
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
                            label: _t('Camera', 'کیمرہ'),
                            icon: Icons.photo_camera_outlined,
                            height: 46,
                            fontSize: 10,
                            onTap: () => _pick(ImageSource.camera),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: OutlineActionButton(
                            label: _t('Gallery', 'گیلری'),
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
                    Text(_error!,
                        style: styleFor(_error!, AppText.sans(size: 12, color: AppColors.clay, weight: FontWeight.w500, height: 1.5),
                            minUrdu: 13)),
                  ],
                  const SizedBox(height: 18),
                  PrimaryButton(
                    label: _sending ? _t('Sending…', 'بھیج رہے ہیں…') : _t('Send to Cropsify', 'Cropsify کو بھیجیں'),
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
            _ur
                ? 'مسئلہ ڈھونڈنے میں مدد کے لیے آپ کے فون کا ماڈل اور ایپ کا ورژن ساتھ بھیجا جاتا ہے۔'
                : parts.isEmpty
                    ? 'Your phone model and app version are sent with this, to help us find the problem.'
                    : 'Sent with this, to help us find the problem: ${parts.join(' · ')}.',
            style: _ur
                ? AppText.urdu(size: 12, color: AppColors.muted, height: 1.9)
                : AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400, height: 1.5),
          ),
        ),
      ],
    );
  }

  Widget _fieldError(String text) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(text,
            style: styleFor(text, AppText.sans(size: 11.5, color: AppColors.clay, weight: FontWeight.w500), minUrdu: 12)),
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
              style: styleFor(
                  label,
                  AppText.sans(size: 12, color: selected ? AppColors.cream : AppColors.ink, weight: FontWeight.w500),
                  minUrdu: 13,
                  height: 1.6)),
        ),
      );
}
