import 'package:flutter/material.dart';
import '../l10n/l10n.dart';
import 'package:provider/provider.dart';
import '../data/api/app_exception.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import '../widgets/common.dart' show showToast;
import '../widgets/manager_ui.dart';
import '../widgets/worker_ui.dart' show wSkeletons;
import 'thread_screen.dart';

/// Conversations, newest first, and "New message" to start one.
///
/// Who can be messaged follows the chain of responsibility on each parcel —
/// landowner ↔ manager ↔ worker — and the server is the one that decides
/// (`/messages/contacts`); this screen only offers what it is given.
class MessagesScreen extends StatefulWidget {
  /// Shown as a bottom-bar tab (the worker's Messages): no back button, the
  /// shell's header is above it, and [tabTitle] heads the list.
  final bool asTab;
  final String? tabTitle;
  const MessagesScreen({super.key, this.asTab = false, this.tabTitle});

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
      backgroundColor: MColors.card,
      showDragHandle: true,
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
    final l = AppLocalizations.of(context);
    final threads = app.threads;
    final actions = <Widget>[
        if (app.isAuthenticated)
          MIconButton(
            icon: Icons.add,
            tooltip: l.msgNew,
            tone: const MTone(MColors.forest, Colors.white),
            onTap: _newMessage,
          ),
    ];
    final children = <Widget>[
        // Still loading: placeholder rows, not an empty inbox.
        if (threads.isEmpty && app.myThreads == null && app.isAuthenticated)
          Column(children: wSkeletons(3))
        else if (threads.isEmpty)
          MEmptyState(
            icon: Icons.forum_outlined,
            tone: MTone.slate,
            message: app.myThreads == null && app.isAuthenticated
                ? l.msgLoading
                : '${l.msgNoConversations} ${_emptyHint(l, app.role)}',
            actions: [
              if (app.isAuthenticated)
                MPrimaryButton(label: l.msgNew, icon: Icons.add, compact: true, onTap: _newMessage),
            ],
          )
        else
          MCard(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
            child: Column(
              children: [
                for (var i = 0; i < threads.length; i++)
                  Container(
                    decoration: i == 0
                        ? null
                        : const BoxDecoration(border: Border(top: BorderSide(color: MColors.skeleton))),
                    child: _row(threads[i]),
                  ),
              ],
            ),
          ),
    ];
    // As the worker's Messages tab: a heading in place of the back bar.
    if (widget.asTab) {
      return RefreshIndicator(
        onRefresh: _refresh,
        color: MColors.forest,
        child: ListView(
          padding: mTabPadding(context),
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            MScreenHeading(
              title: widget.tabTitle ?? l.msgTitle,
              trailing: actions.isEmpty ? null : actions.first,
            ),
            for (final c in children) ...[mGap, c],
          ],
        ),
      );
    }
    return MPage(title: l.msgTitle, onRefresh: _refresh, actions: actions, children: children);
  }

  static String _emptyHint(AppLocalizations l, String role) => switch (role) {
        'manager' => l.msgHintManager,
        'worker' => l.msgHintWorker,
        _ => l.msgHintLandowner,
      };

  Widget _row(ThreadInfo t) {
    final role = _roleLabel(context, t.role);
    final unread = t.unread > 0;
    final voice = t.preview.startsWith('Voice message');
    return InkWell(
      onTap: () async {
        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ThreadScreen(thread: t)));
        if (mounted) _refresh();
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            MAvatar(t.initials, size: 48, tone: _roleTone(t.role)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Flexible(
                      child: Text(t.name,
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: MText.body(weight: FontWeight.w600)),
                    ),
                    if (role.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      MPill(role, tone: const MTone(Color(0xFFF1F5F0), MColors.body)),
                    ],
                  ]),
                  Row(
                    children: [
                      if (voice) ...[
                        Icon(Icons.mic_none, size: 14, color: unread ? MColors.ink : MColors.muted),
                        const SizedBox(width: 4),
                      ],
                      Expanded(
                        child: Text(
                          t.preview.isEmpty ? AppLocalizations.of(context).msgNoMessagesYet : t.preview,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MText.secondary(
                              color: unread ? MColors.ink : MColors.muted,
                              weight: unread ? FontWeight.w500 : FontWeight.w400),
                        ),
                      ),
                    ],
                  ),
                  if (t.sub.isNotEmpty)
                    Text(t.sub, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
                ],
              ),
            ),
            const SizedBox(width: 10),
            if (unread)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(color: MColors.barGood, borderRadius: MShape.r(10)),
                child: Text('${t.unread}', style: MText.pill(color: Colors.white, weight: FontWeight.w600)),
              ),
          ],
        ),
      ),
    );
  }
}

String _roleLabel(BuildContext context, String role) => switch (role) {
      'landowner' => AppLocalizations.of(context).msgRoleLandowner,
      'manager' => AppLocalizations.of(context).msgRoleManager,
      'worker' => AppLocalizations.of(context).msgRoleWorker,
      _ => '',
    };

MTone _roleTone(String role) => switch (role) {
      'landowner' => MTone.brass,
      'manager' => MTone.slate,
      _ => MTone.leaf,
    };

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
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 6),
              child: Text(AppLocalizations.of(context).msgPickPerson, style: MText.cardTitle()),
            ),
            if (_error != null)
              Padding(padding: const EdgeInsets.all(18), child: MBanner(_error!, kind: MBannerKind.error))
            else if (contacts == null)
              const Padding(
                padding: EdgeInsets.all(30),
                child: Center(
                  child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: MColors.forest)),
                ),
              )
            else if (contacts.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 10, 18, 24),
                child: MEmptyState(
                  icon: Icons.forum_outlined,
                  tone: MTone.slate,
                  message: AppLocalizations.of(context).msgNobodyYet,
                ),
              )
            else
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 20),
                  children: [
                    for (final role in order)
                      if (groups[role] != null) ...[
                        Padding(
                          padding: const EdgeInsets.only(top: 12, bottom: 6),
                          child: Text(
                              // English plurals with an s; Urdu has no such suffix.
                              '${_roleLabel(context, role)}${AppLocalizations.of(context).isUrdu ? '' : 's'}${groups[role]!.length > 1 ? ' · ${groups[role]!.length}' : ''}',
                              style: MText.pill(color: MColors.muted, weight: FontWeight.w600)),
                        ),
                        for (final c in groups[role]!) ...[
                          MListRow(
                            leading: MAvatar(c.initials, size: 40, tone: _roleTone(role)),
                            title: c.name,
                            subtitle: c.parcelName,
                            trailing: const Icon(Icons.chevron_right, color: MColors.muted),
                            onTap: () => Navigator.of(context).pop(c),
                          ),
                          const SizedBox(height: 8),
                        ],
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
