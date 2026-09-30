import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import '../data/api/api_service.dart';
import '../data/models/auth_user.dart';
import '../data/models/farm_models.dart';
import '../data/models/finance_model.dart';
import '../data/models/manager_model.dart';
import '../data/models/parcel_model.dart';
import '../data/models/task_model.dart';
import '../data/models/worker_model.dart';
import '../data/repositories/auth_repository.dart';
import '../data/repositories/farm_repository.dart';
import '../data/repositories/finance_repository.dart';
import '../data/repositories/manager_repository.dart';
import '../data/repositories/parcel_repository.dart';
import '../data/repositories/task_repository.dart';
import '../data/repositories/worker_repository.dart';
import '../data/sample_data.dart';
import '../models.dart';

/// Global reactive state shared across the app shell — the pieces of the
/// original component's `state` that genuinely need to be seen from more
/// than one screen (tasks, expenses, chat/lang, role). Everything screen-local
/// (form fields, step wizards, tab toggles) lives in that screen's own
/// State instead.
class AppState extends ChangeNotifier {
  AppState({
    AuthRepository? auth,
    ParcelRepository? parcels,
    TaskRepository? tasks,
    ManagerRepository? managers,
    FinanceRepository? finance,
    WorkerRepository? workers,
    FarmRepository? farm,
  })  : _auth = auth ?? AuthRepository(),
        _parcels = parcels ?? ParcelRepository(),
        _tasks = tasks ?? TaskRepository(),
        _managers = managers ?? ManagerRepository(),
        _finance = finance ?? FinanceRepository(),
        _workerRepo = workers ?? WorkerRepository(),
        _farm = farm ?? FarmRepository() {
    // A refresh token rejected mid-flight means the session is gone; drop it
    // here so every listening screen reacts at once. Constructing AppState
    // must stay free of I/O -- widget tests build it with no platform channels.
    ApiService().onSessionExpired = _clearSession;
  }

  final AuthRepository _auth;
  final ParcelRepository _parcels;
  final TaskRepository _tasks;
  final ManagerRepository _managers;
  final FinanceRepository _finance;
  final WorkerRepository _workerRepo;
  final FarmRepository _farm;

  final String ownerName = 'Ahmed Raza';
  final String managerName = 'Bilal Khan';
  final String workerName = 'Imran Shah';
  final bool showBriefing = true;

  // ── Authentication ──────────────────────────────────────────────────────────

  /// The signed-in account, or null before sign-in / after sign-out.
  AuthUser? user;

  /// Null until [restoreSession] has run; then true or false. Splash waits on
  /// this rather than guessing, so a returning user never sees the login screen
  /// flash before their session is confirmed.
  bool? _sessionRestored;
  bool get sessionChecked => _sessionRestored != null;
  bool get isAuthenticated => user != null;

  /// 'landowner' | 'manager' | 'worker'
  ///
  /// Kept non-nullable because 33 screens switch on it. It only carries meaning
  /// once [user] is set -- route on [isAuthenticated], never on this alone.
  String role = 'worker';

  /// Real name once signed in, sample data otherwise, so the existing screens
  /// keep rendering unchanged before the API layer is wired into them.
  String get displayName =>
      user?.fullName ??
      switch (role) {
        'manager' => managerName,
        'worker' => workerName,
        _ => ownerName,
      };

  String get roleLabel => switch (role) {
        'manager' => 'Manager',
        'worker' => 'Worker',
        _ => 'Landowner',
      };

  /// The kicker above the name in the shell header and on the profile screen.
  String get headerRole => switch (role) {
        'manager' => 'Field manager · Multan',
        'worker' => 'Field hand · Chak 12 North',
        _ => 'Landowner',
      };

  String get initials => displayName
      .split(' ')
      .where((s) => s.isNotEmpty)
      .map((s) => s[0])
      .take(2)
      .join()
      .toUpperCase();

  void setRole(String r) {
    role = r;
    _resetChatGreeting();
    notifyListeners();
  }

  // ── Auth actions ────────────────────────────────────────────────────────────
  //
  // Each throws AppException on failure so the calling screen decides what to
  // render; AppState only holds the resulting session.

  /// Cold-start session restore. Safe to call more than once.
  Future<void> restoreSession() async {
    final restored = await _auth.restoreSession();
    if (restored != null) {
      _applyUser(restored);
    } else {
      user = null;
    }
    _sessionRestored = true;
    notifyListeners();
  }

  Future<AuthUser> signIn({required String identifier, required String password}) async {
    final session = await _auth.login(identifier: identifier, password: password);
    _applyUser(session.user);
    notifyListeners();
    return session.user;
  }

  /// Begins a sign-up. Returns the normalised email to carry into the OTP
  /// screen -- the backend lowercases it and strips Gmail dots, and the pending
  /// registration is keyed on that value, not on what was typed.
  Future<String> registerAccount({
    required String fullName,
    required String email,
    required String phone,
    required String cnic,
    required String password,
    required String role,
  }) =>
      _auth.register(
        fullName: fullName,
        email: email,
        phone: phone,
        cnic: cnic,
        password: password,
        role: role,
      );

  /// Verifying a sign-up OTP also signs the user in -- the backend returns a
  /// token pair, so there is no separate login step.
  Future<AuthUser> verifyOtp({required String email, required String otp}) async {
    final session = await _auth.verifyOtp(email: email, otp: otp);
    _applyUser(session.user);
    notifyListeners();
    return session.user;
  }

  Future<void> resendOtp(String email) => _auth.resendOtp(email);

  Future<void> forgotPassword(String email) => _auth.forgotPassword(email);

  Future<void> signOut({bool allDevices = false}) async {
    await _auth.logout(allDevices: allDevices);
    _clearSession();
  }

  void _applyUser(AuthUser u) {
    user = u;
    // Admins have no mobile shell of their own; landowner is the closest fit.
    role = u.role == 'admin' ? 'landowner' : u.role;
    _resetChatGreeting();
    bootstrap();
  }

  /// Load what this role needs, once, after sign-in or a restored session.
  ///
  /// Done here rather than in each tab because every tab is a StatelessWidget:
  /// converting eight of them to carry an initState would spread one concern
  /// across eight files, and a tab that is never opened would leave its badge
  /// counting nothing.
  ///
  /// Deliberately not awaited by the caller and deliberately silent. A farmer
  /// opening the app on a bad connection should see their last state and the
  /// sample fallbacks, not a crash on the splash screen — every getter already
  /// falls back, and each screen can retry with pull-to-refresh.
  Future<void> bootstrap() async {
    if (!isAuthenticated) return;

    // Independent calls, so one slow endpoint does not hold up the rest.
    final work = <Future<void>>[
      _quietly(loadNotifications),
      _quietly(loadThreads),
    ];

    switch (role) {
      case 'landowner':
        work.addAll([
          _quietly(loadParcels),
          _quietly(loadTasks),
          _quietly(loadFinance),
          _quietly(loadDashboard),
          _quietly(loadCalendar),
          _quietly(loadRisks),
        ]);
      case 'manager':
        work.addAll([
          _quietly(loadAssignedParcels),
          _quietly(loadTasks),
          _quietly(loadWorkers),
          _quietly(loadFinance),
          _quietly(loadCalendar),
        ]);
      case 'worker':
        work.add(_quietly(loadMyWork));
    }

    await Future.wait(work);
  }

  /// Run a loader and swallow its failure.
  ///
  /// The error is logged rather than dropped silently: a screen stuck on sample
  /// data with no trace of why is a bug that takes hours to find.
  Future<void> _quietly(Future<void> Function() load) async {
    try {
      await load();
    } catch (e) {
      debugPrint('[AppState] bootstrap step failed: $e');
    }
  }

  /// Re-read everything for the current role. Exposed for pull-to-refresh.
  Future<void> refreshAll() => bootstrap();

  void _clearSession() {
    user = null;
    // Everything server-backed goes back to null so the next user never sees
    // the last one's farm through a stale cache.
    myParcels = null;
    myTasks = null;
    _taskItems = null;
    myExpenses = null;
    _expenseItems = null;
    myWorkers = null;
    _workerItems = null;
    myNotifications = null;
    myThreads = null;
    myAttendance = null;
    myWages = null;
    myWorkerId = null;
    assignedParcels = null;
    managerResults = null;
    budgets = const [];
    financeSummary = null;
    cropCalendar = const [];
    risks = const [];
    dashboard = null;
    briefing = null;
    _serverUnread = 0;
    unreadMessages = 0;
    _sessionRestored = true;
    notifyListeners();
  }

  void switchRole() {
    role = switch (role) {
      'landowner' => 'manager',
      'manager' => 'worker',
      _ => 'landowner',
    };
    _resetChatGreeting();
    notifyListeners();
  }

  // ---- Landowner ----

  /// Tasks from the backend, across every parcel the user can reach. Null until
  /// [loadTasks] has succeeded once, so screens fall back to sample data exactly
  /// the way [parcels] does.
  List<TaskModel>? myTasks;
  bool tasksLoading = false;

  /// The mapped view models, cached so a rebuild does not rebuild the list and
  /// hand every screen new object identities mid-interaction.
  List<TaskItem>? _taskItems;

  List<TaskItem> get tasks => _taskItems ?? _sampleTasks;
  final List<TaskItem> _sampleTasks = SampleData.freshTasks();

  /// Expenses from the backend. Null until loaded, sample data until then —
  /// the same fallback [parcels] and [tasks] use.
  List<ExpenseModel>? myExpenses;
  List<ExpenseItem>? _expenseItems;
  bool expensesLoading = false;

  final List<ExpenseItem> _sampleExpenses = SampleData.freshExpenses();
  List<ExpenseItem> get expenses => _expenseItems ?? _sampleExpenses;

  /// Budgets with utilisation the server derived from approved expenses.
  List<BudgetModel> budgets = const [];
  FinanceSummary? financeSummary;

  Future<void> loadFinance({String? parcelId}) async {
    if (!isAuthenticated || expensesLoading) return;
    expensesLoading = true;
    notifyListeners();
    try {
      final results = await Future.wait([
        _finance.expenses(parcelId: parcelId),
        _finance.summary(parcelId: parcelId),
      ]);
      myExpenses = results[0] as List<ExpenseModel>;
      _expenseItems = myExpenses!.map((e) => e.toExpenseItem()).toList();
      financeSummary = results[1] as FinanceSummary;
      budgets = financeSummary!.budgets;
    } finally {
      expensesLoading = false;
      notifyListeners();
    }
  }

  /// The backend row behind a view model, for calls that need the real status
  /// or parcel id rather than the display shape.
  TaskModel? taskModelFor(TaskItem item) {
    for (final t in myTasks ?? const <TaskModel>[]) {
      if (t.id == item.id) return t;
    }
    return null;
  }

  Future<void> loadTasks({String? parcelId}) async {
    if (!isAuthenticated || tasksLoading) return;
    tasksLoading = true;
    notifyListeners();
    try {
      myTasks = await _tasks.list(parcelId: parcelId, limit: 100);
      _taskItems = myTasks!.map((t) => t.toTaskItem()).toList();
    } finally {
      tasksLoading = false;
      notifyListeners();
    }
  }

  /// Which landowner tab the shell is showing. It lives here rather than in the
  /// shell's own State so a notification can send the user straight to a tab.
  int landownerTab = 0;

  void setLandownerTab(int i) {
    landownerTab = i;
    notifyListeners();
  }

  /// Same for the manager and worker shells.
  int managerTab = 0;
  int workerTab = 0;

  void setManagerTab(int i) {
    managerTab = i;
    notifyListeners();
  }

  void setWorkerTab(int i) {
    workerTab = i;
    notifyListeners();
  }

  /// The notification feed. Null until loaded, sample data until then.
  List<NotificationModel>? myNotifications;
  int _serverUnread = 0;

  final List<NotifItem> _sampleNotifs = List.of(SampleData.notifs);
  List<NotifItem> get notifs =>
      myNotifications?.map((n) => n.toNotifItem()).toList() ?? _sampleNotifs;

  /// The badge. The server's count is authoritative — it is the true total, not
  /// the size of the page that happens to be loaded.
  int get unreadNotifCount =>
      myNotifications == null ? _sampleNotifs.where((n) => n.unread).length : _serverUnread;

  Future<void> loadNotifications() async {
    if (!isAuthenticated) return;
    final result = await _farm.notifications();
    myNotifications = result.items;
    _serverUnread = result.unreadCount;
    notifyListeners();
  }

  Future<void> markAllNotifsRead() async {
    if (myNotifications == null) {
      for (var i = 0; i < _sampleNotifs.length; i++) {
        _sampleNotifs[i] = _sampleNotifs[i].copyWith(unread: false);
      }
      notifyListeners();
      return;
    }
    _serverUnread = 0;
    notifyListeners();
    await _farm.markAllNotificationsRead();
    await loadNotifications();
  }

  int get reviewCount => tasks.where((t) => t.status == TaskStatus.pendingReview).length;
  int get pendingExpenseCount => expenses.where((x) => x.status == 'Pending').length;

  /// Approve a submitted task (FR5.8).
  ///
  /// The view model is updated first so the screen responds immediately, then
  /// the server is asked. If it refuses — the task moved on, or the caller is
  /// not the landowner — the change is put back and the error is rethrown for
  /// the screen to show. Leaving an optimistic change in place after a failure
  /// would tell the landowner work was approved when it was not.
  Future<void> approveTask(TaskItem t, {String? note}) async {
    if (myTasks == null) {
      t.status = TaskStatus.approved;
      notifyListeners();
      return;
    }
    final previous = t.status;
    t.status = TaskStatus.approved;
    notifyListeners();
    try {
      await _tasks.approve(t.id, note: note);
      await loadTasks();
    } catch (_) {
      t.status = previous;
      notifyListeners();
      rethrow;
    }
  }

  /// Send a task back (FR5.9). The server requires a reason and returns a field
  /// error on `reason` without one.
  Future<void> rejectTask(TaskItem t, {String reason = ''}) async {
    if (myTasks == null) {
      t.status = TaskStatus.rejected;
      notifyListeners();
      return;
    }
    final previous = t.status;
    t.status = TaskStatus.rejected;
    notifyListeners();
    try {
      await _tasks.reject(t.id, reason);
      await loadTasks();
    } catch (_) {
      t.status = previous;
      notifyListeners();
      rethrow;
    }
  }

  /// Approve a claim (FR7.8).
  ///
  /// [confirm] answers the 409 the server raises when this approval would push
  /// the budget past its threshold (FR7.4). Send it only once the landowner has
  /// seen the warning — passing it blindly defeats the check that exists to stop
  /// them overspending without noticing.
  Future<void> approveExpense(ExpenseItem x, {bool confirm = false}) async {
    if (myExpenses == null) {
      x.status = 'Approved';
      notifyListeners();
      return;
    }
    final previous = x.status;
    x.status = 'Approved';
    notifyListeners();
    try {
      await _finance.approveExpense(x.id, confirm: confirm);
      await loadFinance();
    } catch (_) {
      x.status = previous;
      notifyListeners();
      rethrow;
    }
  }

  Future<void> rejectExpense(ExpenseItem x, {String reason = ''}) async {
    if (myExpenses == null) {
      x.status = 'Rejected';
      notifyListeners();
      return;
    }
    final previous = x.status;
    x.status = 'Rejected';
    notifyListeners();
    try {
      await _finance.rejectExpense(x.id, reason);
      await loadFinance();
    } catch (_) {
      x.status = previous;
      notifyListeners();
      rethrow;
    }
  }

  /// File a claim. The receipt is uploaded first; the server refuses a claim
  /// without one (CON-9).
  Future<bool> submitExpense({
    required String parcelId,
    required String category,
    required double amountPkr,
    required String description,
    required String receiptPath,
    String? vendorId,
  }) async {
    final result = await _finance.submitExpense(
      parcelId: parcelId,
      category: category,
      amountPkr: amountPkr,
      description: description,
      receiptPath: receiptPath,
      vendorId: vendorId,
    );
    await loadFinance();
    // Flagged, not blocked — the screen warns, the claim still stands.
    return result.flaggedDuplicate;
  }

  Future<void> setBudget({
    required String parcelId,
    required String season,
    required double amountPkr,
    int alertThresholdPct = 80,
  }) async {
    await _finance.setBudget(
      parcelId: parcelId,
      season: season,
      amountPkr: amountPkr,
      alertThresholdPct: alertThresholdPct,
    );
    await loadFinance();
  }

  /// Parcels saved on the backend for the signed-in landowner. Null until
  /// [loadParcels] has succeeded once, so screens can fall back to sample data.
  List<ParcelModel>? myParcels;
  bool parcelsLoading = false;

  /// Server parcels once loaded, sample parcels before sign-in / first load.
  List<Parcel> get parcels => myParcels?.map((p) => p.toParcel()).toList() ?? SampleData.parcels;

  Future<void> loadParcels() async {
    if (!isAuthenticated || parcelsLoading) return;
    parcelsLoading = true;
    notifyListeners();
    try {
      myParcels = await _parcels.getMyParcels();
    } finally {
      parcelsLoading = false;
      notifyListeners();
    }
  }

  /// Saves a parcel to the backend and prepends it to [myParcels].
  /// Throws AppException on failure.
  Future<ParcelModel> registerParcel({
    required String name,
    String? location,
    required double areaAcres,
    String? soilType,
    double? phLevel,
    double? nitrogen,
    double? phosphorus,
    double? potassium,
    String? irrigation,
    required List<LatLng> coordinates,
  }) async {
    final parcel = await _parcels.createParcel(
      name: name,
      location: location,
      areaAcres: areaAcres,
      soilType: soilType,
      phLevel: phLevel,
      nitrogen: nitrogen,
      phosphorus: phosphorus,
      potassium: potassium,
      irrigation: irrigation,
      coordinates: coordinates,
    );
    myParcels = [parcel, ...?myParcels];
    notifyListeners();
    return parcel;
  }

  /// Local-only insert, kept for the sample-data path before sign-in.
  void addTask(TaskItem t) {
    (_taskItems ??= List.of(_sampleTasks)).insert(0, t);
    notifyListeners();
  }

  /// Create a task on the backend and refresh the list (FR5.1, ER14).
  Future<TaskModel> createTask({
    required String parcelId,
    required String title,
    String? instructions,
    String? successCriteria,
    String? assignedTo,
    Priority priority = Priority.medium,
    DateTime? dueAt,
  }) async {
    final created = await _tasks.create(
      parcelId: parcelId,
      title: title,
      instructions: instructions,
      successCriteria: successCriteria,
      assignedTo: assignedTo,
      priority: priority.name.toLowerCase(),
      dueAt: dueAt,
    );
    await loadTasks();
    return created;
  }

  // ---- Managers a landowner can hire ----

  /// Search results from `/managers/search`. Null until searched, so the screen
  /// can show sample managers before the first real query — the same fallback
  /// [parcels] and [tasks] use.
  List<ManagerModel>? managerResults;
  bool managersLoading = false;

  List<ManagerProfile> get managers =>
      managerResults?.map((m) => m.toManagerProfile()).toList() ?? SampleData.managers;

  Future<void> searchManagers({String? query, String? location, String? crop}) async {
    if (!isAuthenticated || managersLoading) return;
    managersLoading = true;
    notifyListeners();
    try {
      managerResults = await _managers.search(
        query: query,
        location: location,
        crop: crop,
      );
    } finally {
      managersLoading = false;
      notifyListeners();
    }
  }

  /// Who is on a parcel now, with the limits set for each of them.
  Future<List<ManagerModel>> managersOnParcel(String parcelId) =>
      _managers.assignmentsFor(parcelId);

  /// Give a manager access to a parcel. Landowner only — the server refuses
  /// anyone else, whatever their permission level.
  Future<void> assignManager({
    required String parcelId,
    required String managerId,
    String permissionLevel = 'standard',
    double? maxExpenseAmount,
    bool canCreateTasks = true,
  }) async {
    await _managers.assign(
      parcelId: parcelId,
      managerId: managerId,
      permissionLevel: permissionLevel,
      maxExpenseAmount: maxExpenseAmount,
      canCreateTasks: canCreateTasks,
    );
    notifyListeners();
  }

  Future<void> removeManager(String assignmentId) async {
    await _managers.revokeAssignment(assignmentId);
    notifyListeners();
  }

  /// Invite somebody not yet on Cropsify. The token comes back once, for the
  /// landowner to relay if the email does not arrive.
  Future<({String invitationId, String token})> inviteManager({
    required String parcelId,
    String? email,
    String? phone,
    String permissionLevel = 'standard',
  }) =>
      _managers.invite(
        parcelId: parcelId,
        email: email,
        phone: phone,
        permissionLevel: permissionLevel,
      );

  /// The scorecard. Check [ManagerPerformance.isPartial] before showing the
  /// headline number — the server reports how much of the weighting it could
  /// actually measure rather than inventing the rest.
  Future<ManagerPerformance> managerPerformance(String managerId, {String? parcelId}) =>
      _managers.performance(managerId, parcelId: parcelId);

  Future<void> rateManager({
    required String managerId,
    required String parcelId,
    required int stars,
    String? note,
  }) async {
    await _managers.rate(
      managerId: managerId,
      parcelId: parcelId,
      stars: stars,
      note: note,
    );
    notifyListeners();
  }

  // ---- The manager's own view ----

  /// Parcels this manager has been given. Only populated for the manager role.
  List<AssignedParcel>? assignedParcels;

  Future<void> loadAssignedParcels() async {
    if (!isAuthenticated) return;
    assignedParcels = await _managers.myParcels();
    notifyListeners();
  }

  // ---- Manager ----

  /// Workers from the backend, with today's attendance joined on.
  List<WorkerModel>? myWorkers;
  List<Worker>? _workerItems;
  bool workersLoading = false;

  final List<Worker> _sampleWorkers = SampleData.workers;
  List<Worker> get workers => _workerItems ?? _sampleWorkers;

  Future<void> loadWorkers({String? parcelId}) async {
    if (!isAuthenticated || workersLoading) return;
    workersLoading = true;
    notifyListeners();
    try {
      myWorkers = await _workerRepo.list(parcelId: parcelId);
      _workerItems = myWorkers!.map((w) => w.toWorker()).toList();
    } finally {
      workersLoading = false;
      notifyListeners();
    }
  }

  Future<void> registerWorker({
    required String parcelId,
    required String fullName,
    required double dailyWagePkr,
    String? phone,
    String? skill,
  }) async {
    await _workerRepo.register(
      parcelId: parcelId,
      fullName: fullName,
      dailyWagePkr: dailyWagePkr,
      phone: phone,
      skill: skill,
    );
    await loadWorkers(parcelId: parcelId);
  }

  /// Correct a recorded day. The reason is mandatory (FR1.30) and is stored
  /// with the manager's id, so the change stays attributable.
  Future<void> overrideAttendance(String attendanceId,
      {String? status, required String reason}) async {
    await _workerRepo.override(attendanceId, status: status, reason: reason);
    await loadWorkers();
  }

  Future<List<AttendanceModel>> attendanceForDate({String? parcelId, String? date}) =>
      _workerRepo.attendanceForDate(parcelId: parcelId, date: date);

  Future<WageStatement> wagesFor(String workerId, {String? month}) =>
      _workerRepo.wages(workerId, month: month);
  final List<TaskItem> mgrTasks = SampleData.freshMgrTasks();
  final List<ExpenseItem> mgrExpenses = SampleData.freshMgrExpenses();

  int get mgrSubmittedCount => mgrTasks.where((t) => t.status == TaskStatus.submitted).length;
  int get mgrActiveWorkers => workers.where((w) => w.present).length;

  void addSubtask(TaskItem t, String title) {
    if (title.trim().isEmpty) return;
    t.subtasks.add(Subtask(title: title.trim()));
    notifyListeners();
  }

  void toggleSubtask(TaskItem t, Subtask s) {
    s.done = !s.done;
    notifyListeners();
  }

  void removeSubtask(TaskItem t, Subtask s) {
    t.subtasks.remove(s);
    notifyListeners();
  }

  void assignWorker(TaskItem t, String workerName) {
    t.worker = workerName;
    if (t.status == TaskStatus.assigned) t.status = TaskStatus.inProgress;
    notifyListeners();
  }

  void markTaskDone(TaskItem t) {
    t.status = TaskStatus.done;
    notifyListeners();
  }

  void addMgrTask(TaskItem t) {
    mgrTasks.insert(0, t);
    notifyListeners();
  }

  void addMgrExpense(ExpenseItem x) {
    mgrExpenses.insert(0, x);
    notifyListeners();
  }

  void updateMgrExpense(ExpenseItem x, {required String cat, required String title, required int amount, required String parcel}) {
    x.cat = cat;
    x.title = title;
    x.amount = amount;
    x.parcel = parcel;
    notifyListeners();
  }

  void deleteMgrExpense(ExpenseItem x) {
    mgrExpenses.remove(x);
    notifyListeners();
  }

  void deleteMgrTask(TaskItem t) {
    mgrTasks.remove(t);
    notifyListeners();
  }

  void addWorker(Worker w) {
    workers.add(w);
    notifyListeners();
  }

  // ---- Worker ----

  final List<WorkerTaskModel> workerTasks = SampleData.freshWorkerTasks();
  /// This worker's own month and pay. Null until loaded.
  List<AttendanceModel>? myAttendance;
  WageStatement? myWages;

  final List<AttendanceDay> _sampleAttendance = List.of(SampleData.attendance);
  final List<PaymentEntry> _samplePayments = List.of(SampleData.payments);

  List<AttendanceDay> get attendance =>
      myAttendance?.map((a) => a.toAttendanceDay()).toList() ?? _sampleAttendance;

  List<PaymentEntry> get payments =>
      myWages?.toPaymentEntries() ?? _samplePayments;

  /// The worker record this signed-in worker belongs to, resolved from the
  /// parcels they are on. Needed to ask for their own wages.
  String? myWorkerId;

  Future<void> loadMyWork() async {
    if (!isAuthenticated) return;
    final workers = await _workerRepo.list();
    // A worker sees only their own record; the first is theirs.
    if (workers.isEmpty) return;
    myWorkerId = workers.first.id;
    final results = await Future.wait([
      _workerRepo.attendanceForMonth(myWorkerId!),
      _workerRepo.wages(myWorkerId!),
    ]);
    myAttendance = results[0] as List<AttendanceModel>;
    myWages = results[1] as WageStatement;
    workerCheckedIn = myWorkers?.first.isPresentToday ?? workerCheckedIn;
    notifyListeners();
  }

  /// Check in where the worker is standing.
  ///
  /// Outside the boundary the server still records it and flags it (ER20), so
  /// the result says which happened rather than the call simply failing.
  Future<AttendanceModel> checkIn({double? lat, double? lng}) async {
    final record = await _workerRepo.checkIn(lat: lat, lng: lng);
    workerCheckedIn = true;
    await loadMyWork();
    return record;
  }

  Future<void> checkOut() async {
    await _workerRepo.checkOut();
    workerCheckedIn = false;
    await loadMyWork();
  }
  bool workerCheckedIn = true;
  String workerSince = '06:52 AM';
  /// The worker's own pay, from the server's statement once it has loaded.
  ///
  /// Never computed here. The server derives the month from attendance (FR1.42)
  /// so the figure can never disagree with the record behind it — recomputing it
  /// on the phone would reintroduce exactly the dispute the statement exists to
  /// settle. These getters only pick the numbers out.
  int get workerWage => myWages?.dailyWagePkr.round() ?? 1400;

  int get workerDaysWorked => myWages?.daysWorked ?? 24;

  int get workerEarnedThisMonth =>
      myWages?.totalPkr.round() ?? (workerWage * workerDaysWorked);

  /// How the month's total was reached, line by line. FR1.11's whole point is
  /// that a worker can see the working rather than take the figure on trust.
  List<WageLine> get wageBreakdown => myWages?.lines ?? const [];

  /// Days the GPS put this worker outside the farm. Surfaced so a queried figure
  /// has something concrete behind it.
  int get wageLocationMismatches => myWages?.locationMismatches ?? 0;

  int get workerActiveCount => workerTasks.where((t) => t.status == TaskStatus.assigned || t.status == TaskStatus.inProgress).length;
  int get workerEarnedThisWeek => payments.fold(0, (sum, p) => sum + (p.credit ? p.amount : 0));

  /// Check in or out, taking a GPS fix on the way (FR1.38).
  ///
  /// Returns how it went so the screen can say the right thing. The distinction
  /// matters: a check-in outside the boundary is still **recorded** and flagged
  /// for the manager (ER20), so telling the worker it failed would be wrong —
  /// they did check in, and their pay depends on that record existing.
  ///
  /// A missing or refused fix is not a failure either. The check-in goes through
  /// with no coordinates and the server marks the geofence unknown, because
  /// "we could not check" is not "you were not there".
  Future<CheckInOutcome> toggleCheckIn() async {
    // Signed out, or no worker record — the sample toggle, unchanged.
    if (!isAuthenticated || (myWorkerId == null && myWorkers == null)) {
      workerCheckedIn = !workerCheckedIn;
      if (workerCheckedIn) _stampCheckInTime();
      notifyListeners();
      return CheckInOutcome.sample;
    }

    if (workerCheckedIn) {
      await checkOut();
      return CheckInOutcome.checkedOut;
    }

    double? lat;
    double? lng;
    try {
      if (await Geolocator.isLocationServiceEnabled()) {
        var perm = await Geolocator.checkPermission();
        if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
        if (perm == LocationPermission.always || perm == LocationPermission.whileInUse) {
          final pos = await Geolocator.getCurrentPosition(
            locationSettings: const LocationSettings(accuracy: LocationAccuracy.high),
          ).timeout(const Duration(seconds: 12));
          lat = pos.latitude;
          lng = pos.longitude;
        }
      }
    } catch (_) {
      // Left null: no fix is still a check-in, just an unverified one.
    }

    final record = await checkIn(lat: lat, lng: lng);
    _stampCheckInTime();
    notifyListeners();

    return switch (record.isWithinGeofence) {
      true => CheckInOutcome.verified,
      false => CheckInOutcome.outsideBoundary,
      _ => CheckInOutcome.unverified,
    };
  }

  void _stampCheckInTime() {
    final now = TimeOfDay.now();
    final h = now.hourOfPeriod == 0 ? 12 : now.hourOfPeriod;
    workerSince = '${h.toString().padLeft(2, '0')}:'
        '${now.minute.toString().padLeft(2, '0')} '
        '${now.period == DayPeriod.am ? 'AM' : 'PM'}';
  }

  void startWorkerTask(WorkerTaskModel t) {
    t.status = TaskStatus.inProgress;
    notifyListeners();
  }

  void submitWorkerTask(WorkerTaskModel t) {
    t.status = TaskStatus.submitted;
    notifyListeners();
  }

  // ---- Messaging ----

  /// Conversations. Null until loaded; the sample threads stand in before then.
  List<ThreadModel>? myThreads;
  int unreadMessages = 0;

  final List<ThreadInfo> _sampleThreads = SampleData.threads;
  List<ThreadInfo> get threads =>
      myThreads?.map((t) => t.toThreadInfo()).toList() ?? _sampleThreads;

  Future<void> loadThreads() async {
    if (!isAuthenticated) return;
    final result = await _farm.threads();
    myThreads = result.threads;
    unreadMessages = result.unreadTotal;
    notifyListeners();
  }

  /// A conversation with its messages. Opening it marks the other side's
  /// messages read, server-side.
  Future<ThreadInfo> openThread(String threadId) async {
    final result = await _farm.messages(threadId);
    await loadThreads();
    return result.thread.toThreadInfo(
      messages: result.messages,
      myUserId: user?.id,
    );
  }

  Future<void> sendMessage(String threadId, String body) async {
    await _farm.sendMessage(threadId, body);
    await loadThreads();
  }

  Future<ThreadModel> startThread({required String parcelId, String? managerId}) async {
    final thread = await _farm.openThread(parcelId: parcelId, managerId: managerId);
    await loadThreads();
    return thread;
  }

  // ---- Weather, calendar, risks and the dashboard ----

  /// Weather is cached per parcel on the server and polled every 30 minutes, so
  /// this never waits on a third party. Check `current.stale` before presenting
  /// the reading as now.
  Future<ParcelWeather> weatherFor(String parcelId) => _farm.weatherFor(parcelId);

  Future<List<SprayWindow>> sprayWindows(String parcelId) => _farm.sprayWindows(parcelId);

  Future<List<WeatherAlert>> weatherAlerts({String? parcelId}) =>
      _farm.weatherAlerts(parcelId: parcelId);

  Future<void> acknowledgeWeatherAlert(String alertId) async {
    await _farm.acknowledgeAlert(alertId);
    notifyListeners();
  }

  /// The season's activities across every active plan.
  List<PlanActivity> cropCalendar = const [];

  Future<void> loadCalendar({String? parcelId}) async {
    if (!isAuthenticated) return;
    cropCalendar = await _farm.calendar(parcelId: parcelId);
    notifyListeners();
  }

  Future<List<SeasonalPlan>> plans({String? parcelId}) => _farm.plans(parcelId: parcelId);

  /// FR5.5: turn a due activity into real work, in one tap.
  Future<void> createTaskFromActivity(String activityId) async {
    await _farm.createTaskFromActivity(activityId);
    await Future.wait([loadCalendar(), loadTasks()]);
  }

  /// The Risk Log — what the system spotted and what it already did (FR3.5).
  List<RiskEntry> risks = const [];

  Future<void> loadRisks({String? parcelId}) async {
    if (!isAuthenticated) return;
    risks = await _farm.risks(parcelId: parcelId);
    notifyListeners();
  }

  Future<void> resolveRisk(String id, String note) async {
    await _farm.resolveRisk(id, note: note);
    await loadRisks();
  }

  /// The home screen's counters, and the morning briefing.
  DashboardData? dashboard;
  Briefing? briefing;

  Future<void> loadDashboard() async {
    if (!isAuthenticated) return;
    final results = await Future.wait([_farm.dashboard(), _farm.briefing()]);
    dashboard = results[0] as DashboardData;
    briefing = results[1] as Briefing;
    notifyListeners();
  }

  /// Send a message.
  ///
  /// The bubble appears at once so the conversation feels immediate, then the
  /// server is told. On failure it is taken back out — a message left on screen
  /// that never arrived is worse than one that visibly failed to send.
  Future<void> sendThreadMessage(ThreadInfo thread, String text) async {
    final body = text.trim();
    if (body.isEmpty) return;

    final bubble = ChatBubble(me: true, text: body);
    thread.messages.add(bubble);
    notifyListeners();

    // Sample threads before sign-in have no server side to talk to.
    if (myThreads == null) return;

    try {
      await _farm.sendMessage(thread.id, body);
      await loadThreads();
    } catch (_) {
      thread.messages.remove(bubble);
      notifyListeners();
      rethrow;
    }
  }

  /// Voice notes are local only.
  ///
  /// There is no audio upload on the server — `/attachments` takes images and
  /// PDFs — so this stays a mock rather than pretending to send something that
  /// would never arrive. Recording belongs with the Urdu worker interface
  /// (CON-5), which is not built yet.
  void sendThreadVoiceNote(ThreadInfo thread, {String dur = '0:04'}) {
    thread.messages.add(ChatBubble(me: true, voice: true, dur: dur));
    notifyListeners();
  }

  // ---- Advisor / Work Helper chat ----

  String lang = 'en';
  late List<ChatMessage> chat = [ChatMessage(me: false, text: langEn.greeting)];
  bool aiTyping = false;

  Lang get _langPack => role == 'worker' ? (lang == 'en' ? wkrAiEn : wkrAiUr) : (lang == 'en' ? langEn : langUr);
  Lang get langPack => _langPack;

  void _resetChatGreeting() {
    chat
      ..clear()
      ..add(ChatMessage(me: false, text: _langPack.greeting));
  }

  void toggleLang() {
    final next = lang == 'en' ? 'ur' : 'en';
    final wasOnlyGreeting = chat.length == 1 && !chat[0].me;
    lang = next;
    if (wasOnlyGreeting) {
      _resetChatGreeting();
    }
    notifyListeners();
  }

  void sendChat(String text) {
    final t = text.trim();
    if (t.isEmpty) return;
    chat.add(ChatMessage(me: true, text: t));
    aiTyping = true;
    notifyListeners();
    final isWorker = role == 'worker';
    Future.delayed(const Duration(milliseconds: 1100), () {
      chat.add(ChatMessage(me: false, text: isWorker ? workerAiReply(t, lang) : aiReply(t, lang)));
      aiTyping = false;
      notifyListeners();
    });
  }
}

/// What a check-in tap actually achieved.
///
/// Four outcomes rather than a bool, because "recorded but outside the farm"
/// and "recorded but we could not tell" are different facts and the worker is
/// owed the right one.
enum CheckInOutcome {
  /// Inside the parcel, or within the tolerance of its edge.
  verified,

  /// Recorded and flagged for the manager — not refused.
  outsideBoundary,

  /// Recorded with no fix. Not checked is not the same as failed.
  unverified,

  checkedOut,

  /// No backend record behind this worker; the sample toggle ran.
  sample,
}
