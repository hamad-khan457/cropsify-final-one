import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

class ThreadScreen extends StatefulWidget {
  final ThreadInfo thread;
  const ThreadScreen({super.key, required this.thread});
  @override
  State<ThreadScreen> createState() => _ThreadScreenState();
}

class _ThreadScreenState extends State<ThreadScreen> {
  final input = TextEditingController();
  final scroll = ScrollController();

  @override
  void dispose() {
    input.dispose();
    scroll.dispose();
    super.dispose();
  }

  void _send() {
    final t = input.text;
    if (t.trim().isEmpty) return;
    context.read<AppState>().sendThreadMessage(widget.thread, t);
    input.clear();
    Future.delayed(const Duration(milliseconds: 60), () {
      if (scroll.hasClients) scroll.animateTo(scroll.position.maxScrollExtent, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
    });
  }

  @override
  Widget build(BuildContext context) {
    context.watch<AppState>();
    final t = widget.thread;
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 4, 22, 12),
              child: Row(
                children: [
                  BackSquareButton(onTap: () => Navigator.of(context).maybePop()),
                  const SizedBox(width: 14),
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: AppColors.brass)),
                    child: Center(child: Text(t.initials, style: AppText.serif(size: 14))),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(t.name, style: AppText.serif(size: 19, height: 1.1)),
                        const SizedBox(height: 2),
                        Kicker(t.sub, size: 9),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const ThinDivider(),
            Expanded(
              child: ListView.builder(
                controller: scroll,
                padding: const EdgeInsets.fromLTRB(22, 18, 22, 12),
                itemCount: t.messages.length,
                itemBuilder: (context, i) {
                  final m = t.messages[i];
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: Align(
                      alignment: m.me ? Alignment.centerRight : Alignment.centerLeft,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * .72),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                          decoration: BoxDecoration(
                            color: m.me ? AppColors.forest : AppColors.card,
                            border: Border.all(color: m.me ? AppColors.forest : AppColors.line),
                            borderRadius: BorderRadius.circular(3),
                          ),
                          child: m.voice
                              ? Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.graphic_eq, size: 16, color: m.me ? AppColors.cream : AppColors.forest),
                                    const SizedBox(width: 10),
                                    Text(m.dur, style: AppText.sans(size: 12.5, color: m.me ? AppColors.cream : AppColors.ink, weight: FontWeight.w600)),
                                  ],
                                )
                              : Text(m.text, style: AppText.sans(size: 13.5, color: m.me ? AppColors.cream : AppColors.ink, weight: FontWeight.w400, height: 1.55)),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(22, 12, 22, 16),
              decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.ink))),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: input,
                      onSubmitted: (_) => _send(),
                      style: AppText.sans(size: 14, weight: FontWeight.w400),
                      decoration: InputDecoration(
                        isDense: true,
                        border: InputBorder.none,
                        hintText: 'Message…',
                        hintStyle: AppText.sans(size: 13, color: AppColors.faint, weight: FontWeight.w400),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  InkWell(
                    onTap: _send,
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
    );
  }
}
