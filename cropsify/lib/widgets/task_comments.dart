import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/task_comment_model.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import 'common.dart' show styleFor;
import 'manager_ui.dart';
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
        Row(children: [
          const MIconBadge(Icons.forum_outlined, size: 36),
          const SizedBox(width: 10),
          Expanded(child: Text('Comments', style: MText.body(weight: FontWeight.w600).copyWith(fontSize: 16))),
          if (comments != null) MPill('${comments.length}', tone: MTone.leaf),
        ]),
        const SizedBox(height: 10),
        if (comments != null && comments.isEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text('No comments yet. Ask a question or post an update.', style: MText.secondary()),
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
                color: c.authorId == me ? MColors.leafWash : MColors.field,
                borderRadius: MShape.r(MShape.field),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                      '${c.authorId == me ? 'You' : (c.authorName.isEmpty ? 'Someone' : c.authorName)}'
                      '  ·  ${_when(c.createdAt)}',
                      style: MText.pill(color: c.authorId == me ? MColors.forest : MColors.muted)),
                  const SizedBox(height: 4),
                  Text(c.body ?? 'Comment removed by a moderator.',
                      style: styleFor(c.body ?? '', MText.body(color: c.hidden ? MColors.muted : MColors.ink).copyWith(fontSize: 14),
                          minUrdu: 14)),
                ],
              ),
            ),
          ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: MBanner(_error!, kind: MBannerKind.error),
          ),
        const SizedBox(height: 4),
        Container(
          padding: const EdgeInsetsDirectional.fromSTEB(14, 2, 4, 2),
          decoration: BoxDecoration(
            color: MColors.field,
            border: Border.all(color: MColors.fieldBorder),
            borderRadius: MShape.r(24),
          ),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _input,
                  minLines: 1,
                  maxLines: 4,
                  maxLength: 1000,
                  style: MText.body(),
                  cursorColor: MColors.forest,
                  decoration: InputDecoration(
                    isDense: true,
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    counterText: '',
                    hintText: 'Write a comment…',
                    hintStyle: MText.body(color: MColors.muted),
                  ),
                ),
              ),
              IconButton(
                onPressed: _sending ? null : _send,
                tooltip: 'Send',
                icon: const Icon(Icons.send_rounded, color: MColors.forest, size: 22),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
