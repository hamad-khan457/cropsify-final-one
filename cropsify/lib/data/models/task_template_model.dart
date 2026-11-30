import '../../models.dart';

/// A saved task form (M5 FE-6): what a task says, without where, who or when.
///
/// Templates belong to the user who saved them (`task_templates.owner_id`), so a
/// manager's "Aphid spray" is theirs and a landowner's are the landowner's.
/// Using one fills the New Task form; the parcel, assignee and due date are
/// still chosen each time, because those are what change.
class TaskTemplate {
  final String id;
  final String title;
  final String? instructions;
  final String? successCriteria;
  final Priority priority;

  const TaskTemplate({
    required this.id,
    required this.title,
    this.instructions,
    this.successCriteria,
    this.priority = Priority.medium,
  });

  factory TaskTemplate.fromJson(Map<String, dynamic> j) => TaskTemplate(
        id: j['id'] as String,
        title: j['title'] as String? ?? '',
        instructions: j['instructions'] as String?,
        successCriteria: j['success_criteria'] as String?,
        priority: switch (j['priority']) {
          'high' => Priority.high,
          'low' => Priority.low,
          _ => Priority.medium,
        },
      );
}
