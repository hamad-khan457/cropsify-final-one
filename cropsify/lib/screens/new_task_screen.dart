import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/manager_model.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// Create and assign a task (FR5.1, ER14).
///
/// This screen used to insert a `TaskItem` straight into memory: the task looked
/// created, was never sent anywhere, and vanished on restart. It now posts to
/// `/tasks`, which is why the pickers are what they are:
///
/// * **Parcels come from the server**, never `SampleData` — a sample parcel id is
///   not a real UUID, so a picker offering one can only produce a failed request.
/// * **Assignees are the managers on the chosen parcel.** The API rejects an
///   assignee with no access to it, rather than creating a task nobody can open,
///   so the list has to be parcel-dependent and reload when the parcel changes.
/// * A manager whose landowner cleared `can_create_tasks` is told here instead of
///   finding out from a 403 after filling the form in.
class NewTaskScreen extends StatefulWidget {
  /// Pre-selects a parcel when opened from one.
  final String? parcelId;
  const NewTaskScreen({super.key, this.parcelId});

  @override
  State<NewTaskScreen> createState() => _NewTaskScreenState();
}

const _recurrences = ['none', 'daily', 'weekly', 'monthly'];

class _NewTaskScreenState extends State<NewTaskScreen> {
  final title = TextEditingController();
  final details = TextEditingController();
  final criteria = TextEditingController();

  String? parcelId;
  String? assigneeId;
  Priority priority = Priority.medium;
  DateTime? dueAt;
  String recurrence = 'none';

  /// Managers on the selected parcel. Null while loading, empty when the parcel
  /// has none — which is not an error: an unassigned task is valid.
  List<ManagerModel>? _managers;
  bool _managersFailed = false;

  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final choices = context.read<AppState>().parcelChoices;
    parcelId = widget.parcelId ??
        (choices.length == 1 ? choices.first.id : null);
    if (parcelId != null) _loadManagers(parcelId!);
  }

  @override
  void dispose() {
    title.dispose();
    details.dispose();
    criteria.dispose();
    super.dispose();
  }

  Future<void> _loadManagers(String id) async {
    setState(() {
      _managers = null;
      _managersFailed = false;
      assigneeId = null;
    });
    try {
      final list = await context.read<AppState>().managersOnParcel(id);
      if (mounted && parcelId == id) setState(() => _managers = list);
    } on AppException {
      // Not fatal: the task can be created unassigned. Saying "could not check"
      // is honest; showing an empty list would claim the parcel has no managers.
      if (mounted && parcelId == id) setState(() => _managersFailed = true);
    }
  }

  Future<void> _pickDue() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: dueAt ?? now.add(const Duration(days: 1)),
      // No past due dates: a task created already overdue would be escalated by
      // the scheduler within the half hour.
      firstDate: now,
      lastDate: now.add(const Duration(days: 365)),
    );
    if (picked == null || !mounted) return;
    // 17:00 local — the end of a working day, not midnight, which would read as
    // the day before to anyone glancing at it.
    setState(() => dueAt = DateTime(picked.year, picked.month, picked.day, 17));
  }

  Future<void> _create() async {
    final app = context.read<AppState>();

    if (title.text.trim().isEmpty) {
      setState(() => _error = 'Enter a task title');
      return;
    }

    // Before sign-in there is no server to post to. The local insert is kept for
    // that path, but it says plainly that it is local.
    if (!app.isAuthenticated) {
      app.addTask(TaskItem(
        id: 't${DateTime.now().millisecondsSinceEpoch}',
        title: title.text.trim(),
        parcel: _selectedChoice(app)?.name ?? '—',
        mgr: _assigneeName() ?? 'Unassigned',
        status: TaskStatus.assigned,
        proof: 0,
        priority: priority,
        due: dueAt == null ? '' : _dayLabel(dueAt!),
        from: 'You',
        details: details.text.trim(),
      ));
      showToast(context, 'Saved on this device only — sign in to assign it');
      Navigator.of(context).maybePop();
      return;
    }

    if (parcelId == null) {
      setState(() => _error = 'Pick the parcel this task is on');
      return;
    }

    setState(() { _saving = true; _error = null; });
    try {
      await app.createTask(
        parcelId: parcelId!,
        title: title.text.trim(),
        instructions: details.text.trim().isEmpty ? null : details.text.trim(),
        successCriteria: criteria.text.trim().isEmpty ? null : criteria.text.trim(),
        assignedTo: assigneeId,
        priority: priority,
        dueAt: dueAt,
        recurrence: recurrence,
      );
      if (!mounted) return;
      showToast(context, assigneeId == null
          ? 'Task created'
          : 'Task created & assigned to ${_assigneeName()}');
      Navigator.of(context).maybePop();
    } on AppException catch (e) {
      // Field-specific first: "Validation failed" tells a farmer nothing, and the
      // backend returns errors: [{field, message}] for exactly this.
      if (mounted) {
        setState(() => _error = e.errorFor('assignedTo')
            ?? e.errorFor('title')
            ?? e.errorFor('parcelId')
            ?? e.errorFor('dueAt')
            ?? e.message);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  ParcelChoice? _selectedChoice(AppState app) =>
      app.parcelChoices.where((c) => c.id == parcelId).firstOrNull;

  String? _assigneeName() =>
      _managers?.where((m) => m.id == assigneeId).firstOrNull?.fullName;

  String _dayLabel(DateTime d) {
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
                    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${d.day} ${months[d.month - 1]}';
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final choices = app.parcelChoices;
    final selected = _selectedChoice(app);
    final blocked = selected != null && !selected.canCreateTasks;

    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            const SubScreenHeader(title: 'Create task'),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 14, 22, 20),
                children: [
                  UnderlineField(
                    label: 'Task title',
                    hint: 'e.g. Apply potassium spray',
                    controller: title,
                  ),
                  const SizedBox(height: 22),

                  const FieldLabel('Instructions'),
                  const SizedBox(height: 8),
                  _multiline(details, 'Quantities, method, anything the manager needs…', 4),
                  const SizedBox(height: 22),

                  // Separate from the instructions because the review flow turns
                  // on it: FR5.9 lets the landowner reject work, and a reviewer
                  // who cannot see what "done" meant is guessing.
                  const FieldLabel('What does done look like?'),
                  const SizedBox(height: 6),
                  Text(
                    'Shown to whoever reviews the work. Optional, but a task '
                    'without it can only be judged on how it looks in a photo.',
                    style: AppText.sans(
                        size: 11.5, color: AppColors.muted,
                        weight: FontWeight.w400, height: 1.55),
                  ),
                  const SizedBox(height: 8),
                  _multiline(criteria, 'e.g. All 12 acres sprayed, no runoff into the channel', 2),
                  const SizedBox(height: 22),

                  const FieldLabel('Parcel'),
                  const SizedBox(height: 10),
                  if (choices.isEmpty)
                    _hint(app.parcelsLoading
                        ? 'Loading your parcels…'
                        : 'No parcels yet. Register one before creating tasks.')
                  else
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: choices.map((c) {
                        return _chip(c.name, parcelId == c.id, () {
                          setState(() => parcelId = c.id);
                          _loadManagers(c.id);
                        });
                      }).toList(),
                    ),

                  if (blocked) ...[
                    const SizedBox(height: 12),
                    _notice('Your landowner has not given you permission to create '
                        'tasks on ${selected.name}.'),
                  ],

                  const SizedBox(height: 22),
                  const FieldLabel('Assign to'),
                  const SizedBox(height: 10),
                  _assigneePicker(),

                  const SizedBox(height: 22),
                  const FieldLabel('Priority'),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    children: Priority.values.map((p) {
                      return _chip(p.label, priority == p,
                          () => setState(() => priority = p), wide: true);
                    }).toList(),
                  ),

                  const SizedBox(height: 22),
                  const FieldLabel('Due'),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      _chip(dueAt == null ? 'Pick a date' : _dayLabel(dueAt!),
                          dueAt != null, _pickDue),
                      if (dueAt != null) ...[
                        const SizedBox(width: 8),
                        _chip('Clear', false, () => setState(() => dueAt = null)),
                      ],
                    ],
                  ),
                  const SizedBox(height: 6),
                  _hint(dueAt == null
                      ? 'Without a due date nothing is ever overdue, so this task '
                        'can never be escalated.'
                      : 'If it is still open 24 hours past this date, the '
                        'landowner and the assignee are both told.'),

                  const SizedBox(height: 22),
                  const FieldLabel('Repeat'),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: _recurrences.map((r) {
                      return _chip(r == 'none' ? 'Once' : _titleCase(r),
                          recurrence == r, () => setState(() => recurrence = r));
                    }).toList(),
                  ),
                  if (recurrence != 'none') ...[
                    const SizedBox(height: 6),
                    _hint(dueAt == null
                        ? 'The next one appears once this is approved or cancelled. '
                          'Without a due date it is counted from that moment, so '
                          'the schedule drifts — set a date to keep it fixed.'
                        : 'The next one appears once this is approved or '
                          'cancelled, counted forward from the due date above so a '
                          'late approval does not drag the schedule with it.'),
                  ],

                  if (_error != null) ...[
                    const SizedBox(height: 18),
                    _notice(_error!),
                  ],
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(22, 14, 22, 30),
              decoration: const BoxDecoration(
                color: AppColors.paper,
                border: Border(top: BorderSide(color: AppColors.line)),
              ),
              child: PrimaryButton(
                label: 'Create & assign task',
                height: 56,
                loading: _saving,
                onTap: _saving || blocked ? null : _create,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _assigneePicker() {
    if (parcelId == null) {
      return _hint('Pick a parcel first — only its managers can be assigned.');
    }
    if (_managersFailed) {
      return _hint('Could not load the managers on this parcel. You can still '
          'create the task unassigned.');
    }
    if (_managers == null) return _hint('Loading managers…');
    if (_managers!.isEmpty) {
      return _hint('No managers on this parcel yet. The task will be created '
          'unassigned and you can assign it later.');
    }
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final m in _managers!)
          _chip(m.fullName, assigneeId == m.id, () => setState(() => assigneeId = m.id)),
        _chip('Unassigned', assigneeId == null, () => setState(() => assigneeId = null)),
      ],
    );
  }

  Widget _multiline(TextEditingController c, String hint, int lines) {
    return TextField(
      controller: c,
      maxLines: lines,
      style: AppText.sans(
          size: 14, color: AppColors.ink, weight: FontWeight.w400, height: 1.5),
      cursorColor: AppColors.brass,
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: AppText.sans(size: 14, color: AppColors.faint, weight: FontWeight.w400),
        filled: true,
        fillColor: AppColors.card,
        contentPadding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        border: const OutlineInputBorder(borderSide: BorderSide(color: AppColors.hair)),
        enabledBorder: const OutlineInputBorder(borderSide: BorderSide(color: AppColors.hair)),
        focusedBorder: const OutlineInputBorder(borderSide: BorderSide(color: AppColors.brass)),
      ),
    );
  }

  Widget _hint(String text) => Text(text,
      style: AppText.sans(
          size: 11.5, color: AppColors.faint, weight: FontWeight.w400, height: 1.55));

  Widget _notice(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.clayWash,
        border: Border.all(color: AppColors.clay.withOpacity(.35)),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Text(text,
          style: AppText.sans(
              size: 12, color: AppColors.clay, weight: FontWeight.w500, height: 1.55)),
    );
  }

  String _titleCase(String s) => s[0].toUpperCase() + s.substring(1);

  /// Option chip: brass-wash fill when picked, matching the mock's selected state.
  Widget _chip(String label, bool on, VoidCallback onTap, {bool wide = false}) {
    return InkWell(
      onTap: onTap,
      child: Container(
        // Priority chips are padded 16px either side; the rest 14px.
        padding: EdgeInsets.symmetric(horizontal: wide ? 16 : 14, vertical: 10),
        decoration: BoxDecoration(
          color: on ? AppColors.brassWash : Colors.transparent,
          border: Border.all(color: on ? AppColors.brass : AppColors.line),
          borderRadius: BorderRadius.circular(3),
        ),
        child: Text(label,
            style: AppText.sans(
                size: 12,
                color: on ? AppColors.brassDeep : AppColors.muted,
                weight: FontWeight.w600)),
      ),
    );
  }
}
