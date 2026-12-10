import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:path_provider/path_provider.dart';
import 'package:latlong2/latlong.dart';
import '../data/api/app_exception.dart';
import '../data/api/api_config.dart';
import '../data/api/api_service.dart';
import '../data/device/device_label.dart';
import '../data/device/speech_service.dart';
import '../data/ml/disease_detection_service.dart';
import '../data/ml/treatment_guide.dart';
import '../data/offline/local_store.dart';
import '../data/offline/outbox.dart';
import '../data/offline/sync_service.dart';
import '../data/push/push_service.dart';
import '../data/models/agent_model.dart';
import '../data/models/auth_user.dart';
import '../data/models/billing.dart';
import '../data/models/farm_models.dart';
import '../data/models/irrigation_model.dart';
import '../data/models/device_session.dart';
import '../data/models/finance_model.dart';
import '../data/models/manager_model.dart';
import '../data/models/manager_pay_model.dart';
import '../data/models/parcel_model.dart';
import '../data/models/place_model.dart';
import '../data/models/platform_models.dart';
import '../data/models/price_model.dart';
import '../data/models/satellite_model.dart';
import '../data/models/support.dart';
import '../data/models/scan_result_model.dart';
import '../data/models/scan_treatment_model.dart';
import '../data/models/task_model.dart';
import '../data/models/task_comment_model.dart';
import '../data/models/task_report_model.dart';
import '../data/models/task_template_model.dart';
import '../data/models/worker_performance_model.dart';
import '../data/models/worker_model.dart';
import '../data/models/assistant_model.dart';
import '../data/repositories/agent_repository.dart';
import '../data/repositories/assistant_repository.dart';
import '../data/repositories/auth_repository.dart';
import '../data/repositories/billing_repository.dart';
import '../data/repositories/payout_repository.dart';
import '../data/models/payout_model.dart';
import '../data/repositories/farm_repository.dart';
import '../data/repositories/finance_repository.dart';
import '../data/repositories/manager_repository.dart';
import '../data/repositories/parcel_repository.dart';
import '../data/repositories/place_repository.dart';
import '../data/repositories/platform_repository.dart';
import '../data/repositories/price_repository.dart';
import '../data/repositories/recommendation_repository.dart';
import '../data/repositories/satellite_repository.dart';
import '../data/repositories/scan_repository.dart';
import '../data/repositories/support_repository.dart';
import '../data/repositories/task_repository.dart';
import '../data/repositories/wage_repository.dart';
// Its WageLine is the request's line; worker_model's is the month statement's.
import '../data/models/wage_model.dart' hide WageLine;
import '../data/repositories/worker_repository.dart';
import '../data/sample_data.dart';
import '../models.dart';

/// One row in a parcel picker: what a screen needs to offer a choice, without
/// handing it the whole [ParcelModel]. Named so screens can pass it around
/// rather than repeat the record's shape in every signature.
typedef ParcelChoice = ({String id, String name, String? crop, bool canCreateTasks});

/// A manager plus the caller's own parcels they are assigned to. The parcel
/// names are the caller's, so the count means "yours", not "theirs".
typedef MyManager = ({
  ManagerModel manager,
  List<String> parcelIds,
  List<String> parcelNames,
  // The assignment on each of those parcels, in the same order — what the
  // manager's pay and salary are keyed on.
  List<String> assignmentIds,
});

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
    ScanRepository? scans,
    SatelliteRepository? satellite,
    PlaceRepository? places,
    PriceRepository? prices,
    BillingRepository? billing,
    PayoutRepository? payouts,
    SupportRepository? support,
    PlatformRepository? platform,
    AssistantRepository? assistant,
    AgentRepository? agents,
    WageRepository? wages,
    SpeechService? speech,
  })  : _speech = speech ?? SpeechService(),
        _wages = wages ?? WageRepository(),
        _agents = agents ?? AgentRepository(),
        _assistant = assistant ?? AssistantRepository(),
        _auth = auth ?? AuthRepository(),
        _parcels = parcels ?? ParcelRepository(),
        _tasks = tasks ?? TaskRepository(),
        _managers = managers ?? ManagerRepository(),
        _finance = finance ?? FinanceRepository(),
        _workerRepo = workers ?? WorkerRepository(),
        _farm = farm ?? FarmRepository(),
        _scans = scans ?? ScanRepository(),
        _satellite = satellite ?? SatelliteRepository(),
        _places = places ?? PlaceRepository(),
        _prices = prices ?? PriceRepository(),
        _billingRepo = billing ?? BillingRepository(),
        _payouts = payouts ?? PayoutRepository(),
        _supportRepo = support ?? SupportRepository(),
        _platformRepo = platform ?? PlatformRepository() {
    // A refresh token rejected mid-flight means the session is gone; drop it
    // here so every listening screen reacts at once. Constructing AppState
    // must stay free of I/O -- widget tests build it with no platform channels.
    ApiService().onSessionExpired = _clearSession;
    // Offline is learned from the requests themselves.
    ApiService().onReachability = _onReachability;
    ApiService().onServedFromCache = _onServedFromCache;
  }

  final AuthRepository _auth;
  final ParcelRepository _parcels;
  final TaskRepository _tasks;
  final ManagerRepository _managers;
  final FinanceRepository _finance;
  final WorkerRepository _workerRepo;
  final FarmRepository _farm;
  final ScanRepository _scans;
  final SatelliteRepository _satellite;
  final PlaceRepository _places;
  final PriceRepository _prices;
  final BillingRepository _billingRepo;
  final PayoutRepository _payouts;
  final AgentRepository _agents;
  final SupportRepository _supportRepo;
  final PlatformRepository _platformRepo;
  final AssistantRepository _assistant;
  final WageRepository _wages;

  /// The bundled TFLite model. Not a repository -- it reaches no network at
  /// all -- but it is held here for the same reason the repositories are: so a
  /// screen never touches it directly and sign-out can free it.
  final DiseaseDetectionService _detector = DiseaseDetectionService();
  final TreatmentGuide _treatments = TreatmentGuide();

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

  /// The landowner does not run the disease model: they are not on the land to
  /// photograph a leaf, and only read what was found and what Cropsify suggests.
  bool get canScan => role != 'landowner';

  String get roleLabel => switch (role) {
        'manager' => 'Manager',
        'worker' => 'Worker',
        _ => 'Landowner',
      };

  /// The kicker above the name in the shell header and on the profile screen.
  /// Signed in, it is built from what is actually known; the Multan and Chak 12
  /// lines are the demo's, for before sign-in only.
  String get headerRole {
    if (!isAuthenticated) {
      return switch (role) {
        'manager' => 'Field manager · Multan',
        'worker' => 'Field hand · Chak 12 North',
        _ => 'Landowner',
      };
    }
    return switch (role) {
      'manager' => [
          'Field manager',
          if (myArea != null && myArea!.trim().isNotEmpty) myArea!.trim(),
        ].join(' · '),
      'worker' => workerRoleLine(),
      _ => 'Landowner',
    };
  }

  String get initials => displayName
      .split(' ')
      .where((s) => s.isNotEmpty)
      .map((s) => s[0])
      .take(2)
      .join()
      .toUpperCase();

  void setRole(String r) {
    role = r;
    _syncApiLanguage();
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

  /// "Forgot password?" from Change password; returns the address the link went to.
  Future<String> forgotPasswordSignedIn() => _auth.forgotPasswordSignedIn();

  /// True while the user is signing out from this phone — so the app does not
  /// mistake it for being logged out from elsewhere.
  bool signingOut = false;

  Future<void> signOut({bool allDevices = false}) async {
    signingOut = true;
    try {
      // Queued field work belongs to this user and is deleted with their
      // offline copy, so give it one last chance to go.
      if (outbox.pending.isNotEmpty && !isOffline) {
        try {
          await _sync.drain();
        } catch (_) {}
      }
      await _stopPush();
      await _auth.logout(allDevices: allDevices);
      _clearSession();
    } finally {
      signingOut = false;
    }
  }

  // ── Billing & plan ──────────────────────────────────────────────────────────

  /// The landowner's plan as last fetched — the Profile row's "Free" / "Pro".
  /// Null until fetched, and for managers and workers, who have no plan.
  Billing? plan;

  void _setPlan(Billing b) {
    plan = b;
    notifyListeners();
  }

  Future<Billing> billing() async {
    final b = await _billingRepo.get();
    _setPlan(b);
    return b;
  }

  /// Buy Pro, or renew it: the server opens a Safepay checkout and hands back
  /// its link, which the screen opens in the browser. Whether it was paid is
  /// never decided here — [checkPayment] asks the server, which asks Safepay.
  Future<BillingCheckout> startCheckout() async {
    final c = await _billingRepo.startCheckout();
    _setPlan(c.billing);
    return c;
  }

  /// After the checkout, or "Check payment": the server asks Safepay.
  Future<BillingPaymentResult> checkPayment() async {
    final r = await _billingRepo.refresh();
    _setPlan(r.billing);
    return r;
  }

  // ── Help & support ──────────────────────────────────────────────────────────

  /// Requests still waiting on someone — the Profile row's "1 open request".
  int supportActive = 0;

  void _setSupportActive(int n) {
    if (n == supportActive) return;
    supportActive = n;
    notifyListeners();
  }

  /// FAQs for this role, how to reach the team, and how many requests are open.
  Future<SupportHome> supportHome() async {
    final h = await _supportRepo.home();
    _setSupportActive(h.activeTickets);
    return h;
  }

  Future<List<SupportTicket>> supportTickets() async {
    final list = await _supportRepo.tickets();
    _setSupportActive(list.where((t) => !t.isResolved).length);
    return list;
  }

  Future<SupportTicket> supportTicket(String id) => _supportRepo.ticket(id);

  Future<List<int>> supportPhoto(String attachmentId) => _supportRepo.photoBytes(attachmentId);

  /// Send a request with what the phone knows about itself. Online only: the
  /// page offers Call and Email when there is no signal, and both still work.
  Future<SupportTicket> createSupportTicket({
    required String topic,
    required String subject,
    required String message,
    String? photoPath,
  }) async {
    final photoId = photoPath == null ? null : await _supportRepo.uploadPhoto(photoPath);
    final t = await _supportRepo.create(
      topic: topic,
      subject: subject,
      message: message,
      diagnostics: await supportDiagnostics(),
      attachmentId: photoId,
    );
    _setSupportActive(supportActive + 1);
    return t;
  }

  Future<SupportTicket> replySupportTicket(String id, String body, {String? photoPath}) async {
    final photoId = photoPath == null ? null : await _supportRepo.uploadPhoto(photoPath);
    return _supportRepo.reply(id, body, attachmentId: photoId);
  }

  Future<SupportTicket> rateSupportTicket(String id, int rating, {String? note}) =>
      _supportRepo.rate(id, rating, note: note);

  /// What the team is told about this phone with every request, so nobody has
  /// to ask "which phone, which version?". Shown to the user before sending.
  Future<Map<String, Object?>> supportDiagnostics() async {
    final label = await DeviceLabel.get();
    final parts = label.split(' · ');
    final waiting = outbox.items;
    return {
      'device': parts.first,
      if (parts.length > 1) 'os': parts.sublist(1).join(' · '),
      'appVersion': ApiConfig.appVersion,
      'lang': lang,
      'online': !isOffline,
      if (lastSyncedAt != null) 'lastSyncedAt': lastSyncedAt!.toUtc().toIso8601String(),
      'pendingSync': waiting.length,
      'failedSync': waiting.where((i) => i.failed).length,
      'pushEnabled': pushActive,
    };
  }

  // ── Security & devices ──────────────────────────────────────────────────────

  /// Every phone signed in to this account, this one first.
  Future<List<DeviceSession>> deviceSessions() => _auth.sessions();

  /// Log another phone out; it is sent to its login screen on its next request.
  Future<void> logoutDevice(String sessionId) => _auth.logoutSession(sessionId);

  /// Log out every phone except this one. Returns how many.
  Future<int> logoutOtherDevices() => _auth.logoutOtherSessions();

  DateTime? _locationReportedAt;

  /// Tell the server which city this phone is in, for Security & devices —
  /// at most once a day, and only when location permission was already given
  /// (for parcel mapping or check-in). Never asks for it just for this.
  Future<void> _reportDeviceLocation() async {
    final last = _locationReportedAt;
    if (last != null && DateTime.now().difference(last) < const Duration(hours: 24)) return;
    try {
      final perm = await Geolocator.checkPermission();
      if (perm != LocationPermission.always && perm != LocationPermission.whileInUse) return;
      if (!await Geolocator.isLocationServiceEnabled()) return;
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.low, timeLimit: Duration(seconds: 15)),
      );
      final place = await reversePlace(LatLng(pos.latitude, pos.longitude));
      final city = place?.district ?? place?.area;
      if (city == null || city.isEmpty) return;
      await _auth.reportLocation('$city, Pakistan');
      _locationReportedAt = DateTime.now();
    } catch (_) {
      // Approximate and optional: the server's own guess stands.
    }
  }

  void _applyUser(AuthUser u) {
    user = u;
    _loadProfilePhoto();
    // Admins have no mobile shell of their own; landowner is the closest fit.
    role = u.role == 'admin' ? 'landowner' : u.role;
    lang = langFor(chosen: u.lang, role: role);
    _syncApiLanguage();
    _resetChatGreeting();
    // This user's offline copy and queue first, so the first loads can fall
    // back to the copy and queued work is never forgotten across restarts.
    _openOffline(u.id).whenComplete(bootstrap);
    _goLive();
  }

  // ── Offline: cached data and the sync queue ─────────────────────────────────

  /// Work done without a connection, waiting to be sent (saved on the phone).
  final Outbox outbox = Outbox();
  late final SyncService _sync = SyncService(outbox: outbox, execute: _runQueued);

  /// True while requests are not reaching the server.
  bool isOffline = false;

  /// When the data on screen was saved, while it is being shown from the
  /// offline copy. Null when it is live.
  DateTime? offlineDataSavedAt;

  /// The last time everything loaded from the server, or the queue emptied.
  DateTime? lastSyncedAt;
  bool syncing = false;
  Timer? _syncTimer;

  static const _syncEvery = Duration(seconds: 30);

  Future<void> _openOffline(String userId) async {
    try {
      await LocalStore.instance.setUser(userId);
      await outbox.load();
    } catch (e) {
      debugPrint('[offline] could not open the local store: $e');
    }
    _syncTimer ??= Timer.periodic(_syncEvery, (_) => _tick());
    notifyListeners();
  }

  void _onReachability(bool reachable) {
    if (reachable == !isOffline) return;
    isOffline = !reachable;
    if (reachable) {
      offlineDataSavedAt = null;
      // Back online: send what waited, then read everything fresh.
      unawaited(syncNow());
    }
    notifyListeners();
  }

  void _onServedFromCache(DateTime savedAt) {
    final shown = offlineDataSavedAt;
    if (shown == null || savedAt.isBefore(shown)) offlineDataSavedAt = savedAt;
  }

  /// Every 30 seconds: send the queue if there is one, or — while offline —
  /// knock once to find out whether the signal is back.
  Future<void> _tick() async {
    if (!isAuthenticated || syncing) return;
    if (isOffline) {
      try {
        await _farm.notifications(); // a reply flips isOffline via _onReachability
      } catch (_) {}
      return;
    }
    if (outbox.pending.isNotEmpty) {
      await syncNow();
    } else if (!_farm.isLive) {
      // Messages normally arrive over the live socket; while it is down (and
      // push may be off too) the dot on the mail icon is checked here instead.
      await _quietly(_refreshUnreadMessages);
    }
  }

  Future<void> _refreshUnreadMessages() async {
    final count = await _farm.unreadMessages();
    if (count == unreadMessages) return;
    unreadMessages = count;
    notifyListeners();
  }

  /// Send everything waiting, then reload what it changed. Also the "Sync now"
  /// button. Returns null when there was nothing to do or no session.
  Future<SyncResult?> syncNow() async {
    if (!isAuthenticated || syncing) return null;
    syncing = true;
    notifyListeners();
    try {
      final result = await _sync.drain();
      if (!result.offline) {
        await bootstrap();
        if (!isOffline) lastSyncedAt = DateTime.now();
      }
      return result;
    } finally {
      syncing = false;
      notifyListeners();
    }
  }

  /// Queue a piece of field work and try to send it straight away (it may be a
  /// momentary drop).
  Future<OutboxItem> _queue(OutboxType type, Map<String, dynamic> payload,
      {List<String> files = const []}) async {
    final item = await outbox.add(type, payload, files: files);
    notifyListeners();
    unawaited(Future.delayed(const Duration(seconds: 2), _tick));
    return item;
  }

  /// The user discards a queued item (sync screen).
  Future<void> discardQueued(String id) async {
    await outbox.remove(id);
    notifyListeners();
  }

  /// The user tries a refused item again (sync screen).
  Future<void> retryQueued(String id) async {
    await outbox.retry(id);
    notifyListeners();
    await syncNow();
  }

  /// Send one queued item. Its id is the Idempotency-Key, so a retry of a
  /// request that already reached the server is answered, not repeated.
  Future<void> _runQueued(OutboxItem item) async {
    final p = item.payload;
    String file() {
      final path = item.files.isEmpty ? null : item.files.first;
      if (path == null || !File(path).existsSync()) {
        throw const AppException('The photo or recording for this item is missing from the phone',
            statusCode: 422);
      }
      return path;
    }

    switch (item.type) {
      case OutboxType.checkIn:
        await _workerRepo.checkIn(
          lat: (p['lat'] as num?)?.toDouble(),
          lng: (p['lng'] as num?)?.toDouble(),
          occurredAt: item.createdAt,
          idempotencyKey: item.id,
        );
      case OutboxType.checkOut:
        await _workerRepo.checkOut(occurredAt: item.createdAt, idempotencyKey: item.id);
      case OutboxType.jobDone:
        await _tasks.setSubtaskDone(p['subtaskId'] as String, p['done'] as bool,
            idempotencyKey: item.id);
      case OutboxType.jobStep:
        await _tasks.completeJobStep(p['subtaskId'] as String, p['step'] as int, idempotencyKey: item.id);
      case OutboxType.jobProof:
        await _tasks.attachJobProof(
          p['subtaskId'] as String,
          file(),
          lat: (p['lat'] as num).toDouble(),
          lng: (p['lng'] as num).toDouble(),
          capturedAt: item.createdAt,
          uploadKey: p['uploadKey'] as String?,
          linkKey: item.id,
        );
      case OutboxType.taskProof:
        await _tasks.attachProof(
          p['taskId'] as String,
          file(),
          lat: (p['lat'] as num?)?.toDouble(),
          lng: (p['lng'] as num?)?.toDouble(),
          capturedAt: item.createdAt,
          uploadKey: p['uploadKey'] as String?,
          linkKey: item.id,
        );
      case OutboxType.taskSubmit:
        await _tasks.submit(p['taskId'] as String, note: p['note'] as String?, idempotencyKey: item.id);
      case OutboxType.expense:
        await _finance.submitExpense(
          parcelId: p['parcelId'] as String,
          category: p['category'] as String,
          amountPkr: (p['amountPkr'] as num).toDouble(),
          description: p['description'] as String,
          receiptPath: file(),
          vendorId: p['vendorId'] as String?,
          deliveredOnTime: p['deliveredOnTime'] as bool?,
          paidBySubmitter: p['paidBySubmitter'] == true,
          uploadKey: p['uploadKey'] as String?,
          idempotencyKey: item.id,
        );
      case OutboxType.text:
        await _farm.sendMessage(p['threadId'] as String, p['body'] as String, idempotencyKey: item.id);
      case OutboxType.voice:
        final audioId = await _farm.uploadVoice(file(), idempotencyKey: p['uploadKey'] as String?);
        await _farm.sendVoice(p['threadId'] as String, audioId, p['durationMs'] as int,
            idempotencyKey: item.id);
    }
  }

  /// Queued work drawn over data that came from the offline copy, so a check-in
  /// or a ticked job does not appear to be undone when the screen reloads
  /// before the queue has been sent.
  void _overlayQueuedWork() {
    for (final item in outbox.pending) {
      switch (item.type) {
        case OutboxType.checkIn:
          workerCheckedIn = true;
          _stampCheckInTime(item.createdAt);
        case OutboxType.checkOut:
          workerCheckedIn = false;
        case OutboxType.jobDone:
          for (final j in _jobItems ?? const <WorkerTaskModel>[]) {
            if (j.id == item.payload['subtaskId']) {
              j.status = item.payload['done'] == true ? TaskStatus.done : TaskStatus.assigned;
            }
          }
        case OutboxType.jobStep:
          for (final j in _jobItems ?? const <WorkerTaskModel>[]) {
            final step = item.payload['step'] as int;
            if (j.id == item.payload['subtaskId'] && step > j.stepsDone) j.stepsDone = step;
          }
        case OutboxType.jobProof:
          for (final j in _jobItems ?? const <WorkerTaskModel>[]) {
            if (j.id == item.payload['subtaskId']) {
              j.hasProof = true;
              j.proofLocalPath = item.files.isEmpty ? null : item.files.first;
            }
          }
        default:
          break;
      }
    }
  }

  /// Expenses queued offline, shown at the top of the ledger as "Waiting to sync".
  List<ExpenseItem> get _queuedExpenses => [
        for (final item in outbox.items.where((i) => i.type == OutboxType.expense))
          ExpenseItem(
            id: item.id,
            cat: item.payload['category'] as String? ?? '',
            title: item.payload['description'] as String? ?? '',
            amount: (item.payload['amountPkr'] as num?)?.round() ?? 0,
            mgr: displayName,
            parcel: item.payload['parcelName'] as String? ?? '',
            date: 'Today',
            dup: false,
            status: item.failed ? 'Not sent' : 'Waiting to sync',
          ),
      ];

  /// Messages queued for one conversation, as bubbles marked as waiting.
  List<ChatBubble> queuedBubbles(String threadId) => [
        for (final item in outbox.items.where((i) =>
            (i.type == OutboxType.text || i.type == OutboxType.voice) &&
            i.payload['threadId'] == threadId))
          ChatBubble(
            me: true,
            text: item.payload['body'] as String? ?? '',
            voice: item.type == OutboxType.voice,
            durationMs: item.payload['durationMs'] as int?,
            dur: item.type == OutboxType.voice
                ? formatVoiceDuration(item.payload['durationMs'] as int? ?? 0)
                : '',
            at: item.createdAt,
            sending: true,
            outboxId: item.id,
          ),
      ];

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
    final work = <Future<bool>>[
      _quietly(loadNotifications),
      _quietly(loadThreads),
      _quietly(loadAnnouncements),
      _quietly(loadClientSettings),
    ];

    // Not awaited and not in `work`: it can wait on the permission prompt.
    unawaited(_startPush());
    // Which city this phone is in, for Security & devices (only with permission).
    unawaited(_reportDeviceLocation());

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
          _quietly(loadRisks),
        ]);
      case 'worker':
        work.add(_quietly(loadMyWork));
    }

    final ok = await Future.wait(work);
    // Any failed step leaves its screens on sample data, which looks exactly
    // like real data. The shell shows a banner while this is set.
    loadFailed = ok.contains(false);
    // Fresh from the server, not the offline copy: that is a sync.
    if (!loadFailed && !isOffline) lastSyncedAt = DateTime.now();
    notifyListeners();
  }

  /// True when the last [bootstrap] could not load everything, so some screens
  /// may be showing sample data to a signed-in user.
  bool loadFailed = false;

  /// Run a loader and swallow its failure, reporting whether it worked.
  ///
  /// The error is logged rather than dropped silently: a screen stuck on sample
  /// data with no trace of why is a bug that takes hours to find.
  Future<bool> _quietly(Future<void> Function() load) async {
    try {
      await load();
      return true;
    } catch (e) {
      debugPrint('[AppState] bootstrap step failed: $e');
      return false;
    }
  }

  Future<({Map<String, dynamic>? preferences, Map<String, dynamic> channels})>
      notificationPrefs() => _auth.notificationPrefs();

  // ── The user's own profile ──────────────────────────────────────────────────

  /// The profile picture's bytes, or null to show initials. Fetched once per
  /// photo: the server serves it behind auth, so a plain network image won't do.
  Uint8List? profilePhoto;
  String? _profilePhotoFor;

  Future<void> _loadProfilePhoto() async {
    final id = user?.photoId;
    if (id == _profilePhotoFor) return;
    _profilePhotoFor = id;
    if (id == null) {
      profilePhoto = null;
      notifyListeners();
      return;
    }
    try {
      final bytes = Uint8List.fromList(await _auth.profilePhotoBytes(id));
      if (_profilePhotoFor != id) return; // replaced while downloading
      profilePhoto = bytes;
      notifyListeners();
    } catch (e) {
      _profilePhotoFor = null; // try again next time
      debugPrint('[AppState] profile photo not loaded: $e');
    }
  }

  /// Someone else's profile picture — a manager in the hiring list, say — by
  /// its attachment id. Kept for the session so scrolling a list does not
  /// download the same picture again; a failed fetch is forgotten so it can be
  /// retried. Null when it cannot be had: the caller shows initials.
  final Map<String, Future<Uint8List?>> _otherPhotos = {};

  Future<Uint8List?> userPhoto(String attachmentId) =>
      _otherPhotos[attachmentId] ??= _auth.profilePhotoBytes(attachmentId).then<Uint8List?>(
        Uint8List.fromList,
        onError: (Object e) {
          _otherPhotos.remove(attachmentId);
          debugPrint('[AppState] photo $attachmentId not loaded: $e');
          return null;
        },
      );

  /// The account changed but is the same person: no re-bootstrap, just redraw.
  void _replaceUser(AuthUser u) {
    user = u;
    notifyListeners();
    _loadProfilePhoto();
  }

  Future<void> updateProfile({required String fullName, required String qualification}) async =>
      _replaceUser(await _auth.updateProfile(fullName: fullName, qualification: qualification));

  Future<void> changePassword({required String currentPassword, required String newPassword}) =>
      _auth.changePassword(currentPassword: currentPassword, newPassword: newPassword);

  Future<void> setProfilePhoto(String filePath) async {
    final bytes = await File(filePath).readAsBytes();
    final updated = await _auth.setProfilePhoto(filePath);
    // Shown from the file just picked, rather than downloading it straight back.
    profilePhoto = bytes;
    _profilePhotoFor = updated.photoId;
    _replaceUser(updated);
  }

  Future<void> removeProfilePhoto() async => _replaceUser(await _auth.removeProfilePhoto());

  /// Returns the normalised address the code was sent to.
  Future<String> requestEmailChange({required String newEmail, required String password}) =>
      _auth.requestEmailChange(newEmail: newEmail, password: password);

  Future<void> confirmEmailChange(String otp) async => _replaceUser(await _auth.confirmEmailChange(otp));

  Future<Map<String, dynamic>?> updateNotificationPrefs(Map<String, dynamic> changes) =>
      _auth.updateNotificationPrefs(changes);

  // ── What the platform's admins decide (M10: moderation, announcements) ──────

  /// Live announcements for this role, in the language the server picked.
  List<Announcement> announcements = const [];

  Future<void> loadAnnouncements() async {
    announcements = await _platformRepo.activeAnnouncements();
    notifyListeners();
  }

  /// Gone from the screen at once; the server remembers it for the next phone.
  Future<void> dismissAnnouncement(String id) async {
    announcements = announcements.where((a) => a.id != id).toList();
    notifyListeners();
    await _platformRepo.dismissAnnouncement(id);
  }

  /// Admin-set values the app acts on. The scan threshold has a built-in
  /// default, so a failed read leaves the app working on 60%.
  Future<void> loadClientSettings() async {
    final s = await _platformRepo.clientSettings();
    final pct = s['scanLowConfidencePct'];
    if (pct is num && pct > 0 && pct < 100) ScanResultModel.lowConfidenceBelow = pct.toDouble();
  }

  /// Report someone else's message, photo or rating comment. True when this
  /// user had already reported it.
  Future<bool> reportContent({required String entityType, required String entityId, required String reason}) =>
      _platformRepo.report(entityType: entityType, entityId: entityId, reason: reason);

  Future<List<ModerationNotice>> moderationNotices() => _platformRepo.myNotices();

  Future<void> appealModeration(String reportId, String text) => _platformRepo.appeal(reportId, text);

  /// Re-read everything for the current role. Exposed for pull-to-refresh.
  Future<void> refreshAll() => bootstrap();

  void _clearSession() {
    user = null;
    announcements = const [];
    lang = 'en';
    _syncApiLanguage();
    profilePhoto = null;
    _profilePhotoFor = null;
    _otherPhotos.clear();
    // Everything server-backed goes back to null so the next user never sees
    // the last one's farm through a stale cache.
    myParcels = null;
    plan = null;
    supportActive = 0;
    myTasks = null;
    _taskItems = null;
    myExpenses = null;
    _expenseItems = null;
    myWorkers = null;
    _workerItems = null;
    nearbyWorkers = null;
    nearbyWorkersHasMore = false;
    workerRegion = const [];
    workerSearchResults = null;
    myArea = null;
    myYearsExperience = null;
    myNotifications = null;
    myThreads = null;
    _stopLive();
    myAttendance = null;
    myWages = null;
    myWorkerId = null;
    myWorkerRecord = null;
    workerSince = '06:52 AM';
    _jobItems = null;
    loadFailed = false;
    assignedParcels = null;
    managerResults = null;
    allManagers = null;
    allManagersHasMore = false;
    myManagers = null;
    lastWeatherParcelId = null;
    recentPlaces = const [];
    shellReady = false;
    pendingPushOpen = null;
    // This user's offline copy, queue and queued photos leave the phone.
    _syncTimer?.cancel();
    _syncTimer = null;
    outbox.clearMemory();
    unawaited(LocalStore.instance.wipe());
    isOffline = false;
    offlineDataSavedAt = null;
    lastSyncedAt = null;
    _locationReportedAt = null;
    // Downloaded voice messages belong to the user who heard them.
    for (final path in _voiceFiles.values) {
      try {
        File(path).deleteSync();
      } catch (_) {}
    }
    _voiceFiles.clear();
    budgets = const [];
    financeSummary = null;
    vendors = null;
    cropCalendar = const [];
    risks = const [];
    dashboard = null;
    briefing = null;
    _serverUnread = 0;
    unreadMessages = 0;
    scanHistory = null;
    _sessionRestored = true;
    // The interpreter holds tens of megabytes; a signed-out app has no use
    // for it and the next sign-in reloads it on first scan.
    _detector.dispose();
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
  /// Queued (offline) expenses first, then the server's — or the sample list
  /// before the first load.
  List<ExpenseItem> get expenses {
    final queued = _queuedExpenses;
    final base = _expenseItems ?? _sampleExpenses;
    return queued.isEmpty ? base : [...queued, ...base];
  }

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

  /// The budget expenses on this parcel are counted against now — the newest
  /// live one, which is the one the server changes when a manager is assigned
  /// with a budget. Null if the parcel has none or finance has not loaded.
  BudgetModel? budgetForParcel(String parcelId) {
    for (final b in budgets) {
      if (b.parcelId == parcelId) return b;
    }
    return null;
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
    // The shell keeps its tabs alive, so opening Tasks (tab 1) is the moment to
    // pick up work the landowner assigned since the list was last read.
    if (i == 1) unawaited(_quietly(loadTasks));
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

  /// Signed in, the feed is the server's — empty until it loads, never sample
  /// rows: a made-up "vegetation drop" read as real is worse than a moment of
  /// "Loading…". The samples are for the signed-out preview only.
  List<NotifItem> get notifs =>
      myNotifications?.map((n) => n.toNotifItem()).toList() ??
      (isAuthenticated ? const [] : _sampleNotifs);

  /// The badge. The server's count is authoritative — it is the true total, not
  /// the size of the page that happens to be loaded.
  int get unreadNotifCount => myNotifications != null
      ? _serverUnread
      : isAuthenticated
          ? 0
          : _sampleNotifs.where((n) => n.unread).length;

  /// Tapping one notification. A read notification leaves the feed, which
  /// holds only unread ones: it goes at once and the server is told after.
  Future<void> markNotifRead(String id) async {
    final list = myNotifications;
    if (list == null) return;
    final i = list.indexWhere((n) => n.id == id);
    if (i < 0 || list[i].isRead) return;
    myNotifications = [
      for (final n in list)
        if (n.id != id) n,
    ];
    if (_serverUnread > 0) _serverUnread--;
    notifyListeners();
    try {
      await _farm.markNotificationRead(id);
    } on AppException {
      // The next load corrects the badge; a tap must not fail over this.
    }
  }

  // ── Push notifications ──────────────────────────────────────────────────────

  final PushService _push = PushService();

  /// True when this phone is registered for push. When it is not (Firebase not
  /// set up, or permission refused), the shells fall back to re-reading the
  /// feed every minute while the app is open.
  bool get pushActive => _push.isActive;

  /// Where a tapped phone notification opens; set by the app root, which owns
  /// the navigator. Null until the root is built.
  void Function(Map<String, dynamic> data)? onPushOpened;

  /// Push opened before the root could handle it (app launched by the tap).
  Map<String, dynamic>? pendingPushOpen;

  /// True while the signed-in shell is on screen — the only place a tapped
  /// notification can safely open from.
  bool shellReady = false;

  /// Called by AppShell once it is built: open a notification that launched
  /// the app, now that there is somewhere to open it from.
  void shellShown() {
    shellReady = true;
    final data = pendingPushOpen;
    if (data == null) return;
    pendingPushOpen = null;
    onPushOpened?.call(data);
  }

  Future<void> _startPush() => _push.start(
        onToken: (token, platform) async {
          try {
            await _farm.registerDevice(token, platform);
          } on AppException catch (e) {
            debugPrint('[push] could not register this phone: ${e.message}');
          }
        },
        // A push while the app is open is usually about a task (assigned,
        // submitted, approved) or a new message, so the task list and the
        // unread-message count behind the mail icon's dot are read again too.
        onMessage: () {
          _quietly(loadNotifications);
          _quietly(loadThreads);
          if (role != 'worker') _quietly(loadTasks);
        },
        onOpen: (data) {
          final handler = onPushOpened;
          if (handler != null) {
            handler(data);
          } else {
            pendingPushOpen = data;
          }
        },
      );

  /// Sign-out: tell the server this phone no longer belongs to the user, while
  /// the session can still authenticate the request, then drop the token.
  Future<void> _stopPush() async {
    final token = await _push.currentToken();
    if (token != null && isAuthenticated) {
      try {
        await _farm.unregisterDevice(token);
      } on AppException {
        // Offline: FCM reports the deleted token as dead and the server prunes it.
      }
    }
    await _push.stop();
  }

  Future<void> loadNotifications() async {
    if (!isAuthenticated) return;
    // Unread only: once read (tapped, or "Read all") a notification is cleared
    // from the feed. The server keeps the row for the daily email summary.
    final result = await _farm.notifications(unreadOnly: true);
    myNotifications = result.items;
    _serverUnread = result.unreadCount;
    notifyListeners();
    // The agent's approvals ride along: their badge is the landowner's to clear.
    if (role == 'landowner') {
      try {
        await loadAgentInbox();
      } catch (_) {
        // The inbox is a convenience here; its own screen reports a failure.
      }
    }
  }

  // ── The AI farm agent ───────────────────────────────────────────────────────

  /// Every parcel's agent inbox (null until loaded): approvals and what it did.
  AgentInbox? agentInbox;

  /// Proposals waiting for the signed-in landowner: the inbox badge.
  int get pendingApprovals => agentInbox?.decidable ?? 0;

  /// One parcel's inbox when [parcelId] is given; otherwise every parcel's, kept for the badge.
  Future<AgentInbox> loadAgentInbox({String? parcelId}) async {
    final inbox = await _agents.inbox(parcelId: parcelId);
    if (parcelId == null) {
      agentInbox = inbox;
      notifyListeners();
    }
    return inbox;
  }

  Future<AgentAction> approveAgentAction(String id) async {
    final action = await _agents.approve(id);
    await _refreshAgentInbox();
    return action;
  }

  Future<AgentAction> rejectAgentAction(String id, {String? note}) async {
    final action = await _agents.reject(id, note: note);
    await _refreshAgentInbox();
    return action;
  }

  /// "Run agent now": the server queues a check of the parcel.
  Future<AgentRunStarted> runAgentNow(String parcelId) => _agents.runNow(parcelId);

  Future<void> _refreshAgentInbox() async {
    try {
      await loadAgentInbox();
    } catch (_) {
      // The decision went through; the badge catches up on the next load.
    }
  }

  Future<void> markAllNotifsRead() async {
    if (myNotifications == null) {
      for (var i = 0; i < _sampleNotifs.length; i++) {
        _sampleNotifs[i] = _sampleNotifs[i].copyWith(unread: false);
      }
      notifyListeners();
      return;
    }
    // Everything in the feed is unread, so reading all of it clears it.
    myNotifications = const [];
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
  /// Submitted, submitted but flagged as a possible duplicate, or queued on
  /// the phone for lack of signal.
  Future<ExpenseOutcome> submitExpense({
    required String parcelId,
    required String category,
    required double amountPkr,
    required String description,
    required String receiptPath,
    String? vendorId,
    bool? deliveredOnTime,
    bool paidBySubmitter = false,
  }) async {
    final ({ExpenseModel expense, bool flaggedDuplicate}) result;
    try {
      result = await _finance.submitExpense(
        parcelId: parcelId,
        category: category,
        amountPkr: amountPkr,
        description: description,
        receiptPath: receiptPath,
        vendorId: vendorId,
        deliveredOnTime: deliveredOnTime,
        paidBySubmitter: paidBySubmitter,
      );
    } on AppException catch (e) {
      if (!e.isNetwork) rethrow;
      // No signal: the claim and its receipt photo wait on the phone and show
      // in the ledger as "Waiting to sync".
      await _queue(OutboxType.expense, {
        'parcelId': parcelId,
        'parcelName': parcelChoices.where((c) => c.id == parcelId).firstOrNull?.name ?? '',
        'category': category,
        'amountPkr': amountPkr,
        'description': description,
        'vendorId': vendorId,
        'deliveredOnTime': deliveredOnTime,
        'paidBySubmitter': paidBySubmitter,
        'uploadKey': newUuid(),
      }, files: [receiptPath]);
      return ExpenseOutcome.queued;
    }
    await loadFinance();
    // Flagged, not blocked — the screen warns, the claim still stands.
    return result.flaggedDuplicate ? ExpenseOutcome.flaggedDuplicate : ExpenseOutcome.submitted;
  }

  /// Allocate a season's budget. Returns the budget as the server now reports
  /// it — spend and utilisation derived there, never computed on the phone.
  Future<BudgetModel?> setBudget({
    required String parcelId,
    required String season,
    required double amountPkr,
    int alertThresholdPct = 80,
  }) async {
    final created = await _finance.setBudget(
      parcelId: parcelId,
      season: season,
      amountPkr: amountPkr,
      alertThresholdPct: alertThresholdPct,
    );
    await loadFinance();
    return budgetById(created.id);
  }

  /// Change a budget's amount or alert threshold. Parcel and season are fixed
  /// once allocated — expenses are already counted against them.
  Future<BudgetModel?> updateBudget(String id, {double? amountPkr, int? alertThresholdPct}) async {
    await _finance.updateBudget(id, amountPkr: amountPkr, alertThresholdPct: alertThresholdPct);
    await loadFinance();
    return budgetById(id);
  }

  BudgetModel? budgetById(String id) {
    for (final b in budgets) {
      if (b.id == id) return b;
    }
    return null;
  }

  /// The landowner's vendors (a manager sees their landowner's). Null until loaded.
  List<VendorModel>? vendors;

  Future<void> loadVendors() async {
    if (!isAuthenticated) return;
    vendors = await _finance.vendors();
    notifyListeners();
  }

  Future<void> addVendor({
    required String name,
    String? phone,
    String? paymentTerms,
    String? notes,
  }) async {
    await _finance.addVendor(name: name, phone: phone, paymentTerms: paymentTerms, notes: notes);
    await loadVendors();
  }

  Future<void> removeVendor(String id) async {
    await _finance.removeVendor(id);
    await loadVendors();
  }

  Future<VendorHistory> vendorHistory(String id) => _finance.vendorHistory(id);

  // ---- Profit and loss per crop cycle (M7 FE-4) ----

  /// Every crop cycle with its costs and revenue (actual from recorded sales, else
  /// the plan's projection), and cost per acre across parcels. Read fresh.
  Future<CropCycleReport> cropCycles({String? parcelId}) => _finance.cropCycles(parcelId: parcelId);

  Future<void> recordHarvestSale(String planId, {required double quantity40kg,
          required double pricePkrPer40kg, required String soldOn, String? buyer}) =>
      _finance.recordSale(planId, quantity40kg: quantity40kg, pricePkrPer40kg: pricePkrPer40kg,
          soldOn: soldOn, buyer: buyer);

  Future<void> deleteHarvestSale(String saleId) => _finance.deleteSale(saleId);

  /// Email the expense report to the signed-in landowner (FR7.5).
  Future<FinanceReportReceipt> emailFinanceReport(
          {String? parcelId, String? season, String format = 'csv'}) =>
      _finance.emailReport(parcelId: parcelId, season: season, format: format);

  /// Parcels saved on the backend for the signed-in landowner. Null until
  /// [loadParcels] has succeeded once, so screens can fall back to sample data.
  List<ParcelModel>? myParcels;
  bool parcelsLoading = false;

  /// Completes when the parcel load in flight ends, whether it worked or not,
  /// so a caller that needs the parcels can wait for it instead of finding
  /// [myParcels] still null. Null when no load is running.
  Completer<void>? _parcelsLoad;

  /// Server parcels once loaded, sample parcels before sign-in / first load.
  List<Parcel> get parcels => myParcels?.map((p) => p.toParcel()).toList() ?? SampleData.parcels;

  /// The parcels this user can pick from, whichever role they are.
  ///
  /// A landowner gets the ones they own; a manager gets the ones assigned to
  /// them. `crop` is what is growing there (the disease scanner conditions on it)
  /// and `canCreateTasks` is the flag the landowner set on the assignment — a
  /// screen should disable rather than let the server answer 403.
  ///
  /// Empty before the matching load has run. Unlike [parcels] this does **not**
  /// fall back to [SampleData]: a sample parcel id is not a real one, and a
  /// picker offering one produces a request that can only fail.
  List<ParcelChoice> get parcelChoices {
    if (role == 'manager') {
      return (assignedParcels ?? const [])
          .map((p) => (id: p.parcelId, name: p.name, crop: p.activeCrop,
                       canCreateTasks: p.canCreateTasks))
          .toList();
    }
    return (myParcels ?? const [])
        .map((p) => (id: p.id, name: p.name, crop: p.activeCrop, canCreateTasks: true))
        .toList();
  }

  Future<void> loadParcels() async {
    if (!isAuthenticated || parcelsLoading) return;
    parcelsLoading = true;
    final done = _parcelsLoad = Completer<void>();
    notifyListeners();
    try {
      myParcels = await _parcels.getMyParcels();
    } finally {
      parcelsLoading = false;
      _parcelsLoad = null;
      done.complete();
      notifyListeners();
    }
  }

  // ---- Place search (the parcel map) ----

  /// Places matching a partial query, nearest [near] first — the map's centre,
  /// so "Alipur" means the one the landowner is looking at.
  Future<List<PlaceResult>> searchPlaces(String query, {LatLng? near}) =>
      _places.search(query, lat: near?.latitude, lon: near?.longitude);

  /// The named place nearest a point — names "my location".
  Future<PlaceResult?> reversePlace(LatLng at) => _places.reverse(at.latitude, at.longitude);

  /// The last few places picked on the parcel map, newest first. In memory only.
  List<PlaceResult> recentPlaces = const [];

  void rememberPlace(PlaceResult place) {
    recentPlaces = [
      place,
      ...recentPlaces.where((p) => !(p.name == place.name && p.subtitle == place.subtitle)),
    ].take(5).toList();
  }

  /// One parcel in full, including its crop history. The list endpoint does not
  /// carry history, so a detail screen fetches this rather than rendering the
  /// list row and filling the gaps with something invented.
  Future<ParcelModel> parcelDetail(String id) => _parcels.getById(id);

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

  /// Correct a parcel and put the server's copy in [myParcels]. See
  /// [ParcelRepository.updateParcel]: a redrawn boundary is measured again on
  /// the server, so the area shown afterwards is the one it returns.
  Future<ParcelModel> updateParcel(
    String id, {
    String? name,
    String? location,
    String? soilType,
    String? irrigation,
    ({double? ph, ({double n, double p, double k})? npk})? soil,
    List<LatLng>? coordinates,
  }) async {
    final parcel = await _parcels.updateParcel(id,
        name: name,
        location: location,
        soilType: soilType,
        irrigation: irrigation,
        soil: soil,
        coordinates: coordinates);
    myParcels = [for (final p in myParcels ?? const <ParcelModel>[]) p.id == id ? parcel : p];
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
    String recurrence = 'none',
    String? scanId,
  }) async {
    final created = await _tasks.create(
      parcelId: parcelId,
      title: title,
      instructions: instructions,
      successCriteria: successCriteria,
      assignedTo: assignedTo,
      priority: priority.name.toLowerCase(),
      dueAt: dueAt,
      recurrence: recurrence,
      scanId: scanId,
    );
    await loadTasks();
    return created;
  }

  // ---- Task templates (M5 FE-6) ----

  /// The user's saved task forms, newest first. Null until [loadTaskTemplates]
  /// has succeeded once; no sample fallback, since a sample template could only
  /// fill the form with someone else's words.
  List<TaskTemplate>? taskTemplates;

  Future<void> loadTaskTemplates() async {
    if (!isAuthenticated) return;
    taskTemplates = await _tasks.templates();
    notifyListeners();
  }

  /// Save the New Task form's words as a template. Throws AppException.
  Future<TaskTemplate> saveTaskTemplate({
    required String title,
    String? instructions,
    String? successCriteria,
    Priority priority = Priority.medium,
  }) async {
    final saved = await _tasks.saveTemplate(
      title: title,
      instructions: instructions,
      successCriteria: successCriteria,
      priority: priority.name,
    );
    taskTemplates = [saved, ...?taskTemplates];
    notifyListeners();
    return saved;
  }

  Future<void> deleteTaskTemplate(String id) async {
    await _tasks.deleteTemplate(id);
    taskTemplates = [for (final t in taskTemplates ?? const <TaskTemplate>[]) if (t.id != id) t];
    notifyListeners();
  }

  // ---- Disease scanning (FR6.1-FR6.3) ----

  /// Scans recorded on the server, newest first. Null until [loadScanHistory]
  /// has succeeded once.
  List<ScanResultModel>? scanHistory;

  /// The ten crops the model can be conditioned on. Empty until the model has
  /// loaded, so a screen must call [prepareDetector] before offering the list.
  List<String> get diseaseCrops => _detector.availableCrops;

  /// Field accuracy without a declared crop, and with one. The gap between them
  /// is large enough that the screen states it rather than hiding it.
  double? get diseaseOpenAccuracy => _detector.openAccuracy;
  double? get diseaseCropAccuracy => _detector.cropConditionedAccuracy;

  /// Loads the model. Slow on first call (a 21 MB interpreter), instant after.
  /// Throws [DiseaseModelUnavailable] when the weights are not in the build.
  Future<void> prepareDetector() => _detector.init();

  /// Classifies a leaf photo on this device. No image ever leaves the phone.
  Future<ScanResultModel> diagnose(String imagePath, {String? crop}) =>
      _detector.predict(imagePath, crop: crop);

  /// Step-by-step treatment for a diagnosed label, from the bundled pest &
  /// disease control table. Null when the table has nothing that fits.
  Future<Treatment?> treatmentFor(String rawLabel) => _treatments.forLabel(rawLabel);

  /// Records a scan the device computed. Throws AppException if it cannot be
  /// saved — the caller decides whether that is worth interrupting the farmer
  /// for, since the diagnosis on screen is already valid without the server.
  Future<ScanResultModel> recordScan(ScanResultModel result, {String? parcelId, String? taskId}) async {
    final saved = await _scans.record(result, parcelId: parcelId, taskId: taskId);
    (scanHistory ??= <ScanResultModel>[]).insert(0, saved);
    notifyListeners();
    return saved;
  }

  Future<void> loadScanHistory() async {
    if (!isAuthenticated) return;
    scanHistory = await _scans.history();
    notifyListeners();
  }

  // ---- Treatment record, recurrence and prevention (FR6.4–FR6.6, M6 FE-5/6) ----
  //
  // Read per call rather than cached: these are parcel records several people
  // write to, and a stale chain would hide a treatment someone else recorded.

  /// A parcel's scans by everyone on it, each with its treatment chain.
  Future<List<ScanResultModel>> parcelScanHistory(String parcelId) =>
      _scans.history(parcelId: parcelId);

  /// One scan with its treatment chain — what a disease task links back to.
  Future<ScanResultModel> scanDetail(String scanId) => _scans.scan(scanId);

  Future<ScanTreatment> recordTreatment(
    String scanId, {
    required TreatmentMethod method,
    String? product,
    String? doseText,
    String? notes,
    String? taskId,
  }) async {
    final t = await _scans.recordTreatment(scanId,
        method: method, product: product, doseText: doseText, notes: notes, taskId: taskId);
    // The personal feed carries the chain too; refresh it if it was loaded.
    if (scanHistory != null) await loadScanHistory();
    return t;
  }

  /// Rates a treatment. [photoPath] is uploaded only when the user picked one —
  /// the one place a disease photo leaves the phone, and only by choice.
  Future<void> rateTreatment(
    String treatmentId, {
    required int effectiveness,
    String? followUpScanId,
    String? photoPath,
    String? notes,
  }) async {
    final photoId = photoPath == null ? null : await _scans.uploadTreatmentPhoto(photoPath);
    await _scans.addFollowUp(treatmentId,
        effectiveness: effectiveness,
        followUpScanId: followUpScanId,
        photoId: photoId,
        notes: notes);
    if (scanHistory != null) await loadScanHistory();
  }

  Future<List<ScanInsight>> scanInsights({String? parcelId}) =>
      _scans.insights(parcelId: parcelId);

  Future<PreventionAdvice> scanPrevention({String? parcelId}) =>
      _scans.prevention(parcelId: parcelId);

  /// How the tasks are going (M5 FE-9): completion, turnaround, late work and who
  /// raised it, for one parcel or all of them. Read fresh each time it is opened.
  Future<TaskReport> taskReport({String? parcelId}) => _tasks.report(parcelId: parcelId);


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

  /// Every verified manager on Cropsify — the directory the Managers tab lists
  /// when nothing is typed. Kept apart from [managerResults] so a search does
  /// not wipe it. Null until [loadAllManagers] has run.
  List<ManagerModel>? allManagers;
  bool allManagersLoading = false;

  /// True when the last page came back full, so there may be more to fetch.
  bool allManagersHasMore = false;

  static const _managerPage = 50; // the server's maximum page size

  /// First page, or the next one with [more].
  Future<void> loadAllManagers({bool more = false}) async {
    if (!isAuthenticated || allManagersLoading) return;
    allManagersLoading = true;
    notifyListeners();
    try {
      final offset = more ? (allManagers?.length ?? 0) : 0;
      final page = await _managers.search(limit: _managerPage, offset: offset);
      allManagers = more ? [...?allManagers, ...page] : page;
      allManagersHasMore = page.length == _managerPage;
    } finally {
      allManagersLoading = false;
      notifyListeners();
    }
  }

  /// Who is on a parcel now, with the limits set for each of them.
  Future<List<ManagerModel>> managersOnParcel(String parcelId) =>
      _managers.assignmentsFor(parcelId);

  /// The managers working on **this landowner's** parcels, with which of them
  /// each one covers. Null until [loadMyManagers] has run.
  ///
  /// There is no single endpoint for this — `GET /managers/assignments` is
  /// per-parcel — so it fans out over the parcels and merges. A landowner has a
  /// handful of parcels, and the calls run in parallel.
  ///
  /// Worth the fan-out rather than reusing `ManagerModel.assignedParcels`: that
  /// counts the manager's parcels across the **whole platform**, so showing it
  /// on a landowner's screen reads as "two of yours" when it may be none of
  /// theirs.
  List<MyManager>? myManagers;
  bool myManagersLoading = false;

  Future<void> loadMyManagers() async {
    if (!isAuthenticated || myManagersLoading) return;
    // Opened before the parcels arrived: fetch them rather than leave the
    // screen waiting for a pull-to-refresh. The landowner shell builds every
    // tab at sign-in, while the parcels are still loading, so wait for that
    // load: without the parcels nobody is matched as hired.
    if (myParcels == null) {
      try {
        final inFlight = _parcelsLoad;
        if (inFlight != null) {
          await inFlight.future;
        } else {
          await loadParcels();
        }
      } on AppException {
        return; // offline: the screen keeps its "pull down to load" note
      }
      if (myParcels == null) return; // that load failed: same as offline
    }
    final choices = parcelChoices;
    if (choices.isEmpty) {
      myManagers = const [];
      notifyListeners();
      return;
    }

    myManagersLoading = true;
    notifyListeners();
    try {
      final lists = await Future.wait(
        choices.map((c) async {
          try {
            return (parcel: c, managers: await _managers.assignmentsFor(c.id));
          } on AppException {
            // One unreachable parcel must not empty the whole screen.
            return (parcel: c, managers: <ManagerModel>[]);
          }
        }),
      );

      final byId = <String, ManagerModel>{};
      final parcelsFor = <String, List<ParcelChoice>>{};
      final assignmentsFor = <String, List<String>>{};
      for (final entry in lists) {
        for (final m in entry.managers) {
          byId[m.id] = m;
          (parcelsFor[m.id] ??= <ParcelChoice>[]).add(entry.parcel);
          (assignmentsFor[m.id] ??= <String>[]).add(m.assignmentId ?? '');
        }
      }
      myManagers = byId.values.map((m) {
        final parcels = parcelsFor[m.id] ?? const <ParcelChoice>[];
        return (
          manager: m,
          parcelIds: [for (final p in parcels) p.id],
          parcelNames: [for (final p in parcels) p.name],
          assignmentIds: assignmentsFor[m.id] ?? const <String>[],
        );
      }).toList()
        ..sort((a, b) => b.parcelNames.length.compareTo(a.parcelNames.length));
    } finally {
      myManagersLoading = false;
      notifyListeners();
    }
  }

  /// This landowner's entry for one manager, or null if they work on none of
  /// this landowner's parcels.
  MyManager? myManagerEntry(String managerId) {
    for (final e in myManagers ?? const <MyManager>[]) {
      if (e.manager.id == managerId) return e;
    }
    return null;
  }

  /// Whoever manages [parcelId] now, or null. A parcel has at most one manager.
  MyManager? managerOfParcel(String parcelId) {
    for (final e in myManagers ?? const <MyManager>[]) {
      if (e.parcelIds.contains(parcelId)) return e;
    }
    return null;
  }

  /// A manager's full profile, with the contact details search leaves out.
  Future<ManagerModel> managerProfile(String managerId) =>
      _managers.profile(managerId);

  /// Give a manager access to a parcel and set the parcel's budget. Landowner
  /// only — the server refuses anyone else, whatever their permission level.
  /// [replace] hands over a parcel that already has a manager; without it the
  /// server refuses with `PARCEL_HAS_MANAGER`, since a parcel has one manager.
  Future<void> assignManager({
    required String parcelId,
    required String managerId,
    required double budgetPkr,
    String permissionLevel = 'standard',
    double? maxExpenseAmount,
    bool canCreateTasks = true,
    bool replace = false,
    double? monthlySalaryPkr,
  }) async {
    await _managers.assign(
      parcelId: parcelId,
      managerId: managerId,
      permissionLevel: permissionLevel,
      maxExpenseAmount: maxExpenseAmount,
      canCreateTasks: canCreateTasks,
      budgetPkr: budgetPkr,
      replace: replace,
      monthlySalaryPkr: monthlySalaryPkr,
    );
    // The "Hired" badge and the Ledger's budget both changed.
    await _refreshAfterHandover(managers: true);
  }

  /// Re-read what handing a parcel over changed. The handover itself already
  /// succeeded, so a failed refresh must not be reported as a failed handover —
  /// pull-to-refresh catches up.
  Future<void> _refreshAfterHandover({required bool managers}) async {
    try {
      await Future.wait([if (managers) loadMyManagers(), loadFinance()]);
    } on AppException {
      // Stale until the next refresh; nothing the user needs to act on.
    }
  }

  /// Remove a manager owed nothing. Owed salary -> [AppException] with code
  /// `UNPAID_SALARY`; use [settleManager] instead.
  Future<void> removeManager(String assignmentId) async {
    await _managers.revokeAssignment(assignmentId);
    await _refreshAfterHandover(managers: true);
  }

  // ---- Manager salary (server-computed; see ManagerPay) ----

  Future<ManagerPay> managerPay(String assignmentId) => _managers.pay(assignmentId);

  /// The signed-in manager's own salary on every parcel.
  Future<MyPay> myPay() => _managers.myPay();

  Future<SalarySuggestion> salarySuggestion(String parcelId) => _managers.salarySuggestion(parcelId);

  Future<List<ManagerReview>> managerReviews(String managerId, {String? parcelId}) =>
      _managers.reviews(managerId, parcelId: parcelId);

  /// The tasks a manager was given on one parcel, newest first.
  Future<List<TaskModel>> managerTasksOnParcel(String managerId, String parcelId, {int limit = 5}) =>
      _tasks.list(parcelId: parcelId, assignedTo: managerId, limit: limit);

  /// A salary change is a proposal: it applies once the manager accepts it.
  Future<SalaryProposal> proposeManagerSalary(String assignmentId,
          {double? monthlySalaryPkr, String? reason, bool followScale = false}) =>
      _managers.proposeSalary(assignmentId,
          monthlySalaryPkr: monthlySalaryPkr, reason: reason, followScale: followScale);

  Future<void> withdrawSalaryProposal(String assignmentId) => _managers.withdrawSalaryProposal(assignmentId);

  /// The signed-in manager accepts or declines a landowner's salary change.
  Future<void> answerSalaryProposal(String assignmentId, {required bool accept, String? note}) =>
      _managers.answerSalaryProposal(assignmentId, accept: accept, note: note);

  Future<void> recordManagerPayment(String assignmentId, {
    required double amountPkr,
    required String method,
    String? paidOn,
    String? note,
    String? receiptPath,
  }) async {
    final receiptId = receiptPath == null ? null : await _managers.uploadSalaryReceipt(receiptPath);
    await _managers.recordPayment(assignmentId,
        amountPkr: amountPkr, method: method, paidOn: paidOn, note: note,
        receiptAttachmentId: receiptId);
  }

  Future<void> voidManagerPayment(String assignmentId, String paymentId, String reason) =>
      _managers.voidPayment(assignmentId, paymentId, reason);

  /// Pay what is owed and remove the manager in one step.
  Future<void> settleManager(String assignmentId,
      {required String method, String? note, String? receiptPath}) async {
    final receiptId = receiptPath == null ? null : await _managers.uploadSalaryReceipt(receiptPath);
    await _managers.settle(assignmentId, method: method, note: note, receiptAttachmentId: receiptId);
    await _refreshAfterHandover(managers: true);
  }

  // ── Paying a manager through Cropsify ───────────────────────────────────────
  //
  // The landowner pays Cropsify on Safepay's page; Cropsify pays the manager
  // out to their payout account. Like Pro, the app opens the link and asks the
  // server again when it comes back — it never decides a payment went through.

  /// Open a Safepay checkout for everything owed. [settle]: "Pay & remove".
  Future<TransferCheckout> payManagerThroughCropsify(String assignmentId, {bool settle = false}) async {
    final c = await _payouts.checkout(assignmentId, settle: settle);
    if (c.removed) await _refreshAfterHandover(managers: true);
    return c;
  }

  /// Ask the server how a payment through Cropsify is going.
  Future<ManagerTransfer> refreshTransfer(String transferId) async {
    final t = await _payouts.refresh(transferId);
    // A settlement that went through removed the manager.
    if (t.kind == 'settlement' && !t.isAwaitingPayment && !t.isPaymentFailed) {
      await _refreshAfterHandover(managers: true);
    }
    return t;
  }

  Future<ManagerTransfer> cancelTransfer(String transferId) => _payouts.cancel(transferId);

  /// The manager's payout account (manager only).
  Future<PayoutAccount?> payoutAccount() => _payouts.account();

  Future<PayoutAccount?> savePayoutAccount({
    required String method,
    required String accountTitle,
    required String accountNumber,
    String? bankName,
    String? password,
  }) =>
      _payouts.saveAccount(
          method: method, accountTitle: accountTitle, accountNumber: accountNumber,
          bankName: bankName, password: password);

  /// The signed-in worker's wage payments, their payout account and any code
  /// request still waiting (`GET /wages/mine`).
  Future<MyWagePayments> myWagePayments() => _wages.mine();

  /// A worker's payout account is only saved once they type the code texted to
  /// their own phone: this asks for the code. On a server with no SMS gateway
  /// the reply carries a test code ([PendingPayoutCode.sandboxCode]).
  Future<PendingPayoutCode> startWorkerPayoutAccount({
    required String method,
    required String accountTitle,
    required String accountNumber,
  }) =>
      _payouts.startWorkerAccount(method: method, accountTitle: accountTitle, accountNumber: accountNumber);

  /// The code typed in: the account becomes the worker's.
  Future<PayoutAccount?> verifyWorkerPayoutAccount({required String requestId, required String code}) =>
      _payouts.verifyAccount(requestId: requestId, code: code);

  Future<ManagerTransfer> confirmTransferReceived(String transferId) => _payouts.confirmReceived(transferId);

  Future<ManagerTransfer> reportTransferNotReceived(String transferId, {String? note}) =>
      _payouts.reportNotReceived(transferId, note: note);

  /// Emails an invitation to somebody not yet on Cropsify and sets the parcel's
  /// budget. Returns once the mail server has accepted it — the server withdraws
  /// the invitation (and leaves the budget alone) if it could not.
  Future<({String invitationId, String token, String link})> inviteManager({
    required String parcelId,
    required String email,
    required double budgetPkr,
    String? phone,
    double? monthlySalaryPkr,
  }) async {
    final sent = await _managers.invite(
      parcelId: parcelId,
      email: email,
      phone: phone,
      budgetPkr: budgetPkr,
      monthlySalaryPkr: monthlySalaryPkr,
    );
    await _refreshAfterHandover(managers: false);
    return sent;
  }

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
    // The whole roster, not just this parcel's: the manager's list shows every
    // parcel they run, and a filtered reload would drop the others from it.
    await loadWorkers();
  }

  /// The server's record of the worker the roster calls [workerId].
  WorkerModel? workerRecord(String workerId) =>
      (myWorkers ?? const <WorkerModel>[]).where((w) => w.id == workerId).firstOrNull;

  /// Take a worker off their parcel. Worked days no wage request covers ->
  /// [AppException] with code `UNPAID_WAGES`: request their wages first.
  Future<void> removeWorker(String workerId) async {
    await _workerRepo.remove(workerId);
    await loadWorkers();
  }

  // ---- Workers' wages (server-computed; see WageRequest) ----
  //
  // The manager asks for a period's wages, worked out by the server from
  // attendance; the landowner approves and pays once on Safepay's page, and
  // Cropsify pays each worker. Like paying a manager, the app opens the link and
  // asks the server again when it comes back — it never decides a payment went
  // through.

  Future<WagePreview> wagePreview({required String parcelId, required DateTime from, required DateTime to}) =>
      _wages.preview(parcelId: parcelId, from: from, to: to);

  Future<WageRequest> requestWages({
    required String parcelId,
    required DateTime from,
    required DateTime to,
    required List<WageLineChoice> lines,
    String? note,
  }) =>
      _wages.create(parcelId: parcelId, from: from, to: to, lines: lines, note: note);

  Future<List<WageRequest>> wageRequests({String? parcelId}) => _wages.list(parcelId: parcelId);

  Future<WageRequest> wageRequest(String id) => _wages.get(id);

  /// "Approve & pay": a Safepay link for the Cropsify part, none for cash only.
  Future<WageCheckout> approveWageRequest(String id) => _wages.approve(id);

  Future<WageRequest> rejectWageRequest(String id, String reason) => _wages.reject(id, reason);

  Future<WageRequest> withdrawWageRequest(String id) => _wages.withdraw(id);

  Future<WageRequest> refreshWageRequest(String id) async {
    final r = await _wages.refresh(id);
    // A Pay & remove that went through took the worker off the parcel.
    if (r.settlesWorker && !r.isOpen && role == 'manager') {
      try {
        await loadWorkers();
      } on AppException {
        // The payment is settled either way; the roster catches up on refresh.
      }
    }
    return r;
  }

  Future<WageRequest> cancelWageCheckout(String id) => _wages.cancelCheckout(id);

  // ---- The manager paying one worker directly (as a landowner pays a manager) ----

  /// What [workerId] is owed now: days worked since last paid × daily wage.
  Future<WorkerOwed> workerOwed(String workerId) => _wages.owed(workerId);

  /// Pay [workerId] what is owed. `cropsify` returns a Safepay link to open;
  /// `cash` is recorded as handed over. [settle]: Pay & remove — the worker
  /// leaves once the payment is confirmed (at once when nothing is owed).
  Future<WorkerPayResult> payWorker(String workerId, {String method = 'cropsify', bool settle = false}) async {
    final r = await _wages.payWorker(workerId, method: method, settle: settle);
    if (r.removed) await loadWorkers();
    return r;
  }

  /// The manager paid this worker's line in cash, by hand.
  Future<void> markWageCashPaid(String lineId) => _wages.markCashPaid(lineId);

  // ---- Workers a manager can hire ----

  /// Workers whose stated area is in the manager's region — the directory the
  /// Hire workers screen lists when nothing is typed. Null until
  /// [loadNearbyWorkers] has run; never sample data, since hiring one sends
  /// their id to the server.
  List<WorkerCandidate>? nearbyWorkers;
  bool nearbyWorkersLoading = false;
  bool nearbyWorkersHasMore = false;

  /// The place names the server took "your region" to mean: the manager's own
  /// area and their parcels' locations. Empty when neither is known.
  List<String> workerRegion = const [];

  /// Results of a typed search, which reaches everyone on Cropsify. Kept apart
  /// from [nearbyWorkers] so a search does not wipe the regional list.
  List<WorkerCandidate>? workerSearchResults;
  bool workerSearchLoading = false;

  static const _workerPage = 30;

  Future<void> loadNearbyWorkers({bool more = false}) async {
    if (!isAuthenticated || nearbyWorkersLoading) return;
    nearbyWorkersLoading = true;
    notifyListeners();
    try {
      final offset = more ? (nearbyWorkers?.length ?? 0) : 0;
      final page = await _workerRepo.directory(limit: _workerPage, offset: offset);
      nearbyWorkers = more ? [...?nearbyWorkers, ...page.workers] : page.workers;
      workerRegion = page.region;
      nearbyWorkersHasMore = page.workers.length == _workerPage;
    } finally {
      nearbyWorkersLoading = false;
      notifyListeners();
    }
  }

  Future<void> searchWorkers(String query) async {
    if (!isAuthenticated || workerSearchLoading) return;
    workerSearchLoading = true;
    notifyListeners();
    try {
      workerSearchResults = (await _workerRepo.directory(query: query)).workers;
    } finally {
      workerSearchLoading = false;
      notifyListeners();
    }
  }

  /// Take on a worker found in the directory. Their account is sent, not the
  /// name: the server copies name and phone from it, and refuses someone who
  /// is not taking work or is already on that parcel.
  Future<void> hireWorker({
    required WorkerCandidate candidate,
    required String parcelId,
    required double dailyWagePkr,
    String? skill,
  }) async {
    await _workerRepo.register(
      parcelId: parcelId,
      fullName: candidate.fullName,
      dailyWagePkr: dailyWagePkr,
      skill: skill,
      userId: candidate.id,
    );
    // The roster gains them, and the directory now marks them "Hired".
    await loadWorkers();
    await _quietly(loadNearbyWorkers);
  }

  // ---- Where a manager or worker works, and for how long ----

  /// What the signed-in manager or worker gave as their area. Managers show it
  /// to landowners and it seeds the region workers are suggested from;
  /// workers are found by managers through it. Null until [loadMyWorkDetails].
  String? myArea;

  /// Years of farm experience, shown on their card to whoever is hiring.
  int? myYearsExperience;

  Future<void> loadMyWorkDetails() async {
    if (!isAuthenticated) return;
    final id = user?.id;
    if (role == 'manager' && id != null) {
      final p = await _managers.profile(id);
      myArea = p.location;
      myYearsExperience = p.yearsExperience;
    } else if (role == 'worker') {
      final p = await _workerRepo.myProfile();
      myArea = p.location;
      myYearsExperience = p.yearsExperience;
    } else {
      return;
    }
    notifyListeners();
  }

  /// Null fields are left as they are.
  Future<void> updateMyWorkDetails({String? area, int? yearsExperience}) async {
    if (role == 'manager') {
      final p = await _managers.updateMyProfile(location: area, yearsExperience: yearsExperience);
      myArea = p.location;
      myYearsExperience = p.yearsExperience;
      // A new area can change who counts as nearby.
      if (area != null) nearbyWorkers = null;
    } else if (role == 'worker') {
      final p = await _workerRepo.updateMyProfile(location: area, yearsExperience: yearsExperience);
      myArea = p.location;
      myYearsExperience = p.yearsExperience;
    }
    notifyListeners();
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

  // ---- Worker performance and feedback (M1 FE-7) ----

  Future<List<WorkerRating>> workerRatings(String workerId) => _workerRepo.ratings(workerId);

  Future<WorkerPerformance> workerPerformance(String workerId, {int months = 6}) =>
      _workerRepo.performance(workerId, months: months);

  /// A manager's rating, with any training recommended. Throws [AppException]
  /// with the field the server refused (`feedback`, `trainingTopics`).
  Future<void> rateWorker(String workerId, {required int stars, required String feedback,
          List<String> trainingTopics = const [], String? trainingNote}) =>
      _workerRepo.rate(workerId, stars: stars, feedback: feedback,
          trainingTopics: trainingTopics, trainingNote: trainingNote);
  /// The manager's tasks: the same server list as [tasks], which the API scopes
  /// to the parcels this manager is assigned to. The manager's own sample set
  /// stands in only until it loads — it used to be the only thing ever shown.
  final List<TaskItem> _sampleMgrTasks = SampleData.freshMgrTasks();
  List<TaskItem> get mgrTasks => _taskItems ?? _sampleMgrTasks;

  /// Likewise the expenses on this manager's parcels.
  final List<ExpenseItem> _sampleMgrExpenses = SampleData.freshMgrExpenses();
  List<ExpenseItem> get mgrExpenses => _expenseItems ?? _sampleMgrExpenses;

  /// Whether [t] is a real task. A sample one has no server side, so actions on
  /// it stay on the phone; a real one must never be changed only on the phone.
  bool isLiveTask(TaskItem t) => myTasks != null && taskModelFor(t) != null;

  /// One task with its subtasks, proof count and log. The list endpoint carries
  /// none of those, so a detail screen asks for this.
  Future<TaskModel> taskDetail(String id) => _tasks.getById(id);

  /// A task's comment thread (M5 FE-3), read fresh when the task is opened.
  Future<List<TaskComment>> taskComments(String taskId) => _tasks.comments(taskId);

  /// Post a comment; the other party is told by the server. Throws [AppException].
  Future<TaskComment> addTaskComment(String taskId, String body) => _tasks.addComment(taskId, body);

  int get mgrSubmittedCount => mgrTasks.where((t) => t.status == TaskStatus.submitted).length;
  int get mgrActiveWorkers => workers.where((w) => w.present).length;

  Future<void> addSubtask(TaskItem t, String title, {String? details, String? workerUserId}) async {
    if (title.trim().isEmpty) return;
    if (!isLiveTask(t)) {
      t.subtasks.add(Subtask(title: title.trim(), details: details?.trim() ?? ''));
      notifyListeners();
      return;
    }
    final created = await _tasks.addSubtask(t.id,
        title: title, details: details, assignedWorkerId: workerUserId);
    final s = created.toSubtask();
    s.workerName ??= _workerName(workerUserId);
    t.subtasks.add(s);
    notifyListeners();
  }

  /// The workers a job on this parcel can go to: the parcel's own, by login.
  /// A worker the manager registered who has not signed up yet has no login,
  /// so is listed for the picker to show as not yet reachable.
  List<WorkerModel> workersOnParcel(String parcelId) =>
      (myWorkers ?? const <WorkerModel>[]).where((w) => w.parcelId == parcelId).toList();

  String? _workerName(String? userId) => userId == null
      ? null
      : (myWorkers ?? const <WorkerModel>[]).where((w) => w.userId == userId).firstOrNull?.fullName;

  /// Give an existing subtask to a worker; the server checks they work on the parcel.
  Future<void> assignSubtaskWorker(Subtask s, WorkerModel worker) async {
    final userId = worker.userId;
    if (s.id == null || userId == null) return;
    await _tasks.assignSubtask(s.id!, userId);
    s
      ..workerId = userId
      ..workerName = worker.fullName;
    notifyListeners();
  }

  /// Take a proof photo off a task (one of your own, before it is submitted).
  Future<TaskModel> removeTaskProof(TaskItem t, String attachmentId) async {
    final updated = await _tasks.removeProof(t.id, attachmentId);
    await loadTasks();
    return updated;
  }

  /// The landowner changing a task that is not finished yet; the manager is told.
  Future<void> editTask(TaskItem t,
      {String? title, String? instructions, String? successCriteria, Priority? priority, DateTime? dueAt}) async {
    await _tasks.update(t.id,
        title: title,
        instructions: instructions,
        successCriteria: successCriteria,
        priority: priority?.name.toLowerCase(),
        dueAt: dueAt);
    await loadTasks();
  }

  /// Delete a task nobody has worked on. Throws the server's 409 when work is
  /// recorded on it; [cancelTask] is the answer then.
  Future<void> deleteTask(TaskItem t) async {
    await _tasks.delete(t.id);
    await loadTasks();
  }

  /// Call a task off, keeping its history (photos, ticks, submissions).
  Future<void> cancelTask(TaskItem t, {String? reason}) async {
    await _tasks.setStatus(t.id, 'cancelled', note: reason);
    await loadTasks();
  }

  /// Ticked at once, put back if the server refuses.
  Future<void> toggleSubtask(TaskItem t, Subtask s) async {
    s.done = !s.done;
    notifyListeners();
    if (s.id == null) return;
    try {
      await _tasks.setSubtaskDone(s.id!, s.done);
    } catch (_) {
      s.done = !s.done;
      notifyListeners();
      rethrow;
    }
  }

  Future<void> removeSubtask(TaskItem t, Subtask s) async {
    final at = t.subtasks.indexOf(s);
    t.subtasks.remove(s);
    notifyListeners();
    if (s.id == null) return;
    try {
      await _tasks.removeSubtask(s.id!);
    } catch (_) {
      t.subtasks.insert(at, s);
      notifyListeners();
      rethrow;
    }
  }

  /// Photograph the finished work and attach it to the task (FR5.14), with a
  /// GPS fix when one can be had. No fix still uploads — the photo is evidence
  /// either way, and the server records that the location is unknown.
  /// Null when there was no signal: the photo is kept on the phone (copied out
  /// of the camera's temporary folder) with the time and place it was taken,
  /// and uploaded when the connection returns.
  Future<TaskModel?> attachTaskProof(TaskItem t, String filePath) async {
    final fix = await _currentFix();
    try {
      final updated = await _tasks.attachProof(t.id, filePath, lat: fix?.$1, lng: fix?.$2);
      await loadTasks();
      return updated;
    } on AppException catch (e) {
      if (!e.isNetwork) rethrow;
      await _queue(OutboxType.taskProof, {
        'taskId': t.id,
        'taskTitle': t.title,
        'lat': fix?.$1,
        'lng': fix?.$2,
        'uploadKey': newUuid(),
      }, files: [filePath]);
      return null;
    }
  }

  /// Send the task to the landowner (FR5.17). The server refuses it without a
  /// proof photo, and the screen shows that refusal rather than pretending.
  /// Returns true when it was queued for lack of signal. A queued submit goes
  /// after any proof photo queued before it — the queue keeps their order.
  Future<bool> submitTaskForReview(TaskItem t, {String? note}) async {
    final text = note?.trim().isEmpty ?? true ? null : note!.trim();
    try {
      await _tasks.submit(t.id, note: text);
    } on AppException catch (e) {
      if (!e.isNetwork) rethrow;
      await _queue(OutboxType.taskSubmit, {'taskId': t.id, 'taskTitle': t.title, 'note': text});
      return true;
    }
    await loadTasks();
    return false;
  }

  // The four below change only the phone, so they are for sample data alone —
  // the demo before sign-in. A real task, expense or worker is changed through
  // the server or not at all: an edit that lives only on one phone is exactly
  // the unverifiable record this app exists to replace.

  void assignWorker(TaskItem t, String workerName) {
    _sampleOnly(isLiveTask(t), 'assignWorker');
    t.worker = workerName;
    if (t.status == TaskStatus.assigned) t.status = TaskStatus.inProgress;
    notifyListeners();
  }

  void markTaskDone(TaskItem t) {
    _sampleOnly(isLiveTask(t), 'markTaskDone');
    t.status = TaskStatus.done;
    notifyListeners();
  }

  /// Tasks and expenses are evidence (FR5.10): the server has no delete for
  /// either, so a real one cannot be removed from the phone.
  void deleteMgrTask(TaskItem t) {
    _sampleOnly(isLiveTask(t), 'deleteMgrTask');
    mgrTasks.remove(t);
    notifyListeners();
  }

  bool get mgrExpensesLive => myExpenses != null;

  /// The server's record behind a list row: receipt id, duplicate link, review
  /// note. Null for a sample expense.
  ExpenseModel? expenseModelFor(ExpenseItem item) =>
      (myExpenses ?? const <ExpenseModel>[]).where((e) => e.id == item.id).firstOrNull;

  void deleteMgrExpense(ExpenseItem x) {
    _sampleOnly(mgrExpensesLive, 'deleteMgrExpense');
    mgrExpenses.remove(x);
    notifyListeners();
  }

  void addWorker(Worker w) {
    _sampleOnly(isAuthenticated, 'addWorker');
    workers.add(w);
    notifyListeners();
  }

  /// Fail loudly if a sample-only mutation reaches real data, rather than let
  /// a screen show a change the server never heard about.
  void _sampleOnly(bool live, String what) {
    if (live) throw StateError('$what changes sample data only; use the API for real records');
  }

  // ---- Worker ----

  /// The worker's own jobs from the server. Null until loaded, when the
  /// sample set stands in — it used to be the only thing ever shown.
  List<WorkerTaskModel>? _jobItems;
  final List<WorkerTaskModel> _sampleWorkerTasks = SampleData.freshWorkerTasks();
  /// Signed in, never the sample jobs: a worker would take invented work on
  /// someone else's parcel as theirs. Empty until loaded instead.
  List<WorkerTaskModel> get workerTasks =>
      _jobItems ?? (isAuthenticated ? const [] : _sampleWorkerTasks);
  /// This worker's own month and pay. Null until loaded.
  List<AttendanceModel>? myAttendance;
  WageStatement? myWages;

  final List<AttendanceDay> _sampleAttendance = List.of(SampleData.attendance);
  final List<PaymentEntry> _samplePayments = List.of(SampleData.payments);

  /// As [workerTasks]: the sample month and payments are for the demo before
  /// sign-in. A signed-in worker no manager has registered has neither, and an
  /// invented calendar or pay slip would read as theirs.
  List<AttendanceDay> get attendance =>
      myAttendance?.map((a) => a.toAttendanceDay()).toList() ??
      (isAuthenticated ? const [] : _sampleAttendance);

  List<PaymentEntry> get payments =>
      myWages?.toPaymentEntries() ?? (isAuthenticated ? const [] : _samplePayments);

  /// The worker record this signed-in worker belongs to, resolved from the
  /// parcels they are on. Needed to ask for their own wages.
  String? myWorkerId;

  /// That record in full — skill, parcel and today's attendance — for the
  /// worker's Today screen. Null before it loads, and when no manager has put
  /// this worker on a roster yet.
  WorkerModel? myWorkerRecord;

  /// The worker's first name for the greeting: theirs once signed in, the
  /// demo's before.
  String get workerFirstName {
    final name = displayName.trim();
    return name.isEmpty ? '' : name.split(RegExp(r'\s+')).first;
  }

  /// Urdu for the roles the Register worker form offers; anything else a
  /// manager or worker typed is shown as written.
  static const _skillsUr = {
    'Field hand': 'کھیت مزدور',
    'Irrigation': 'آبپاشی',
    'Sprayer': 'سپرے',
    'Harvest': 'کٹائی',
    'General field worker': 'کھیت مزدور',
  };

  /// "Sprayer · Alipur01" — the worker's role and parcel, from their record.
  String workerRoleLine({bool urdu = false}) {
    if (!isAuthenticated) return urdu ? 'کھیت مزدور · چک ۱۲ شمالی' : 'Field hand · Chak 12 North';
    final w = myWorkerRecord;
    if (w == null) return urdu ? 'ابھی کسی فارم پر رجسٹر نہیں' : 'Not on a farm yet';
    final skill = w.skill?.trim().isNotEmpty == true ? w.skill!.trim() : 'Field hand';
    return [
      urdu ? (_skillsUr[skill] ?? skill) : skill,
      if (w.parcelName != null) w.parcelName!,
    ].join(' · ');
  }

  /// A check-in made with no signal, waiting on the phone to be sent.
  bool get workerCheckInQueued => outbox.pending.any((i) => i.type == OutboxType.checkIn);

  /// Today's check-out time, once the day is done.
  String? get workerCheckedOutAt {
    final out = myWorkerRecord?.todayCheckOut;
    return out == null ? null : _clock(out.toLocal());
  }

  /// True only while [loadMyWork] is running, so the worker's screens can show
  /// placeholders instead of "nothing yet". Cleared when it ends, however it
  /// ends — a failed load must not leave the placeholders up forever.
  bool workLoading = false;

  Future<void> loadMyWork() async {
    if (!isAuthenticated) return;
    workLoading = true;
    notifyListeners();
    try {
      await _loadMyWork();
    } finally {
      workLoading = false;
      notifyListeners();
    }
  }

  Future<void> _loadMyWork() async {
    // Jobs first and on their own: a worker can be given a job before anyone
    // has registered them on the roster, and should still see it.
    final jobs = await _tasks.mySubtasks();
    _jobItems = jobs.map((j) => j.toWorkerTask()).toList();
    _overlayQueuedWork();
    notifyListeners();

    final workers = await _workerRepo.list();
    // A worker sees only their own record; the first is theirs. None means no
    // manager has registered them yet — not checked in, rather than the
    // sample's default of checked in since 06:52.
    if (workers.isEmpty) {
      workerCheckedIn = false;
      myWorkerRecord = null;
      workerSince = '—';
      notifyListeners();
      return;
    }
    final me = workers.first;
    myWorkerId = me.id;
    myWorkerRecord = me;
    final results = await Future.wait([
      _workerRepo.attendanceForMonth(myWorkerId!),
      _workerRepo.wages(myWorkerId!),
    ]);
    myAttendance = results[0] as List<AttendanceModel>;
    myWages = results[1] as WageStatement;
    // From this worker's own record. `myWorkers` is the manager's list and is
    // never loaded for a worker, so reading it here left the sample default.
    workerCheckedIn = me.isCheckedInNow;
    if (me.todayCheckIn != null) {
      _stampCheckInTime(me.todayCheckIn!.toLocal());
    } else {
      // Not the demo's 06:52: no check-in today means no time to show.
      workerSince = '—';
    }
    _overlayQueuedWork();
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
  ///
  /// The 1400 × 24 figures are the sample's, for the demo before sign-in only;
  /// signed in with no statement yet, the honest number is zero.
  int get workerWage => myWages?.dailyWagePkr.round() ?? (isAuthenticated ? 0 : 1400);

  int get workerDaysWorked => myWages?.daysWorked ?? (isAuthenticated ? 0 : 24);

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
    // Signed in with no worker record: nothing to check in against. Saying so
    // beats a toggle that looks like attendance and records nothing.
    if (isAuthenticated && myWorkerId == null) return CheckInOutcome.notRegistered;

    // Signed out — the sample toggle, unchanged.
    if (!isAuthenticated) {
      workerCheckedIn = !workerCheckedIn;
      if (workerCheckedIn) _stampCheckInTime();
      notifyListeners();
      return CheckInOutcome.sample;
    }

    if (workerCheckedIn) {
      try {
        await checkOut();
      } on AppException catch (e) {
        if (!e.isNetwork) rethrow;
        // No signal: the check-out keeps this moment and goes when it can.
        await _queue(OutboxType.checkOut, const {});
        workerCheckedIn = false;
        notifyListeners();
        return CheckInOutcome.queuedOut;
      }
      return CheckInOutcome.checkedOut;
    }

    // No fix is still a check-in, just an unverified one. GPS needs no signal.
    final fix = await _currentFix();
    final AttendanceModel record;
    try {
      record = await checkIn(lat: fix?.$1, lng: fix?.$2);
    } on AppException catch (e) {
      if (!e.isNetwork) rethrow;
      // No signal: recorded now, with this time and place, sent when it can —
      // the server keeps the phone's time and marks it "recorded offline".
      await _queue(OutboxType.checkIn, {'lat': fix?.$1, 'lng': fix?.$2});
      workerCheckedIn = true;
      _stampCheckInTime();
      notifyListeners();
      return CheckInOutcome.queuedIn;
    }
    _stampCheckInTime();
    notifyListeners();

    return switch (record.isWithinGeofence) {
      true => CheckInOutcome.verified,
      false => CheckInOutcome.outsideBoundary,
      _ => CheckInOutcome.unverified,
    };
  }

  /// Where the phone is, or null when that cannot be had — location off,
  /// permission refused, or no fix inside 12 seconds. Callers treat null as
  /// "unknown", never as a failure.
  Future<(double, double)?> _currentFix() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return null;
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
      if (perm != LocationPermission.always && perm != LocationPermission.whileInUse) return null;
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.high),
      ).timeout(const Duration(seconds: 12));
      return (pos.latitude, pos.longitude);
    } catch (_) {
      return null;
    }
  }

  void _stampCheckInTime([DateTime? at]) {
    workerSince = _clock(at ?? DateTime.now());
  }

  static String _clock(DateTime at) {
    final t = TimeOfDay.fromDateTime(at);
    final h = t.hourOfPeriod == 0 ? 12 : t.hourOfPeriod;
    return '${h.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')} '
        '${t.period == DayPeriod.am ? 'AM' : 'PM'}';
  }

  // Sample jobs only: the start/submit-proof steps exist in the demo. A real
  // job is marked done or not done, which is all the server lets a worker change.
  void startWorkerTask(WorkerTaskModel t) {
    _sampleOnly(t.live, 'startWorkerTask');
    t.status = TaskStatus.inProgress;
    notifyListeners();
  }

  void submitWorkerTask(WorkerTaskModel t) {
    _sampleOnly(t.live, 'submitWorkerTask');
    t.status = TaskStatus.submitted;
    notifyListeners();
  }

  /// Tick step [step] of a real job (FR5.18). Shown at once; with no signal it
  /// is queued and sent in order, before the photo and the "done" that follow it.
  Future<void> completeJobStep(WorkerTaskModel t, int step) async {
    final previous = t.stepsDone;
    if (step > t.stepsDone) t.stepsDone = step;
    notifyListeners();
    try {
      final job = await _tasks.completeJobStep(t.id, step);
      t.stepsDone = job.stepsDone;
      notifyListeners();
    } on AppException catch (e) {
      if (e.isNetwork) {
        await _queue(OutboxType.jobStep, {'subtaskId': t.id, 'step': step, 'jobTitle': t.titleEn});
        return;
      }
      t.stepsDone = previous;
      notifyListeners();
      rethrow;
    }
  }

  /// The photo of the finished job, with the phone's GPS fix (FR5.20). Without a
  /// fix nothing is sent — the server would refuse it, and the worker is better
  /// told now to switch location on. With no signal the photo is kept on the
  /// phone with its time and place, and sent when the connection returns.
  Future<JobProofOutcome> attachJobProof(WorkerTaskModel t, String filePath) async {
    final fix = await _currentFix();
    if (fix == null) return JobProofOutcome.noLocation;
    try {
      final job = await _tasks.attachJobProof(t.id, filePath, lat: fix.$1, lng: fix.$2);
      t
        ..hasProof = job.hasProof
        ..proofWithinParcel = job.proofWithinParcel
        ..proofLocalPath = filePath;
      notifyListeners();
      return JobProofOutcome.sent;
    } on AppException catch (e) {
      if (!e.isNetwork) rethrow;
      await _queue(OutboxType.jobProof, {
        'subtaskId': t.id,
        'jobTitle': t.titleEn,
        'lat': fix.$1,
        'lng': fix.$2,
        'uploadKey': newUuid(),
      }, files: [filePath]);
      t
        ..hasProof = true
        ..proofLocalPath = filePath;
      notifyListeners();
      return JobProofOutcome.queued;
    }
  }

  /// The job's photo is on the phone, waiting for signal.
  bool jobProofQueued(String subtaskId) => outbox.pending
      .any((i) => i.type == OutboxType.jobProof && i.payload['subtaskId'] == subtaskId);

  /// Report a real job done, or not done after all. Shown at once, put back if
  /// the server refuses.
  Future<void> setJobDone(WorkerTaskModel t, bool done) async {
    final previous = t.status;
    t.status = done ? TaskStatus.done : TaskStatus.assigned;
    notifyListeners();
    try {
      await _tasks.setSubtaskDone(t.id, done);
    } on AppException catch (e) {
      if (e.isNetwork) {
        // No signal: the tick stays, and is sent when there is one.
        await _queue(OutboxType.jobDone, {'subtaskId': t.id, 'done': done});
        return;
      }
      t.status = previous;
      notifyListeners();
      rethrow;
    } catch (_) {
      t.status = previous;
      notifyListeners();
      rethrow;
    }
  }

  // ---- Messaging ----

  /// Conversations. Null until loaded; the sample threads stand in before then.
  List<ThreadModel>? myThreads;
  int unreadMessages = 0;

  final List<ThreadInfo> _sampleThreads = SampleData.threads;

  /// Signed in, only real conversations — never the sample threads, which would
  /// read as people this user has actually spoken to.
  List<ThreadInfo> get threads =>
      myThreads?.map((t) => t.toThreadInfo()).toList() ??
      (isAuthenticated ? const [] : _sampleThreads);

  // Live: new messages are pushed over a socket while the app is open and
  // signed in (see RealtimeService), not polled.

  StreamSubscription<MessageModel>? _incomingSub;
  StreamSubscription<bool>? _liveSub;
  final _arrivals = StreamController<MessageModel>.broadcast();
  final _resynced = StreamController<void>.broadcast();
  String? _viewingThreadId;

  /// Messages sent to this user, the moment they are sent. The thread screen
  /// adds the ones for its conversation.
  Stream<MessageModel> get messageArrivals => _arrivals.stream;

  /// The live connection came (back) up: whatever arrived while it was down
  /// was not pushed, so an open conversation should re-read itself.
  Stream<void> get messagesResynced => _resynced.stream;

  /// Whether new messages are arriving live. While false the thread screen
  /// falls back to re-reading every few seconds.
  bool get messagesLive => _farm.isLive;

  /// The thread screen says which conversation is on screen, so a message
  /// arriving in it is marked read at once rather than lighting up the badge.
  void viewingThread(String threadId) => _viewingThreadId = threadId;
  void leftThread(String threadId) {
    if (_viewingThreadId == threadId) _viewingThreadId = null;
  }

  void _goLive() {
    _incomingSub ??= _farm.incomingMessages().listen(_onIncomingMessage);
    _liveSub ??= _farm.liveConnection.listen((up) {
      if (!up || !isAuthenticated) return;
      unawaited(_quietly(loadThreads));
      _resynced.add(null);
    });
    _farm.connectLive();
  }

  void _stopLive() {
    _incomingSub?.cancel();
    _incomingSub = null;
    _liveSub?.cancel();
    _liveSub = null;
    _viewingThreadId = null;
    unawaited(_farm.disconnectLive());
  }

  /// The app went to the background, or came back. In the background the
  /// socket is closed — the phone's push notifications cover that — and it is
  /// reopened on return.
  void setForeground(bool foreground) {
    if (!isAuthenticated) return;
    if (foreground) {
      _goLive();
    } else {
      unawaited(_farm.disconnectLive());
    }
  }

  void _onIncomingMessage(MessageModel m) {
    if (!isAuthenticated) return;
    _arrivals.add(m);
    // The list's preview and the unread badge change either way; a message in
    // the conversation being looked at is read already.
    unawaited(_quietly(() async {
      if (m.threadId == _viewingThreadId) await _farm.markThreadRead(m.threadId);
      await loadThreads();
    }));
  }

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
    final info = result.thread.toThreadInfo(
      messages: result.messages,
      myUserId: user?.id,
    );
    // Messages written offline, still waiting, at the end of the conversation.
    info.messages.addAll(queuedBubbles(threadId));
    return info;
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

  /// Who this user may start a conversation with: landowner ↔ manager ↔ worker,
  /// one row per person and parcel. The server decides; this only shows it.
  Future<List<ChatContact>> chatContacts() => _farm.contacts();

  /// Open (or continue) the conversation with a contact, as the list row the
  /// thread screen starts from.
  Future<ThreadInfo> startConversation(ChatContact contact) async {
    final thread = await _farm.openThread(parcelId: contact.parcelId, userId: contact.userId);
    await loadThreads();
    final row = myThreads?.where((t) => t.id == thread.id).firstOrNull;
    return row?.toThreadInfo() ??
        ThreadInfo(
          id: thread.id,
          name: contact.name,
          sub: contact.parcelName,
          initials: contact.initials,
          role: contact.role,
        );
  }

  /// Send a recorded voice message: upload the audio, then the message. The
  /// bubble shows at once and is taken back if either step fails.
  Future<void> sendThreadVoice(ThreadInfo thread, String filePath, int durationMs) async {
    final pending = ChatBubble(
      me: true,
      voice: true,
      durationMs: durationMs,
      dur: formatVoiceDuration(durationMs),
      at: DateTime.now(),
      sending: true,
    );
    thread.messages.add(pending);
    notifyListeners();
    try {
      final audioId = await _farm.uploadVoice(filePath);
      await _farm.sendVoice(thread.id, audioId, durationMs);
      final i = thread.messages.indexOf(pending);
      if (i >= 0) {
        thread.messages[i] = ChatBubble(
          me: true,
          voice: true,
          audioId: audioId,
          durationMs: durationMs,
          dur: pending.dur,
          at: pending.at,
        );
      }
      notifyListeners();
      await loadThreads();
    } on AppException catch (e) {
      final i = thread.messages.indexOf(pending);
      if (!e.isNetwork) {
        if (i >= 0) thread.messages.removeAt(i);
        notifyListeners();
        rethrow;
      }
      // No signal: the recording is copied into the outbox and sent later.
      final item = await _queue(OutboxType.voice, {
        'threadId': thread.id,
        'durationMs': durationMs,
        'to': thread.name,
        'uploadKey': newUuid(),
      }, files: [filePath]);
      if (i >= 0) {
        thread.messages[i] = ChatBubble(
          me: true,
          voice: true,
          durationMs: durationMs,
          dur: pending.dur,
          at: pending.at,
          sending: true,
          outboxId: item.id,
        );
      }
      notifyListeners();
    } catch (_) {
      thread.messages.remove(pending);
      notifyListeners();
      rethrow;
    }
  }

  /// A voice message's audio as a local file, downloaded once and kept in the
  /// app's cache — replaying it costs nothing, and it plays offline afterwards.
  final Map<String, String> _voiceFiles = {};

  Future<String> voiceFile(String audioId) async {
    final cached = _voiceFiles[audioId];
    if (cached != null && File(cached).existsSync()) return cached;
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/voice_$audioId.m4a');
    if (!file.existsSync()) {
      await file.writeAsBytes(await _farm.voiceBytes(audioId), flush: true);
    }
    return _voiceFiles[audioId] = file.path;
  }

  // ---- Satellite crop health ----

  /// What the scheduled satellite agent last measured for one parcel. Read-only
  /// by design: there is no way to make it fetch imagery on demand (CON-8).
  /// Check `stale` and `limitations` before presenting the map as today's field.
  Future<SatelliteHealth> satelliteHealth(String parcelId) => _satellite.health(parcelId);

  /// A parcel's drawn boundary, whichever role is signed in: the landowner's own
  /// parcels, else the ones assigned to this manager. Empty when unknown — the
  /// satellite map then frames the measured pixels without an outline.
  List<LatLng> boundaryFor(String parcelId) =>
      myParcels?.where((p) => p.id == parcelId).firstOrNull?.coordinates ??
      assignedParcels?.where((p) => p.parcelId == parcelId).firstOrNull?.coordinates ??
      const [];

  Future<List<SatelliteScene>> satelliteHistory(String parcelId) => _satellite.history(parcelId);

  // ---- Weather, calendar, risks and the dashboard ----

  /// Weather is cached per parcel on the server and polled every 30 minutes; a
  /// reading older than that is fetched afresh when asked for. Check
  /// `current.stale` before presenting the reading as now.
  Future<ParcelWeather> weatherFor(String parcelId) => _farm.weatherFor(parcelId);

  /// Every visible parcel's latest reading, for the weather screen's switcher.
  Future<List<ParcelWeatherSummary>> weatherSummaries() => _farm.weatherSummaries();

  /// The parcel the weather screen last showed, so it reopens there. In memory
  /// only — a fresh launch starts from the first parcel.
  String? lastWeatherParcelId;

  Future<List<SprayWindow>> sprayWindows(String parcelId) => _farm.sprayWindows(parcelId);

  Future<List<WeatherAlert>> weatherAlerts({String? parcelId}) =>
      _farm.weatherAlerts(parcelId: parcelId);

  Future<void> acknowledgeWeatherAlert(String alertId) async {
    await _farm.acknowledgeAlert(alertId);
    notifyListeners();
  }

  /// FR8.4 / FR8.9: advice for the parcel's crop and growth stage.
  Future<WeatherAdvisory> weatherAdvisory(String parcelId) => _farm.weatherAdvisory(parcelId);

  /// FR2.14: the parcel's open next-crop suggestion, made when its last season
  /// ended. Null when there is none — or for anyone but the landowner, who alone
  /// can read recommendations.
  final RecommendationRepository _recommendations = RecommendationRepository();
  Future<({String id, List<String> crops})?> openCropSuggestion(String parcelId) async {
    if (role != 'landowner') return null;
    return _recommendations.openSuggestion(parcelId);
  }

  /// M1 FE-9: the seven-day irrigation plan for one parcel.
  Future<IrrigationPlan> irrigationPlan(String parcelId) => _farm.irrigationPlan(parcelId);

  /// Puts the plan's watering on the calendar and assigns it to the parcel's
  /// manager, then reloads tasks so it shows up in the task list straight away.
  Future<IrrigationScheduled> scheduleIrrigation(String parcelId, {String? date}) async {
    final result = await _farm.scheduleIrrigation(parcelId, date: date);
    await loadTasks();
    return result;
  }

  /// FR8.6: past weather, summarised on the server.
  Future<WeatherHistory> weatherHistory(String parcelId, {String? from, String? to}) =>
      _farm.weatherHistory(parcelId, from: from, to: to);

  /// FR2.10: the price every crop is costed at, with its source and age.
  Future<PriceBoard> priceBoard({String? province}) => _prices.board(province: province);

  /// Daily Punjab mandi prices for one crop.
  Future<PriceHistory> priceHistory(String cropId, {int days = 90}) =>
      _prices.history(cropId, days: days);

  /// Each mandi's quote for one crop on the latest day AMIS has.
  Future<MandiQuotes> mandiQuotes(String cropId) => _prices.markets(cropId);

  /// Weather banners the manager has closed this session (FR1.26: dismissible
  /// per session). In memory only — the alert itself stays until acknowledged.
  final Set<String> dismissedWeatherBanners = {};

  void dismissWeatherBanner(String alertId) {
    dismissedWeatherBanners.add(alertId);
    notifyListeners();
  }

  /// The season's activities across every active plan.
  List<PlanActivity> cropCalendar = const [];

  Future<void> loadCalendar({String? parcelId}) async {
    if (!isAuthenticated) return;
    cropCalendar = await _farm.calendar(parcelId: parcelId);
    notifyListeners();
  }

  Future<List<SeasonalPlan>> plans({String? parcelId, String? status}) =>
      _farm.plans(parcelId: parcelId, status: status);

  /// Withdraw a plan that has not been sown, so another crop can be chosen.
  /// The parcel's active crop and the plan's open tasks change on the server,
  /// so both are reloaded. Returns how many tasks were cancelled.
  Future<int> replanPlan(String planId) async {
    final cancelled = await _farm.replanPlan(planId);
    await Future.wait([_quietly(loadParcels), _quietly(loadTasks), _quietly(loadCalendar)]);
    return cancelled;
  }

  /// FR5.5: turn a due activity into real work, in one tap.
  /// The calendar for one parcel, without touching the shared [cropCalendar].
  /// A detail screen scoping to its own parcel must not empty the dashboard's
  /// view of every parcel.
  Future<List<PlanActivity>> calendarFor({String? parcelId}) =>
      _farm.calendar(parcelId: parcelId);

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

    // Marked as sending, so a refresh of the conversation that lands before the
    // server has it does not wipe it from the screen.
    final bubble = ChatBubble(me: true, text: body, at: DateTime.now(), sending: true);
    thread.messages.add(bubble);
    notifyListeners();

    // Sample threads before sign-in have no server side to talk to.
    if (myThreads == null) return;

    try {
      await _farm.sendMessage(thread.id, body);
      final i = thread.messages.indexOf(bubble);
      if (i >= 0) thread.messages[i] = ChatBubble(me: true, text: body, at: bubble.at);
      notifyListeners();
      await loadThreads();
    } on AppException catch (e) {
      final i = thread.messages.indexOf(bubble);
      if (!e.isNetwork) {
        if (i >= 0) thread.messages.removeAt(i);
        notifyListeners();
        rethrow;
      }
      // No signal: it waits in the outbox and goes when the connection returns.
      final item = await _queue(OutboxType.text, {'threadId': thread.id, 'body': body, 'to': thread.name});
      if (i >= 0) {
        thread.messages[i] =
            ChatBubble(me: true, text: body, at: bubble.at, sending: true, outboxId: item.id);
      }
      notifyListeners();
    } catch (_) {
      thread.messages.remove(bubble);
      notifyListeners();
      rethrow;
    }
  }


  // ---- Advisor / Work Helper chat ----

  String lang = 'en';

  /// The worker app in Urdu. Only workers get Urdu screens for now: the
  /// language switch is shared, and the landowner and manager screens are
  /// English-only, so they ignore it.
  bool get workerUrdu => role == 'worker' && lang == 'ur';

  late List<ChatMessage> chat = [ChatMessage(me: false, text: langEn.greeting)];
  bool aiTyping = false;

  Lang get _langPack => role == 'worker' ? (lang == 'en' ? wkrAiEn : wkrAiUr) : (lang == 'en' ? langEn : langUr);
  Lang get langPack => _langPack;

  void _resetChatGreeting() {
    _assistantSessionId = null;
    chat
      ..clear()
      ..add(ChatMessage(me: false, text: _langPack.greeting));
  }

  /// The server conversation the chat belongs to, started on the first question.
  String? _assistantSessionId;

  /// Start over: a new conversation, so earlier turns no longer shape the answers.
  void newChat() {
    if (aiTyping) return;
    _resetChatGreeting();
    notifyListeners();
  }

  void toggleLang() {
    final next = lang == 'en' ? 'ur' : 'en';
    final wasOnlyGreeting = chat.length == 1 && !chat[0].me;
    lang = next;
    if (wasOnlyGreeting) {
      _resetChatGreeting();
    }
    _syncApiLanguage();
    _speech.stop();
    notifyListeners();
    _saveLang(next);
  }

  /// Kept on the account so the choice follows the user to a new phone. With
  /// no signal it stays on this phone for now and goes with the next switch;
  /// the screens never wait on it.
  Future<void> _saveLang(String value) async {
    if (!isAuthenticated) return;
    try {
      final saved = await _auth.updateLang(value);
      if (user?.id == saved.id) user = saved;
    } catch (_) {}
  }

  /// The language a user signs in to: the one they chose last, on any phone;
  /// a worker who never chose gets Urdu (FR1.34), everyone else English.
  static String langFor({required String? chosen, required String role}) =>
      chosen ?? (role == 'worker' ? 'ur' : 'en');

  /// Server messages in the language the screens are in.
  void _syncApiLanguage() => ApiService().language = workerUrdu ? 'ur' : 'en';

  // ---- Read aloud (FR1.37, FR5.19) ----

  final SpeechService _speech;

  /// The phone's voice locale for the app's language.
  String get speechLocale => workerUrdu ? 'ur-PK' : 'en-US';

  /// Read [text] aloud in the app's language. Never with another language's
  /// voice: [SpeakOutcome.noVoice] when the phone has none for it.
  Future<SpeakOutcome> readAloud(String text) => _speech.speak(text, speechLocale);

  Future<void> stopReading() => _speech.stop();

  /// The "this phone has no Urdu voice" explanation is shown once per run;
  /// after that a tap only gets a short reminder.
  bool noVoiceExplained = false;

  /// Ask the assistant. Signed in, the question goes to the server (SRS M9) and the
  /// answer streams into the last bubble, with its sources and warnings. Signed
  /// out (the demo before login), the canned replies stand in.
  ///
  /// [scanId] attaches a plant photo already diagnosed on this phone and recorded
  /// ([recordScan]); [imagePath] and [scanLabel] are shown in the question's bubble.
  void sendChat(String text, {String? scanId, String? imagePath, String? scanLabel}) {
    final t = text.trim();
    if (t.isEmpty || aiTyping) return;
    chat.add(ChatMessage(me: true, text: t, imagePath: imagePath, scanLabel: scanLabel));
    if (isAuthenticated) {
      unawaited(_askAssistant(t, scanId: scanId));
      return;
    }
    aiTyping = true;
    notifyListeners();
    final isWorker = role == 'worker';
    Future.delayed(const Duration(milliseconds: 1100), () {
      chat.add(ChatMessage(me: false, text: isWorker ? workerAiReply(t, lang) : aiReply(t, lang)));
      aiTyping = false;
      notifyListeners();
    });
  }

  Future<void> _askAssistant(String question, {String? scanId}) async {
    aiTyping = true;
    // Not const: a const instance is canonicalised, so every placeholder would be
    // the same object, and the bubble is found again below by identity.
    // ignore: prefer_const_constructors
    final placeholder = ChatMessage(me: false, text: '', pending: true);
    chat.add(placeholder);
    notifyListeners();
    var current = placeholder;
    // The bubble is replaced in place; if the chat was reset meanwhile, the
    // answer is dropped rather than written into another conversation.
    void show(ChatMessage m) {
      final i = chat.indexOf(current);
      if (i < 0) return;
      chat[i] = m;
      current = m;
      notifyListeners();
    }

    final text = StringBuffer();
    try {
      _assistantSessionId ??= await _assistant.startSession();
      await for (final e in _assistant.ask(_assistantSessionId!, question, scanId: scanId)) {
        switch (e) {
          case AssistantToken(text: final piece):
            text.write(piece);
            aiTyping = false;
            show(ChatMessage(me: false, text: text.toString(), pending: true));
          case AssistantDone(:final reply):
            show(reply.toChatMessage());
          case AssistantFailed(:final message):
            show(ChatMessage(me: false, text: message, failed: true));
          case AssistantMeta():
            break;
        }
      }
      if (current.pending) {
        show(ChatMessage(me: false, text: text.toString(), failed: true));
      }
    } on AppException catch (e) {
      // The conversation is gone (deleted elsewhere): the next question starts a new one.
      if (e.statusCode == 404) _assistantSessionId = null;
      show(ChatMessage(me: false, text: e.isNetwork ? '' : e.message, failed: true));
    } finally {
      aiTyping = false;
      notifyListeners();
    }
  }
}

/// What a check-in tap actually achieved.
///
/// Four outcomes rather than a bool, because "recorded but outside the farm"
/// and "recorded but we could not tell" are different facts and the worker is
/// owed the right one.
enum ExpenseOutcome { submitted, flaggedDuplicate, queued }

/// What taking a job's photo achieved: sent, kept on the phone until there is
/// signal, or refused on the phone because there was no GPS fix (FR5.20).
enum JobProofOutcome { sent, queued, noLocation }

enum CheckInOutcome {
  /// Inside the parcel, or within the tolerance of its edge.
  verified,

  /// Recorded and flagged for the manager — not refused.
  outsideBoundary,

  /// Recorded with no fix. Not checked is not the same as failed.
  unverified,

  /// No signal: the check-in is saved on the phone with its time and place,
  /// and sent as soon as there is a connection.
  queuedIn,

  /// No signal: the check-out is saved and sent later, at its real time.
  queuedOut,

  checkedOut,

  /// Signed out; the sample toggle ran.
  sample,

  /// Signed in, but no manager has registered this worker on a farm yet.
  notRegistered,
}
