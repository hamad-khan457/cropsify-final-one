import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
// AppText.urdu: a worker reads the assistant in Urdu, which Lexend cannot draw.
import '../theme.dart' show AppText;
import '../l10n/app_localizations.dart';
import '../widgets/assistant_bubble.dart';
import '../widgets/chat_photo.dart';
import '../widgets/manager_ui.dart';

class AiChatScreen extends StatefulWidget {
  const AiChatScreen({super.key});
  @override
  State<AiChatScreen> createState() => _AiChatScreenState();
}

class _AiChatScreenState extends State<AiChatScreen> {
  final input = TextEditingController();
  final scroll = ScrollController();

  @override
  void dispose() {
    input.dispose();
    scroll.dispose();
    super.dispose();
  }

  /// A plant photo diagnosed on this phone, sent with the next question (M9 FE-1).
  ChatPhoto? _photo;

  void _send([String? text]) {
    final app = context.read<AppState>();
    if (app.aiTyping) return;
    final l10n = AppLocalizations.of(context);
    final photo = _photo;
    var t = text ?? input.text;
    if (t.trim().isEmpty) {
      // A photo alone is a question: what is this, and what do I do?
      if (photo == null) return;
      t = l10n.chatPhotoDefaultQuestion;
    }
    app.sendChat(t, scanId: photo?.scan.id, imagePath: photo?.path, scanLabel: photo?.label(l10n));
    input.clear();
    if (photo != null) setState(() => _photo = null);
    Future.delayed(const Duration(milliseconds: 60), _scrollDown);
    Future.delayed(const Duration(milliseconds: 1250), _scrollDown);
  }

  Future<void> _attachPhoto() async {
    final photo = await pickChatPhoto(context);
    if (photo != null && mounted) setState(() => _photo = photo);
  }

  void _scrollDown() {
    if (!scroll.hasClients) return;
    scroll.animateTo(scroll.position.maxScrollExtent, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final l = app.langPack;
    final rtl = app.lang == 'ur';
    // Follow the answer down while it is being written.
    if (app.chat.isNotEmpty && app.chat.last.pending) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (scroll.hasClients) scroll.jumpTo(scroll.position.maxScrollExtent);
      });
    }

    return Directionality(
      textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
      child: Scaffold(
        backgroundColor: MColors.page,
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(MShape.gutter, 8, MShape.gutter, 8),
                child: Row(
                  children: [
                    MIconButton(
                      icon: rtl ? Icons.arrow_forward_rounded : Icons.arrow_back_rounded,
                      tooltip: 'Back',
                      onTap: () => Navigator.of(context).maybePop(),
                    ),
                    const SizedBox(width: 10),
                    const MIconBadge(Icons.auto_awesome, tone: MTone.brass),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(l.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: rtl ? AppText.urdu(size: 17, height: 1.4) : MText.cardTitle().copyWith(fontSize: 18)),
                          Text(l.online,
                              style: rtl
                                  ? AppText.urdu(size: 12, color: MColors.muted, height: 1.4)
                                  : MText.pill(color: MColors.muted, weight: FontWeight.w400)),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: AppLocalizations.of(context).assistantNewChat,
                      onPressed: app.aiTyping ? null : app.newChat,
                      icon: const Icon(Icons.add_comment_outlined, size: 20, color: MColors.forest),
                    ),
                    MChoiceChip(
                      label: app.lang == 'ur' ? 'اردو' : 'English',
                      selected: false,
                      icon: Icons.language,
                      onTap: app.toggleLang,
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView.builder(
                  controller: scroll,
                  padding: const EdgeInsets.fromLTRB(MShape.gutter, 8, MShape.gutter, 8),
                  itemCount: app.chat.length + (app.aiTyping ? 1 : 0),
                  itemBuilder: (context, i) {
                    if (i == app.chat.length) {
                      return const Padding(padding: EdgeInsets.only(bottom: 16, left: 4), child: _TypingDots());
                    }
                    final m = app.chat[i];
                    if (m.pending && m.text.isEmpty) return const SizedBox.shrink();
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: AssistantBubble(
                        message: m,
                        maxWidth: MediaQuery.of(context).size.width * .78,
                        // Only the latest question's choices can still be answered.
                        onOption: i == app.chat.length - 1 && !app.aiTyping ? _send : null,
                      ),
                    );
                  },
                ),
              ),
              // Quick questions, as outlined pills.
              SizedBox(
                height: 44,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: MShape.gutter),
                  children: [
                    for (final q in l.prompts)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(end: 8),
                        child: Material(
                          color: MColors.card,
                          shape: const StadiumBorder(side: BorderSide(color: Color(0xFFCFE0D2))),
                          child: InkWell(
                            customBorder: const StadiumBorder(),
                            onTap: () => _send(q),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 14),
                              child: Center(
                                child: Text(q,
                                    style: rtl
                                        ? AppText.urdu(size: 13, color: MColors.forest, height: 1)
                                        : MText.body(color: MColors.forest, weight: FontWeight.w500).copyWith(fontSize: 14)),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (_photo != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(MShape.gutter, 8, MShape.gutter, 0),
                  child: ChatPhotoPreview(photo: _photo!, onRemove: () => setState(() => _photo = null)),
                ),
              // The composer: a floating white pill.
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
                child: Container(
                  padding: const EdgeInsetsDirectional.fromSTEB(18, 6, 6, 6),
                  decoration: BoxDecoration(
                    color: MColors.card,
                    borderRadius: MShape.r(999),
                    boxShadow: MShape.navShadow,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: input,
                          onSubmitted: (_) => _send(),
                          style: rtl ? AppText.urdu(size: 15) : MText.body(),
                          decoration: InputDecoration(
                            isDense: true,
                            filled: false,
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            hintText: l.placeholder,
                            hintStyle: MText.body(color: MColors.muted),
                          ),
                        ),
                      ),
                      // The photo is read by the on-device model, so only a
                      // signed-in user (whose scan can be recorded) is offered it.
                      if (app.isAuthenticated && app.canScan) ChatPhotoButton(onTap: app.aiTyping ? null : _attachPhoto),
                      const SizedBox(width: 4),
                      MIconButton(
                        icon: rtl ? Icons.arrow_back_rounded : Icons.send_rounded,
                        tooltip: 'Send',
                        tone: const MTone(MColors.forest, Colors.white),
                        onTap: () => _send(),
                      ),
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
}

class _TypingDots extends StatefulWidget {
  const _TypingDots();
  @override
  State<_TypingDots> createState() => _TypingDotsState();
}

class _TypingDotsState extends State<_TypingDots> with SingleTickerProviderStateMixin {
  late final AnimationController c;
  @override
  void initState() {
    super.initState();
    c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat();
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 10,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: List.generate(3, (i) {
          return AnimatedBuilder(
            animation: c,
            builder: (context, _) {
              final t = (c.value + i * .2) % 1.0;
              final o = 0.25 + 0.75 * (t < .5 ? t * 2 : 2 - t * 2);
              return Padding(
                padding: const EdgeInsets.only(right: 5),
                child: Opacity(
                  opacity: o,
                  child: Container(
                      width: 6, height: 6, decoration: const BoxDecoration(shape: BoxShape.circle, color: MColors.barGood)),
                ),
              );
            },
          );
        }),
      ),
    );
  }
}
