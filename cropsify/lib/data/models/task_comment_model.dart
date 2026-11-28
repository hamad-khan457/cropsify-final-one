/// A comment on a task (M5 FE-3): the landowner and the manager talking about it.
class TaskComment {
  final String id;
  final String? authorId;
  final String authorName;
  final String? authorRole;

  /// Null when a moderator hid it; the comment keeps its place in the thread.
  final String? body;
  final DateTime? createdAt;

  const TaskComment({
    required this.id,
    this.authorId,
    this.authorName = '',
    this.authorRole,
    this.body,
    this.createdAt,
  });

  factory TaskComment.fromJson(Map<String, dynamic> j) => TaskComment(
        id: j['id'] as String,
        authorId: j['author_id'] as String?,
        authorName: (j['author_name'] as String?) ?? '',
        authorRole: j['author_role'] as String?,
        body: j['body'] as String?,
        createdAt: DateTime.tryParse('${j['created_at']}')?.toLocal(),
      );

  bool get hidden => body == null;
}
