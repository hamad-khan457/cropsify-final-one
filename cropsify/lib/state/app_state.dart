import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import '../data/api/api_service.dart';
import '../data/models/auth_user.dart';
import '../data/models/parcel_model.dart';
import '../data/repositories/auth_repository.dart';
import '../data/repositories/parcel_repository.dart';
import '../data/sample_data.dart';
import '../models.dart';

/// Global reactive state shared across the app shell — the pieces of the
/// original component's `state` that genuinely need to be seen from more
/// than one screen (tasks, expenses, chat/lang, role). Everything screen-local
/// (form fields, step wizards, tab toggles) lives in that screen's own
/// State instead.
class AppState extends ChangeNotifier {
  AppState({AuthRepository? auth, ParcelRepository? parcels})
      : _auth = auth ?? AuthRepository(),
        _parcels = parcels ?? ParcelRepository() {
    // A refresh token rejected mid-flight means the session is gone; drop it
    // here so every listening screen reacts at once. Constructing AppState
    // must stay free of I/O -- widget tests build it with no platform channels.
    ApiService().onSessionExpired = _clearSession;
  }

  final AuthRepository _auth;
  final ParcelRepository _parcels;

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
  }

  void _clearSession() {
    user = null;
    myParcels = null;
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

  final List<TaskItem> tasks = SampleData.freshTasks();
  final List<ExpenseItem> expenses = SampleData.freshExpenses();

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

  /// Notifications are mutable so "Read all" can clear the unread dots.
  final List<NotifItem> notifs = List.of(SampleData.notifs);

  int get unreadNotifCount => notifs.where((n) => n.unread).length;

  void markAllNotifsRead() {
    for (var i = 0; i < notifs.length; i++) {
      notifs[i] = notifs[i].copyWith(unread: false);
    }
    notifyListeners();
  }

  int get reviewCount => tasks.where((t) => t.status == TaskStatus.pendingReview).length;
  int get pendingExpenseCount => expenses.where((x) => x.status == 'Pending').length;

  void approveTask(TaskItem t) {
    t.status = TaskStatus.approved;
    notifyListeners();
  }

  void rejectTask(TaskItem t) {
    t.status = TaskStatus.rejected;
    notifyListeners();
  }

  void approveExpense(ExpenseItem x) {
    x.status = 'Approved';
    notifyListeners();
  }

  void rejectExpense(ExpenseItem x) {
    x.status = 'Rejected';
    notifyListeners();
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

  void addTask(TaskItem t) {
    tasks.insert(0, t);
    notifyListeners();
  }

  // ---- Manager ----

  final List<Worker> workers = SampleData.workers;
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
  final List<AttendanceDay> attendance = List.of(SampleData.attendance);
  final List<PaymentEntry> payments = List.of(SampleData.payments);
  bool workerCheckedIn = true;
  String workerSince = '06:52 AM';
  final int workerWage = 1400;
  final int workerDaysWorked = 24;

  int get workerEarnedThisMonth => workerWage * workerDaysWorked;

  int get workerActiveCount => workerTasks.where((t) => t.status == TaskStatus.assigned || t.status == TaskStatus.inProgress).length;
  int get workerEarnedThisWeek => payments.fold(0, (sum, p) => sum + (p.credit ? p.amount : 0));

  void toggleCheckIn() {
    workerCheckedIn = !workerCheckedIn;
    if (workerCheckedIn) {
      final now = TimeOfDay.now();
      final h = now.hourOfPeriod == 0 ? 12 : now.hourOfPeriod;
      workerSince = '${h.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')} ${now.period == DayPeriod.am ? 'AM' : 'PM'}';
    }
    notifyListeners();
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

  final List<ThreadInfo> threads = SampleData.threads;

  void sendThreadMessage(ThreadInfo thread, String text) {
    if (text.trim().isEmpty) return;
    thread.messages.add(ChatBubble(me: true, text: text.trim()));
    notifyListeners();
  }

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
