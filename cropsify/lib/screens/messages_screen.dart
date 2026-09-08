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
            SubScreenHeader(title: 'Messages'),
            Expanded(
              child: threads.isEmpty
                  ? Center(child: Text('No conversations yet.', style: AppText.sans(size: 12.5, color: AppColors.faint)))
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(22, 4, 22, 26),
                      itemCount: threads.length,
                      itemBuilder: (context, i) {
                        final t = threads[i];
                        final last = t.messages.isNotEmpty ? t.messages.last : null;
                        return InkWell(
                          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ThreadScreen(thread: t))),
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
                            child: Row(
                              children: [
                                Container(
                                  width: 44,
                                  height: 44,
                                  decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: AppColors.brass)),
                                  child: Center(child: Text(t.initials, style: AppText.serif(size: 14))),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(t.name, style: AppText.sans(size: 14, weight: FontWeight.w700)),
                                      const SizedBox(height: 3),
                                      Text(
                                        last == null ? t.sub : (last.voice ? 'Voice note · ${last.dur}' : last.text),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: AppText.sans(size: 12, color: AppColors.muted, weight: FontWeight.w400),
                                      ),
                                    ],
                                  ),
                                ),
                                const Icon(Icons.chevron_right, size: 16, color: Color(0xFFC3CBC4)),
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
