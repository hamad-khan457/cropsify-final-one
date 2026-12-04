import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/manager_model.dart';
import '../data/models/task_template_model.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/ui_kit.dart';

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
      backgroundColor: AppColors.paper,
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
    final selected = _selectedChoice(app);
    final blocked = selected != null && !selected.canCreateTasks;
    // The landowner's form is grouped into numbered cards; the manager's keeps
    // its single column (the manager app is not part of this redesign).
    final grouped = app.role == 'landowner';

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
                  ...(grouped ? _groupedForm(app, blocked) : _flatForm(app, blocked)),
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

  /// Landowner: templates on top, then three numbered cards — what, where and
  /// who, when.
  List<Widget> _groupedForm(AppState app, bool blocked) => [
        if (app.isAuthenticated) ...[
          Row(children: [
            Expanded(child: _useTemplateButton()),
            const SizedBox(width: 10),
            Expanded(child: _saveTemplateButton(outlined: true)),
          ]),
          const SizedBox(height: 8),
          _hint('A template keeps the title, instructions, definition of done and priority. '
              'The parcel, person and date are chosen each time.'),
          const SizedBox(height: 16),
        ],
        _formCard(1, 'What needs doing', [
          ..._whatFields(),
        ]),
        const SizedBox(height: 14),
        _formCard(2, 'Where and who', [
          ..._whereFields(app, blocked),
        ]),
        const SizedBox(height: 14),
        _formCard(3, 'When', [
          ..._whenFields(),
        ]),
      ];

  /// Manager: the original single column.
  List<Widget> _flatForm(AppState app, bool blocked) => [
        if (app.isAuthenticated) ...[
          Align(alignment: AlignmentDirectional.centerStart, child: _useTemplateButton()),
          const SizedBox(height: 18),
        ],
        ..._whatFields(),
        const SizedBox(height: 22),
        ..._whereFields(app, blocked),
        const SizedBox(height: 22),
        ..._whenFields(),
        if (app.isAuthenticated) ...[
          const SizedBox(height: 22),
          Align(alignment: AlignmentDirectional.centerStart, child: _saveTemplateButton(outlined: false)),
          _hint('Keeps the title, instructions, definition of done and priority '
              'for next time. The parcel, person and date are chosen each time.'),
        ],
      ];

  Widget _formCard(int number, String title, List<Widget> children) => AppCard(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          StepHeader(number: number, title: title),
          const SizedBox(height: 16),
          ...children,
        ]),
      );

  Widget _useTemplateButton() => OutlinedButton.icon(
        onPressed: _saving ? null : _openTemplates,
        icon: const Icon(Icons.bookmarks_outlined, size: 16, color: AppColors.forest),
        label: Text('Use a template', style: AppText.sans(size: 12, weight: FontWeight.w600, color: AppColors.forest)),
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(44, 46),
          side: const BorderSide(color: AppColors.hair),
          shape: context.corners.border,
        ),
      );

  Widget _saveTemplateButton({required bool outlined}) {
    final icon = _savingTemplate
        ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
        : const Icon(Icons.bookmark_add_outlined, size: 16, color: AppColors.forest);
    final label =
        Text('Save as template', style: AppText.sans(size: 12, weight: FontWeight.w600, color: AppColors.forest));
    final onPressed = _savingTemplate || _saving ? null : _saveAsTemplate;
    if (!outlined) return TextButton.icon(onPressed: onPressed, icon: icon, label: label);
    return OutlinedButton.icon(
      onPressed: onPressed,
      icon: icon,
      label: label,
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(44, 46),
        side: const BorderSide(color: AppColors.hair),
        shape: context.corners.border,
      ),
    );
  }

  /// Title, instructions, and what done looks like.
  List<Widget> _whatFields() => [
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
          style: AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400, height: 1.55),
        ),
        const SizedBox(height: 8),
        _multiline(criteria, 'e.g. All 12 acres sprayed, no runoff into the channel', 2),
      ];

  /// Parcel and assignee.
  List<Widget> _whereFields(AppState app, bool blocked) {
    final choices = app.parcelChoices;
    final selected = _selectedChoice(app);
    return [
      const FieldLabel('Parcel'),
      const SizedBox(height: 10),
      if (choices.isEmpty)
        _hint(app.parcelsLoading ? 'Loading your parcels…' : 'No parcels yet. Register one before creating tasks.')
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
            'tasks on ${selected!.name}.'),
      ],
      const SizedBox(height: 22),
      const FieldLabel('Assign to'),
      const SizedBox(height: 10),
      _assigneePicker(),
    ];
  }

  /// Priority, due date and repeat.
  List<Widget> _whenFields() => [
        const FieldLabel('Priority'),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          children: Priority.values.map((p) {
            return _chip(p.label, priority == p, () => setState(() => priority = p), wide: true);
          }).toList(),
        ),
        const SizedBox(height: 22),
        const FieldLabel('Due'),
        const SizedBox(height: 10),
        Row(
          children: [
            _chip(dueAt == null ? 'Pick a date' : _dayLabel(dueAt!), dueAt != null, _pickDue),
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
            return _chip(r == 'none' ? 'Once' : _titleCase(r), recurrence == r, () => setState(() => recurrence = r));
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
      ];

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
        borderRadius: context.corners.br,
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
          borderRadius: context.corners.br,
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

/// The user's saved templates: tap one to fill the form, or delete it.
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
        padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * .7),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Your task templates', style: AppText.serif(size: 22)),
              const SizedBox(height: 6),
              Text('Tap one to fill in the form.',
                  style: AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400)),
              const SizedBox(height: 14),
              if (_error != null) ...[
                Text(_error!, style: AppText.sans(size: 12, color: AppColors.clay, weight: FontWeight.w500)),
                TextButton(onPressed: _loading ? null : _reload, child: const Text('Try again')),
              ],
              if (templates == null && _loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
                )
              else if (templates != null && templates.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 18),
                  child: Text(
                    'No templates yet. Fill in a task you give often and tap '
                    '"Save as template" at the bottom of the form.',
                    style: AppText.sans(size: 12.5, color: AppColors.muted, weight: FontWeight.w400, height: 1.5),
                  ),
                )
              else if (templates != null)
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: templates.length,
                    separatorBuilder: (_, __) => const Divider(height: 1, color: AppColors.line),
                    itemBuilder: (context, i) {
                      final t = templates[i];
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(t.title, style: AppText.sans(size: 14, weight: FontWeight.w600)),
                        subtitle: Text(
                          [
                            '${t.priority.label} priority',
                            if (t.instructions != null && t.instructions!.trim().isNotEmpty)
                              t.instructions!.trim().split('\n').first,
                          ].join(' · '),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400),
                        ),
                        onTap: () => Navigator.of(context).pop(t),
                        trailing: _deleting.contains(t.id)
                            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                            : IconButton(
                                tooltip: 'Delete template',
                                onPressed: () => _delete(t),
                                icon: const Icon(Icons.delete_outline, size: 18, color: AppColors.muted),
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
