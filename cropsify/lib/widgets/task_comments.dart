import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/task_comment_model.dart';
import '../state/app_state.dart';
import '../theme.dart';
import 'common.dart';
import 'report_sheet.dart';

/// The comment section of a task (M5 FE-3): the landowner and the manager talk
/// about the work here, and each is told when the other writes. Long-press
/// someone else's comment to report it.
class TaskComments extends StatefulWidget {
  final String taskId;
  const TaskComments({super.key, required this.taskId});

  @override
  State<TaskComments> createState() => _TaskCommentsState();
}

class _TaskCommentsState extends State<TaskComments> {
  final _input = TextEditingController();
  List<TaskComment>? _comments;
  String? _error;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final list = await context.read<AppState>().taskComments(widget.taskId);
      if (mounted) setState(() { _comments = list; _error = null; });
    } on AppException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      final c = await context.read<AppState>().addTaskComment(widget.taskId, text);
      _input.clear();
      if (mounted) setState(() { _comments = [...?_comments, c]; _error = null; });
    } on AppException catch (e) {
      if (mounted) setState(() => _error = e.errorFor('body') ?? e.message);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  static String _when(DateTime? t) {
    if (t == null) return '';
    String two(int n) => n.toString().padLeft(2, '0');
    return '${t.day}/${t.month} ${two(t.hour)}:${two(t.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final me = context.watch<AppState>().user?.id;
    final comments = _comments;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeaderRow(title: 'Comments', titleSize: 20,
            trailing: comments == null ? null : Kicker('${comments.length}')),
        const SizedBox(height: 8),
        if (comments != null && comments.isEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text('No comments yet. Ask a question or post an update.',
                style: AppText.sans(size: 12, color: AppColors.muted, weight: FontWeight.w400)),
          ),
        for (final c in comments ?? const <TaskComment>[])
          GestureDetector(
            onLongPress: c.authorId == me || c.hidden
                ? null
                : () => showReportSheet(context, target: ReportTarget.taskComment, entityId: c.id),
            child: Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: c.authorId == me ? AppColors.brassWash : AppColors.card,
                border: Border.all(color: AppColors.line),
                borderRadius: BorderRadius.circular(3),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${c.authorId == me ? 'You' : (c.authorName.isEmpty ? 'Someone' : c.authorName)}'
                      '  ·  ${_when(c.createdAt)}',
                      style: AppText.sans(size: 10.5, color: AppColors.muted, weight: FontWeight.w500)),
                  const SizedBox(height: 4),
                  Text(c.body ?? 'Comment removed by a moderator.',
                      style: AppText.sans(size: 13, color: c.hidden ? AppColors.faint : AppColors.ink,
                          weight: FontWeight.w400, height: 1.45)),
                ],
              ),
            ),
          ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(_error!, style: AppText.sans(size: 11.5, color: AppColors.clay)),
          ),
        Row(
          children: [
            Expanded(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: AppColors.card,
                  border: Border.all(color: const Color(0xFFCFC7B6)),
                  borderRadius: BorderRadius.circular(3),
                ),
                child: TextField(
                  controller: _input,
                  minLines: 1,
                  maxLines: 4,
                  maxLength: 1000,
                  style: AppText.sans(size: 13.5, weight: FontWeight.w400),
                  decoration: InputDecoration(
                    border: InputBorder.none,
                    counterText: '',
                    hintText: 'Write a comment…',
                    hintStyle: AppText.sans(size: 13.5, color: AppColors.faint, weight: FontWeight.w400),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              onPressed: _sending ? null : _send,
              tooltip: 'Send',
              icon: const Icon(Icons.send, color: AppColors.forest, size: 20),
            ),
          ],
        ),
      ],
    );
  }
}
