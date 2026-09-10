import 'package:flutter/material.dart';
import '../data/sample_data.dart';
import '../models.dart';

/// Global reactive state shared across the app shell — the pieces of the
/// original component's `state` that genuinely need to be seen from more
/// than one screen (tasks, expenses, chat/lang, role). Everything screen-local
/// (form fields, step wizards, tab toggles) lives in that screen's own
/// State instead.
class AppState extends ChangeNotifier {
  final String ownerName = 'Ahmed Raza';
  final String managerName = 'Bilal Khan';
  final String workerName = 'Imran Shah';
  final bool showBriefing = true;

  /// 'landowner' | 'manager' | 'worker'
  String role = 'worker';

  String get displayName => switch (role) {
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

  void addParcel() {
    notifyListeners();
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
