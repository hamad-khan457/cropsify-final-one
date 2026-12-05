import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/manager_model.dart';
import '../data/models/task_template_model.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import '../widgets/common.dart' show showToast;
import '../widgets/manager_ui.dart';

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
/// * **Templates (M5 FE-6).** "Use a template" fills the title, instructions,
///   definition of done and priority from one the user saved; "Save as template"
///   keeps the current form for next time. Parcel, assignee and due date are not
///   part of a template: they are what changes from one use to the next.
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
  bool _savingTemplate = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final app = context.read<AppState>();
    final choices = app.parcelChoices;
    parcelId = widget.parcelId ??
        (choices.length == 1 ? choices.first.id : null);
    if (parcelId != null) _loadManagers(parcelId!);
    // Fetched once per run; the sheet says so if it could not be.
    if (app.isAuthenticated && app.taskTemplates == null) {
      app.loadTaskTemplates().catchError((_) {});
    }
  }

  /// Fill the form from a saved template. Only its own fields change.
  void _applyTemplate(TaskTemplate t) {
    setState(() {
      title.text = t.title;
      details.text = t.instructions ?? '';
      criteria.text = t.successCriteria ?? '';
      priority = t.priority;
      _error = null;
    });
    showToast(context, 'Filled from "${t.title}". Pick the parcel, person and date.');
  }

  Future<void> _openTemplates() async {
    final picked = await showModalBottomSheet<TaskTemplate>(
      context: context,
      isScrollControlled: true,
      backgroundColor: MColors.card,
      showDragHandle: true,
      builder: (_) => const _TemplatesSheet(),
    );
    if (picked != null && mounted) _applyTemplate(picked);
  }

  Future<void> _saveAsTemplate() async {
    if (title.text.trim().isEmpty) {
      setState(() => _error = 'Enter a task title before saving it as a template');
      return;
    }
    setState(() { _savingTemplate = true; _error = null; });
    try {
      final saved = await context.read<AppState>().saveTaskTemplate(
        title: title.text.trim(),
        instructions: details.text,
        successCriteria: criteria.text,
        priority: priority,
      );
      if (mounted) showToast(context, 'Saved as template "${saved.title}"');
    } on AppException catch (e) {
      if (mounted) setState(() => _error = e.errorFor('title') ?? e.message);
    } finally {
      if (mounted) setState(() => _savingTemplate = false);
    }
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
    final lockedNames = choices.where((c) => !c.canCreateTasks).map((c) => c.name).toList();
    final quick = _quickDates();
    final custom = dueAt != null && !quick.any((q) => _sameDay(dueAt, q.$2));

    return MPage(
      title: 'Create task',
      bottom: MPrimaryButton(
        label: assigneeId == null ? 'Create task' : 'Create & assign',
        loading: _saving,
        onTap: _saving || blocked ? null : _create,
      ),
      children: [
        // Templates: two buttons side by side.
        if (app.isAuthenticated)
          Row(
            children: [
              Expanded(
                child: MSecondaryButton(
                  label: 'Use a template',
                  icon: Icons.article_outlined,
                  onTap: _saving ? null : _openTemplates,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: MSecondaryButton(
                  label: _savingTemplate ? 'Saving…' : 'Save as template',
                  icon: Icons.bookmark_border,
                  onTap: _savingTemplate || _saving ? null : _saveAsTemplate,
                ),
              ),
            ],
          ),

        MFormSection(number: 1, title: 'What', children: [
          _field(title, 'Title', 'e.g. Spray fungicide on rust patches', 1, required: true,
              error: _error == 'Enter a task title' ? 'Add a title so workers know what to do.' : null),
          _field(details, 'Instructions', 'Steps, tools, anything to watch out for', 3),
          // Kept separate from the instructions: the reviewer judges the work
          // against it (FR5.9).
          _field(criteria, 'When is it done?', 'e.g. All 3 rows sprayed, photo of each', 1),
        ]),

        MFormSection(number: 2, title: 'Where and who', children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const MFieldLabel('Parcel'),
              if (choices.isEmpty)
                _hint(app.parcelsLoading ? 'Loading parcels…' : 'No parcels yet.')
              else
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final c in choices)
                      MChoiceChip(
                        label: c.name,
                        selected: parcelId == c.id,
                        enabled: c.canCreateTasks || parcelId == c.id,
                        icon: c.canCreateTasks ? null : Icons.lock_outline,
                        onTap: () {
                          setState(() => parcelId = c.id);
                          _loadManagers(c.id);
                        },
                      ),
                  ],
                ),
            ],
          ),
          if (lockedNames.isNotEmpty || blocked)
            MBanner('You are not allowed to create tasks on '
                '${blocked ? selected.name : lockedNames.join(', ')}. The landowner manages '
                '${(blocked ? 1 : lockedNames.length) == 1 ? 'it' : 'them'}.'),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [const MFieldLabel('Assign to'), _assigneePicker()],
          ),
        ]),

        MFormSection(number: 3, title: 'When', children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const MFieldLabel('Priority'),
              MSegmented<Priority>(
                options: Priority.values,
                value: priority,
                label: (p) => p.label,
                colorFor: (p) => p == Priority.high ? MColors.clay : null,
                onChanged: (p) => setState(() => priority = p),
              ),
            ],
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const MFieldLabel('Due'),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final q in quick)
                    MChoiceChip(
                      label: q.$1,
                      selected: _sameDay(dueAt, q.$2),
                      onTap: () => setState(() => dueAt = q.$2),
                    ),
                  MChoiceChip(
                    label: custom ? _dayLabel(dueAt!) : 'Pick date',
                    selected: custom,
                    icon: Icons.calendar_today_outlined,
                    onTap: _pickDue,
                  ),
                  MChoiceChip(
                    label: 'No date',
                    selected: dueAt == null,
                    onTap: () => setState(() => dueAt = null),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              _hint(dueAt == null
                  ? 'Without a date it never shows as overdue.'
                  : 'Due at 5 PM. "Today" shows only before 5 PM.'),
            ],
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const MFieldLabel('Repeat'),
              MSegmented<String>(
                options: _recurrences,
                value: recurrence,
                label: (r) => r == 'none' ? 'Once' : _titleCase(r),
                onChanged: (r) => setState(() => recurrence = r),
              ),
              if (recurrence != 'none') ...[
                const SizedBox(height: 8),
                _hint('The next one is created after this one is approved.'),
              ],
            ],
          ),
        ]),

        if (_error != null && _error != 'Enter a task title')
          MBanner(_error!, kind: MBannerKind.error),
      ],
    );
  }

  Widget _assigneePicker() {
    if (parcelId == null) return _hint('Pick a parcel first.');
    if (_managersFailed) {
      return _hint('Could not load people. You can still create it unassigned.');
    }
    if (_managers == null) return _hint('Loading…');
    if (_managers!.isEmpty) {
      return _hint('Nobody on this parcel yet — it will be created unassigned.');
    }
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final m in _managers!)
          MChoiceChip(
            label: m.fullName,
            selected: assigneeId == m.id,
            onTap: () => setState(() => assigneeId = m.id),
          ),
        MChoiceChip(
          label: 'Unassigned',
          selected: assigneeId == null,
          onTap: () => setState(() => assigneeId = null),
        ),
      ],
    );
  }

  Widget _field(TextEditingController c, String label, String hint, int lines,
      {bool required = false, String? error}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        MFieldLabel(label, required: required),
        TextField(
          controller: c,
          minLines: lines,
          maxLines: lines == 1 ? 1 : lines + 2,
          textCapitalization: TextCapitalization.sentences,
          style: MText.body(),
          cursorColor: MColors.forest,
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
          decoration: InputDecoration(hintText: hint, errorText: error, errorMaxLines: 2),
        ),
      ],
    );
  }

  /// One-tap due dates, at 17:00 like the picker. "Today" only while 17:00 is
  /// still ahead: a task created already overdue would be escalated at once.
  List<(String, DateTime)> _quickDates() {
    final now = DateTime.now();
    DateTime at(int days) => DateTime(now.year, now.month, now.day + days, 17);
    return [
      if (now.hour < 17) ('Today', at(0)),
      ('Tomorrow', at(1)),
      ('In 3 days', at(3)),
      ('In a week', at(7)),
    ];
  }

  bool _sameDay(DateTime? a, DateTime b) =>
      a != null && a.year == b.year && a.month == b.month && a.day == b.day;

  Widget _hint(String text) => Text(text, style: MText.pill(color: MColors.muted, weight: FontWeight.w400));

  String _titleCase(String s) => s[0].toUpperCase() + s.substring(1);
}

class _TemplatesSheet extends StatefulWidget {
  const _TemplatesSheet();
  @override
  State<_TemplatesSheet> createState() => _TemplatesSheetState();
}

class _TemplatesSheetState extends State<_TemplatesSheet> {
  bool _loading = false;
  String? _error;
  final Set<String> _deleting = {};

  @override
  void initState() {
    super.initState();
    if (context.read<AppState>().taskTemplates == null) _reload();
  }

  Future<void> _reload() async {
    setState(() { _loading = true; _error = null; });
    try {
      await context.read<AppState>().loadTaskTemplates();
    } on AppException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _delete(TaskTemplate t) async {
    setState(() => _deleting.add(t.id));
    try {
      await context.read<AppState>().deleteTaskTemplate(t.id);
      if (mounted) showToast(context, 'Template "${t.title}" deleted');
    } on AppException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _deleting.remove(t.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final templates = context.watch<AppState>().taskTemplates;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * .7),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Your task templates', style: MText.cardTitle()),
              const SizedBox(height: 4),
              Text('Tap one to fill in the form.', style: MText.secondary()),
              const SizedBox(height: 14),
              if (_error != null) ...[
                MBanner(_error!, kind: MBannerKind.error, actionLabel: 'Retry', onAction: _loading ? null : _reload),
                const SizedBox(height: 10),
              ],
              if (templates == null && _loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
                )
              else if (templates != null && templates.isEmpty)
                const MEmptyState(
                  icon: Icons.article_outlined,
                  message: 'No templates yet. Fill in a task you give often and tap "Save as template".',
                )
              else if (templates != null)
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: templates.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (context, i) {
                      final t = templates[i];
                      return MListRow(
                        leading: MIconBadge(Icons.article_outlined, tone: t.priority.tone, size: 40),
                        title: t.title,
                        subtitle: [
                          '${t.priority.label} priority',
                          if (t.instructions != null && t.instructions!.trim().isNotEmpty)
                            t.instructions!.trim().split('\n').first,
                        ].join(' · '),
                        onTap: () => Navigator.of(context).pop(t),
                        trailing: _deleting.contains(t.id)
                            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                            : IconButton(
                                tooltip: 'Delete template',
                                onPressed: () => _delete(t),
                                icon: const Icon(Icons.delete_outline, size: 20, color: MColors.muted),
                              ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
