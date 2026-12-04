import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../l10n/app_localizations.dart';
import '../widgets/assistant_bubble.dart';
import '../widgets/chat_photo.dart';
import '../widgets/common.dart';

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
        backgroundColor: AppColors.paper,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 4, 22, 16),
            child: Column(
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    BackSquareButton(onTap: () => Navigator.of(context).maybePop()),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(l.online.toUpperCase(), style: AppText.kicker(size: 9)),
                          const SizedBox(height: 4),
                          Text(l.title, style: AppText.serif(size: 24)),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: AppLocalizations.of(context).assistantNewChat,
                      onPressed: app.aiTyping ? null : app.newChat,
                      icon: const Icon(Icons.add_comment_outlined, size: 18, color: AppColors.forest),
                    ),
                    const SizedBox(width: 4),
                    OutlinedButton(
                      onPressed: app.toggleLang,
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(color: AppColors.line2),
                        shape: context.corners.border,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.language, size: 14, color: AppColors.forest),
                          const SizedBox(width: 8),
                          Text(app.lang == 'ur' ? 'اردو' : 'English', style: AppText.sans(size: 9.5, weight: FontWeight.w600)),
                        ],
                      ),
                    ),
                  ],
                ),
                Expanded(
                  child: Container(
                    margin: const EdgeInsets.only(top: 10),
                    decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.line))),
                    child: ListView.builder(
                      controller: scroll,
                      padding: const EdgeInsets.only(top: 18),
                      itemCount: app.chat.length + (app.aiTyping ? 1 : 0),
                      itemBuilder: (context, i) {
                        if (i == app.chat.length) {
                          return const Padding(padding: EdgeInsets.only(bottom: 16, left: 2), child: _TypingDots());
                        }
                        final m = app.chat[i];
                        if (m.pending && m.text.isEmpty) return const SizedBox.shrink();
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 16),
                          child: AssistantBubble(
                            message: m,
                            maxWidth: MediaQuery.of(context).size.width * .72,
                            // Only the latest question's choices can still be answered.
                            onOption: i == app.chat.length - 1 && !app.aiTyping ? _send : null,
                          ),
                        );
                      },
                    ),
                  ),
                ),
                SizedBox(
                  height: 44,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: l.prompts
                        .map((q) => Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: OutlinedButton(
                                onPressed: () => _send(q),
                                style: OutlinedButton.styleFrom(
                                  side: const BorderSide(color: AppColors.line2),
                                  shape: context.corners.border,
                                  padding: const EdgeInsets.symmetric(horizontal: 13),
                                ),
                                child: Text(q, style: rtl ? AppText.urdu(size: 13, color: AppColors.moss, height: 1) : AppText.sans(size: 11, color: AppColors.moss, weight: FontWeight.w500)),
                              ),
                            ))
                        .toList(),
                  ),
                ),
                const SizedBox(height: 10),
                if (_photo != null)
                  ChatPhotoPreview(photo: _photo!, onRemove: () => setState(() => _photo = null)),
                Container(
                  padding: const EdgeInsets.only(top: 14),
                  decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.ink))),
                  child: Row(
                    children: [
                      // The photo is read by the on-device model, so only a signed-in
                      // user (whose scan can be recorded) is offered it, and never the
                      // landowner, who does not scan.
                      if (app.isAuthenticated && app.canScan)
                        ChatPhotoButton(onTap: app.aiTyping ? null : _attachPhoto),
                      Expanded(
                        child: TextField(
                          controller: input,
                          onSubmitted: (_) => _send(),
                          style: rtl ? AppText.urdu(size: 15) : AppText.sans(size: 14, weight: FontWeight.w400),
                          decoration: InputDecoration(
                            isDense: true,
                            border: InputBorder.none,
                            hintText: l.placeholder,
                            hintStyle: AppText.sans(size: 13, color: AppColors.faint, weight: FontWeight.w400),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      InkWell(
                        onTap: () => _send(),
                        child: Container(
                          width: 40,
                          height: 40,
                          decoration: const BoxDecoration(shape: BoxShape.circle, color: AppColors.forest),
                          child: const Icon(Icons.arrow_forward, size: 16, color: AppColors.cream),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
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
      height: 8,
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
                  child: Container(width: 4, height: 4, decoration: const BoxDecoration(shape: BoxShape.circle, color: AppColors.brass)),
                ),
              );
            },
          );
        }),
      ),
    );
  }
}
