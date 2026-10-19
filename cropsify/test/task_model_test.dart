import 'package:flutter_test/flutter_test.dart';
import 'package:cropsify/data/models/task_model.dart';
import 'package:cropsify/data/models/manager_model.dart';
import 'package:cropsify/models.dart';

/// The wire format is the contract, and it has two traps the backend tests
/// cannot catch from this side: DECIMAL columns arrive as strings through the pg
/// driver, and DATE columns arrive as plain 'YYYY-MM-DD' rather than timestamps.
void main() {
  group('TaskModel.fromJson', () {
    // A detail-endpoint payload, with the nested collections only it returns.
    final detail = <String, dynamic>{
      'id': 'a1',
      'parcel_id': 'p1',
      'parcel_name': 'Plot A',
      'title': 'Apply urea',
      'instructions': 'One bag per acre, before the rain.',
      'priority': 'high',
      'status': 'pending_review',
      'due_at': '2026-04-02T09:00:00.000Z',
      'source': 'satellite',
      'assigned_to': 'm1',
      'assignee_name': 'Asif Khalil',
      'submitted_at': '2026-03-27T14:00:00.000Z',
      'created_at': '2026-03-25T08:00:00.000Z',
      'subtasks': [
        {'id': 's1', 'task_id': 'a1', 'title': 'Open canal gates', 'is_done': true},
        {'id': 's2', 'task_id': 'a1', 'title': 'Close gates', 'is_done': false},
      ],
      'events': [
        {'id': 'e1', 'action': 'created', 'to_status': 'pending'},
        {'id': 'e2', 'action': 'submitted', 'from_status': 'in_progress'},
      ],
      'attachments': [
        {'id': 'att1', 'mime_type': 'image/jpeg'},
      ],
    };

    test('reads the detail payload whole', () {
      final t = TaskModel.fromJson(detail);

      expect(t.id, 'a1');
      expect(t.title, 'Apply urea');
      expect(t.status, 'pending_review');
      expect(t.priority, 'high');
      expect(t.subtasks, hasLength(2));
      expect(t.subtasks.first.isDone, isTrue);
      expect(t.events, hasLength(2));
      expect(t.attachmentCount, 1);
    });

    test('keeps each proof photo, with where and when it was taken', () {
      final t = TaskModel.fromJson({
        ...detail,
        'attachments': [
          {'id': 'att1', 'client_lat': '31.420000', 'client_lng': '73.080000',
           'client_captured_at': '2026-03-27T13:50:00.000Z'},
          {'id': 'att2', 'client_lat': null, 'client_lng': null},
        ],
      });

      expect(t.photos.map((p) => p.id), ['att1', 'att2']);
      // DECIMAL arrives as a string through pg.
      expect(t.photos.first.lat, 31.42);
      expect(t.photos.first.capturedAt, isNotNull);
      expect(t.photos.last.lat, isNull);
      expect(t.attachmentCount, 2);
    });

    test('carries who each job was given to, into the view model', () {
      final t = TaskModel.fromJson({
        ...detail,
        'subtasks': [
          {'id': 's1', 'task_id': 'a1', 'title': 'Buy potassium', 'is_done': false,
           'assigned_worker_id': 'w1', 'assigned_worker_name': 'Asif'},
          {'id': 's2', 'task_id': 'a1', 'title': 'Spread it', 'is_done': false},
        ],
      });

      final jobs = t.subtasks.map((s) => s.toSubtask()).toList();
      expect(jobs.first.workerId, 'w1');
      expect(jobs.first.workerName, 'Asif');
      expect(jobs.last.workerName, isNull);
    });

    test('reads a list row, which carries counts instead of collections', () {
      final t = TaskModel.fromJson({
        'id': 'a2', 'parcel_id': 'p1', 'title': 'Irrigation',
        'priority': 'medium', 'status': 'pending', 'source': 'landowner',
        'subtask_count': 3, 'subtasks_done': 1,
      });

      expect(t.subtasks, isEmpty);
      expect(t.subtaskCount, 3);
      expect(t.subtasksDone, 1);
      expect(t.attachmentCount, 0);
    });

    test('maps every backend status onto the view enum', () {
      TaskStatus statusOf(String raw) => TaskModel.fromJson({
            'id': 'x', 'parcel_id': 'p', 'title': 't',
            'priority': 'medium', 'source': 'landowner', 'status': raw,
          }).toTaskItem().status;

      expect(statusOf('pending'), TaskStatus.assigned);
      expect(statusOf('in_progress'), TaskStatus.inProgress);
      expect(statusOf('done'), TaskStatus.done);
      expect(statusOf('pending_review'), TaskStatus.pendingReview);
      expect(statusOf('approved'), TaskStatus.approved);
      expect(statusOf('needs_redo'), TaskStatus.rejected);
      // No view-model equivalent; it reads closest to rejected.
      expect(statusOf('cancelled'), TaskStatus.rejected);
    });

    test('sends back only the statuses a manager may set directly', () {
      // Approval, rejection and cancellation have their own endpoints — sending
      // them through /status would be refused by the server.
      expect(TaskModel.wireStatus(TaskStatus.assigned), 'pending');
      expect(TaskModel.wireStatus(TaskStatus.inProgress), 'in_progress');
      expect(TaskModel.wireStatus(TaskStatus.done), 'done');
      expect(TaskModel.wireStatus(TaskStatus.approved), isNull);
      expect(TaskModel.wireStatus(TaskStatus.rejected), isNull);
    });

    test('converts to the view model the task screens already render', () {
      final item = TaskModel.fromJson(detail).toTaskItem();

      expect(item.id, 'a1');
      expect(item.parcel, 'Plot A');
      expect(item.mgr, 'Asif Khalil');
      expect(item.status, TaskStatus.pendingReview);
      expect(item.priority, Priority.high);
      expect(item.proof, 1);
      expect(item.subtasks, hasLength(2));
      expect(item.subtasks.first.done, isTrue);
      expect(item.details, contains('One bag per acre'));
    });

    test('shows a dash rather than "null" for an unassigned task', () {
      final item = TaskModel.fromJson({
        'id': 'x', 'parcel_id': 'p', 'title': 't',
        'priority': 'low', 'status': 'pending', 'source': 'landowner',
      }).toTaskItem();

      expect(item.parcel, '—');
      expect(item.mgr, 'Unassigned');
      expect(item.due, isEmpty);
    });

    test('knows an overdue task from a merely open one', () {
      TaskModel withDue(String due, String status) => TaskModel.fromJson({
            'id': 'x', 'parcel_id': 'p', 'title': 't', 'priority': 'high',
            'source': 'landowner', 'status': status, 'due_at': due,
          });

      expect(withDue('2020-01-01T00:00:00.000Z', 'pending').isOverdue, isTrue);
      expect(withDue('2099-01-01T00:00:00.000Z', 'pending').isOverdue, isFalse);
      // An approved task that ran late is finished, not outstanding.
      expect(withDue('2020-01-01T00:00:00.000Z', 'approved').isOverdue, isFalse);
    });

    test('flags the tasks an agent raised rather than a person', () {
      bool automatic(String source) => TaskModel.fromJson({
            'id': 'x', 'parcel_id': 'p', 'title': 't', 'priority': 'high',
            'status': 'pending', 'source': source,
          }).isAutomatic;

      // FR5.15: the manager screens badge these differently.
      expect(automatic('satellite'), isTrue);
      expect(automatic('weather'), isTrue);
      expect(automatic('calendar'), isTrue);
      expect(automatic('landowner'), isFalse);
      expect(automatic('manager'), isFalse);
    });
  });

  group('ManagerModel.fromJson', () {
    test('reads a search row, parsing the string decimals pg returns', () {
      final m = ManagerModel.fromJson({
        'id': 'm1',
        'full_name': 'Asif Khalil',
        'location': 'Rawalpindi',
        'years_experience': 8,
        'specializations': ['Wheat', 'Maize'],
        // DECIMAL comes back as a string; parsed, not cast.
        'avg_rating': '4.8',
        'rating_count': 12,
        'assigned_parcels': 3,
      });

      expect(m.id, 'm1');
      expect(m.avgRating, 4.8);
      expect(m.specializations, ['Wheat', 'Maize']);
      expect(m.assignedParcels, 3);
      expect(m.assignmentId, isNull);
    });

    test('reads an assignment row, where the ids swap roles', () {
      // A search row is keyed by `id`; an assignment row carries the manager's
      // id as `manager_id` and its own id as `id`.
      final m = ManagerModel.fromJson({
        'id': 'assignment-1',
        'manager_id': 'm1',
        'full_name': 'Asif Khalil',
        'permission_level': 'full',
        'max_expense_amount': '20000.00',
        'can_create_tasks': false,
      });

      expect(m.id, 'm1');
      expect(m.assignmentId, 'assignment-1');
      expect(m.permissionLevel, 'full');
      expect(m.maxExpenseAmount, 20000);
      expect(m.canCreateTasks, isFalse);
    });

    test('builds initials, including from a single-word name', () {
      String initialsOf(String name) =>
          ManagerModel.fromJson({'id': 'x', 'full_name': name}).initials;

      expect(initialsOf('Asif Khalil'), 'AK');
      expect(initialsOf('Muhammad Raza Khan'), 'MK');
      expect(initialsOf('Asif'), 'A');
      expect(initialsOf(''), '?');
    });

    test('keeps an unrated manager distinguishable from a badly rated one', () {
      final m = ManagerModel.fromJson({'id': 'x', 'full_name': 'New Manager'});
      expect(m.avgRating, isNull);
      expect(m.ratingCount, 0);
    });
  });

  group('ManagerPerformance.fromJson', () {
    test('carries how much of the score the server could actually measure', () {
      final p = ManagerPerformance.fromJson({
        'managerId': 'm1',
        'score': 87,
        'scoreBasis': {
          'coverage': 0.8,
          'measuredComponents': ['taskCompletion', 'timeliness', 'manualRating'],
        },
        'components': {
          'expenseAccuracy': {'value': null, 'available': false},
        },
        'assignedParcels': 2,
        'tasks': {'total': 10, 'approved': 9, 'on_time': 8, 'escalated': 1},
        'ratings': {'avgStars': 4.5, 'count': 3},
      });

      expect(p.score, 87);
      expect(p.coverage, 0.8);
      // 87 built from four components is a different claim from 87 built from
      // three, and the screen has to say which it is holding.
      expect(p.isPartial, isTrue);
      expect(p.completionRate, 90);
      expect(p.measuredComponents, contains('timeliness'));
    });

    test('reports an unmeasured manager as unscored, not as failing', () {
      final p = ManagerPerformance.fromJson({
        'managerId': 'm1',
        'score': null,
        'scoreBasis': {'coverage': 0, 'measuredComponents': []},
        'components': {},
        'assignedParcels': 1,
        'tasks': {'total': 0},
        'ratings': {},
      });

      expect(p.score, isNull);
      expect(p.completionRate, isNull);
      // isPartial is about a score that exists but rests on little; there is no
      // score here at all.
      expect(p.isPartial, isFalse);
    });
  });
}
