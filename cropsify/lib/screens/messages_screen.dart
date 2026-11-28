import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../data/api/app_exception.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'thread_screen.dart';

/// Conversations, newest first, and "New message" to start one.
///
/// Who can be messaged follows the chain of responsibility on each parcel —
/// landowner ↔ manager ↔ worker — and the server is the one that decides
/// (`/messages/contacts`); this screen only offers what it is given.
class MessagesScreen extends StatefulWidget {
  const MessagesScreen({super.key});

  @override
  State<MessagesScreen> createState() => _MessagesScreenState();
}

class _MessagesScreenState extends State<MessagesScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
  }

  Future<void> _refresh() async {
    try {
      await context.read<AppState>().loadThreads();
    } on AppException catch (e) {
      if (mounted) showToast(context, e.message);
    }
  }

  Future<void> _newMessage() async {
    final contact = await showModalBottomSheet<ChatContact>(
      context: context,
      backgroundColor: AppColors.paper,
      isScrollControlled: true,
      builder: (_) => const _ContactPicker(),
    );
    if (contact == null || !mounted) return;
    try {
      final thread = await context.read<AppState>().startConversation(contact);
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ThreadScreen(thread: thread)));
      if (mounted) _refresh();
    } on AppException catch (e) {
      if (mounted) showToast(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final threads = app.threads;
    return Scaffold(
      backgroundColor: AppColors.paper,
      floatingActionButton: app.isAuthenticated
          ? FloatingActionButton.extended(
              onPressed: _newMessage,
              backgroundColor: AppColors.forest,
              foregroundColor: AppColors.cream,
              icon: const Icon(Icons.edit_outlined, size: 18),
              label: Text('NEW MESSAGE', style: AppText.kicker(color: AppColors.cream, size: 10, letterSpacing: .16)),
            )
          : null,
      body: SafeArea(
        child: Column(
          children: [
            // The list header runs a size larger than other sub-screens and
            // carries the conversation tally on the right.
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 4, 22, 16),
              child: Row(
                children: [
                  BackSquareButton(onTap: () => Navigator.of(context).maybePop()),
                  const SizedBox(width: 14),
                  Expanded(child: Text('Messages', style: AppText.serif(size: 24))),
                  Kicker('${threads.length}', size: 9, track: .16),
                ],
              ),
            ),
            Expanded(
              child: RefreshIndicator(
                color: AppColors.brass,
                onRefresh: _refresh,
                child: threads.isEmpty
                    ? ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(30, 60, 30, 30),
                        children: [
                          const Icon(Icons.forum_outlined, size: 30, color: AppColors.faint),
                          const SizedBox(height: 12),
                          Text(app.myThreads == null && app.isAuthenticated ? 'Loading…' : 'No conversations yet',
                              textAlign: TextAlign.center, style: AppText.serif(size: 20)),
                          const SizedBox(height: 6),
                          Text(_emptyHint(app.role),
                              textAlign: TextAlign.center,
                              style: AppText.sans(
                                  size: 12, color: AppColors.muted, weight: FontWeight.w400, height: 1.6)),
                        ],
                      )
                    : ListView.builder(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(22, 0, 22, 96),
                        itemCount: threads.length,
                        itemBuilder: (context, i) => _row(threads[i]),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _emptyHint(String role) => switch (role) {
        'manager' => 'Tap New message to write to a landowner you work for, or to a worker on your parcels.',
        'worker' => 'Tap New message to write to the manager of your parcel.',
        _ => 'Tap New message to write to a manager you have assigned to one of your parcels.',
      };

  Widget _row(ThreadInfo t) {
    final role = _roleLabel(t.role);
    return InkWell(
      onTap: () async {
        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ThreadScreen(thread: t)));
        if (mounted) _refresh();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 2),
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.ink))),
        child: Row(
          children: [
            _Avatar(initials: t.initials),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(t.name, style: AppText.serif(size: 19, height: 1.1)),
                  const SizedBox(height: 3),
                  Kicker(role.isEmpty ? t.sub : '$role · ${t.sub}', size: 9, track: .12),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      if (t.preview.startsWith('Voice message')) ...[
                        const Icon(Icons.mic_none, size: 13, color: AppColors.muted),
                        const SizedBox(width: 4),
                      ],
                      Expanded(
                        child: Text(
                          t.preview.isEmpty ? 'No messages yet' : t.preview,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.sans(
                              size: 12,
                              color: t.unread > 0 ? AppColors.ink : AppColors.muted,
                              weight: t.unread > 0 ? FontWeight.w600 : FontWeight.w400),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 14),
            if (t.unread > 0)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(color: AppColors.clay, borderRadius: BorderRadius.circular(10)),
                child: Text('${t.unread}',
                    style: AppText.sans(size: 10.5, color: AppColors.cream, weight: FontWeight.w700)),
              ),
          ],
        ),
      ),
    );
  }
}

String _roleLabel(String role) => switch (role) {
      'landowner' => 'Landowner',
      'manager' => 'Manager',
      'worker' => 'Worker',
      _ => '',
    };

class _Avatar extends StatelessWidget {
  final String initials;
  const _Avatar({required this.initials});

  @override
  Widget build(BuildContext context) => Container(
        width: 46,
        height: 46,
        decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: AppColors.brass)),
        child: Center(child: Text(initials, style: AppText.serif(size: 14))),
      );
}

/// Everyone the user may write to, grouped by role, each with the parcel that
/// connects them. Pops with the chosen [ChatContact].
class _ContactPicker extends StatefulWidget {
  const _ContactPicker();

  @override
  State<_ContactPicker> createState() => _ContactPickerState();
}

class _ContactPickerState extends State<_ContactPicker> {
  List<ChatContact>? _contacts;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final list = await context.read<AppState>().chatContacts();
      if (mounted) setState(() => _contacts = list);
    } on AppException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final contacts = _contacts;
    final groups = <String, List<ChatContact>>{};
    for (final c in contacts ?? const <ChatContact>[]) {
      (groups[c.role] ??= []).add(c);
    }
    const order = ['landowner', 'manager', 'worker'];

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * .75),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 20, 22, 6),
              child: Text('New message', style: AppText.serif(size: 24)),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.all(22),
                child: Text(_error!, style: AppText.sans(size: 12.5, color: AppColors.clay)),
              )
            else if (contacts == null)
              const Padding(
                padding: EdgeInsets.all(30),
                child: Center(
                  child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.forest)),
                ),
              )
            else if (contacts.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 10, 22, 30),
                child: Text(
                  'There is nobody to message yet. Conversations open once a manager is '
                  'assigned to a parcel, or a worker with a Cropsify account is registered on it.',
                  style: AppText.sans(size: 12.5, color: AppColors.muted, weight: FontWeight.w400, height: 1.6),
                ),
              )
            else
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(22, 6, 22, 24),
                  children: [
                    for (final role in order)
                      if (groups[role] != null) ...[
                        Padding(
                          padding: const EdgeInsets.only(top: 14, bottom: 6),
                          child: Kicker('${_roleLabel(role)}s', size: 9, track: .2),
                        ),
                        for (final c in groups[role]!)
                          InkWell(
                            onTap: () => Navigator.of(context).pop(c),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              child: Row(
                                children: [
                                  _Avatar(initials: c.initials),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(c.name, style: AppText.serif(size: 18, height: 1.1)),
                                        const SizedBox(height: 3),
                                        Kicker(c.parcelName, size: 9, track: .12),
                                      ],
                                    ),
                                  ),
                                  const Icon(Icons.chevron_right, size: 18, color: AppColors.faint),
                                ],
                              ),
                            ),
                          ),
                      ],
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
