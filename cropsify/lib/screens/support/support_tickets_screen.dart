import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/api/app_exception.dart';
import '../../data/models/support.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import 'new_ticket_screen.dart';
import 'support_ticket_screen.dart';

/// Every request sent to the Cropsify team: the ones waiting on you first.
class SupportTicketsScreen extends StatefulWidget {
  final List<SupportFaq> faqs;
  const SupportTicketsScreen({super.key, this.faqs = const []});

  @override
  State<SupportTicketsScreen> createState() => _SupportTicketsScreenState();
}

class _SupportTicketsScreenState extends State<SupportTicketsScreen> {
  List<SupportTicket>? _tickets;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// The worker app in Urdu (see [AppState.workerUrdu]).
  bool get _ur => context.read<AppState>().workerUrdu;
  String _t(String en, String ur) => _ur ? ur : en;

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final list = await context.read<AppState>().supportTickets();
      if (mounted) setState(() => _tickets = list);
    } on AppException catch (e) {
      if (mounted) setState(() => _error = e.isNetwork ? _t('Connect to the internet to see your requests.', 'اپنی درخواستیں دیکھنے کے لیے انٹرنیٹ سے جڑیں۔') : e.message);
    }
  }

  void _open(SupportTicket t) => Navigator.of(context)
      .push(MaterialPageRoute(builder: (_) => SupportTicketScreen(ticketId: t.id, initial: t)))
      .then((_) => _load());

  void _new() => Navigator.of(context)
      .push(MaterialPageRoute(builder: (_) => NewTicketScreen(faqs: widget.faqs)))
      .then((_) => _load());

  @override
  Widget build(BuildContext context) {
    final tickets = _tickets;
    final ur = context.watch<AppState>().workerUrdu;
    return Directionality(
      textDirection: ur ? TextDirection.rtl : TextDirection.ltr,
      child: Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            SubScreenHeader(title: _t('Your requests', 'آپ کی درخواستیں'), subtitle: _t('Help & support', 'مدد اور رابطہ')),
            Expanded(
              child: RefreshIndicator(
                color: AppColors.forest,
                onRefresh: _load,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                  children: [
                    if (_error != null && tickets == null)
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(border: Border.all(color: AppColors.line)),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(_error!,
                                style: styleFor(_error!,
                                    AppText.sans(size: 12.5, color: AppColors.body, weight: FontWeight.w400), minUrdu: 13)),
                            TextButton(onPressed: _load, child: Text(_t('Try again', 'دوبارہ کوشش کریں'))),
                          ],
                        ),
                      )
                    else if (tickets == null)
                      const Padding(
                        padding: EdgeInsets.all(30),
                        child: Center(
                          child: SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.forest)),
                        ),
                      )
                    else if (tickets.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 30),
                        child: Column(
                          children: [
                            const Icon(Icons.inbox_outlined, size: 30, color: AppColors.faint),
                            const SizedBox(height: 12),
                            Text(_t('No requests yet', 'ابھی کوئی درخواست نہیں'),
                                style: ur ? AppText.urdu(size: 20, height: 1.9) : AppText.serif(size: 22)),
                            const SizedBox(height: 6),
                            Text(_t('When you message us, the conversation appears here.', 'آپ ہمیں پیغام بھیجیں گے تو بات چیت یہاں نظر آئے گی۔'),
                                textAlign: TextAlign.center,
                                style: ur
                                    ? AppText.urdu(size: 13, color: AppColors.muted, height: 1.9)
                                    : AppText.sans(size: 12, color: AppColors.muted, weight: FontWeight.w400)),
                          ],
                        ),
                      )
                    else ...[
                      Container(height: 1, color: AppColors.ink),
                      for (final t in tickets) _ticketRow(t),
                    ],
                    const SizedBox(height: 22),
                    PrimaryButton(label: _t('New request', 'نئی درخواست'), icon: Icons.add, height: 52, onTap: _new),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    ),
    );
  }

  Widget _ticketRow(SupportTicket t) {
    final tone = t.awaitingYou
        ? AppColors.brass
        : t.isResolved
            ? AppColors.faint
            : AppColors.moss;
    final preview = t.lastMessage == null
        ? null
        : '${t.lastFromStaff ? _t('Support: ', 'مدد: ') : _t('You: ', 'آپ: ')}${t.lastMessage!.replaceAll('\n', ' ')}';
    return InkWell(
      onTap: () => _open(t),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 15, horizontal: 2),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Kicker('#${t.ref} · ${t.statusIn(_ur)}', color: tone, size: 8.5, track: .16),
                  const SizedBox(height: 5),
                  Text(t.subject,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.sans(
                          size: 13.5, weight: t.awaitingYou ? FontWeight.w700 : FontWeight.w600)),
                  if (preview != null) ...[
                    const SizedBox(height: 3),
                    Text(preview,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400, height: 1.4)),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 10),
            Text(supportWhen(t.lastMessageAt, ur: _ur),
                style: AppText.sans(size: 10.5, color: AppColors.faint, weight: FontWeight.w400)),
          ],
        ),
      ),
    );
  }
}

/// "9:41 AM" today, "Yesterday", "12 Oct" before that. [ur] says "کل" for
/// yesterday and keeps the digits; month names stay as they are.
String supportWhen(DateTime? at, {bool ur = false}) {
  if (at == null) return '';
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(at.year, at.month, at.day);
  if (day == today) {
    final hh = at.hour % 12 == 0 ? 12 : at.hour % 12;
    return '$hh:${at.minute.toString().padLeft(2, '0')} ${at.hour < 12 ? 'AM' : 'PM'}';
  }
  if (day == today.subtract(const Duration(days: 1))) return ur ? 'کل' : 'Yesterday';
  return '${at.day} ${months[at.month - 1]}';
}
