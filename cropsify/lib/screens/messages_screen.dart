import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'thread_screen.dart';

class MessagesScreen extends StatelessWidget {
  const MessagesScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final threads = context.watch<AppState>().threads;
    return Scaffold(
      backgroundColor: AppColors.paper,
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
              child: threads.isEmpty
                  ? Center(child: Text('No conversations yet.', style: AppText.sans(size: 12.5, color: AppColors.faint)))
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(22, 0, 22, 30),
                      itemCount: threads.length,
                      itemBuilder: (context, i) {
                        final t = threads[i];
                        final last = t.messages.isNotEmpty ? t.messages.last : null;
                        return InkWell(
                          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ThreadScreen(thread: t))),
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 2),
                            decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.ink))),
                            child: Row(
                              children: [
                                Container(
                                  width: 46,
                                  height: 46,
                                  decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: AppColors.brass)),
                                  child: Center(child: Text(t.initials, style: AppText.serif(size: 14))),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(t.name, style: AppText.serif(size: 19, height: 1.1)),
                                      const SizedBox(height: 3),
                                      Kicker(t.sub, size: 9, track: .12),
                                      const SizedBox(height: 6),
                                      Text(
                                        last == null ? '' : (last.voice ? 'Voice note · ${last.dur}' : last.text),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: AppText.sans(size: 12, color: AppColors.muted, weight: FontWeight.w400),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 14),
                                Container(
                                  width: 6,
                                  height: 6,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: t.unread > 0 ? AppColors.clay : Colors.transparent,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
