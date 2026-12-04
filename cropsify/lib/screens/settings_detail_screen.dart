import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../data/api/app_exception.dart';
import '../l10n/l10n.dart';
import '../data/models/billing.dart';
import '../data/models/device_session.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
// AppText.urdu: workers read these settings in Urdu, which Lexend cannot draw.
import '../theme.dart' show AppText;
import '../widgets/common.dart' show showToast;
import '../widgets/manager_ui.dart';
import 'logout_sheet.dart';
import 'profile_screen.dart';
import 'support/help_center.dart';

/// Detail page behind each row of the profile settings list. Each section has
/// its own shape in the design: toggles for notifications, a status card for
/// sync, a device list for security, a plan summary for billing, and the help
/// centre (support/help_center.dart).
class SettingsDetailScreen extends StatefulWidget {
  final String title;
  const SettingsDetailScreen({super.key, required this.title});
  @override
  State<SettingsDetailScreen> createState() => _SettingsDetailScreenState();
}

class _SettingsDetailScreenState extends State<SettingsDetailScreen> with WidgetsBindingObserver {
  static const _notifPrefs = [
    (key: 'push', label: 'Push notifications', desc: 'Alerts on this phone', on: true),
    (key: 'email', label: 'Email summary', desc: 'Daily summary at 7 PM to your inbox', on: true),
    (key: 'sms', label: 'SMS', desc: 'Critical alerts by text', on: false),
    (key: 'quiet', label: 'Quiet hours', desc: 'Mute 10 PM – 6 AM', on: false),
  ];

  late Map<String, bool> toggles = {for (final t in _notifPrefs) t.key: t.on};

  /// Urdu names of the switches, for the worker app.
  static const _notifLabelsUr = {
    'push': 'فون پر اطلاع',
    'email': 'ای میل خلاصہ',
    'sms': 'ایس ایم ایس',
    'quiet': 'خاموش اوقات',
  };

  /// The worker app in Urdu (see [AppState.workerUrdu]). Billing is never
  /// shown to a worker, so it stays English.
  bool get _ur => context.read<AppState>().workerUrdu;
  AppLocalizations get l => AppLocalizations.of(context);

  /// What the server can deliver on right now (push, email, sms, phone), from
  /// the same call as the switches. Empty until loaded — no warnings are shown
  /// on a guess.
  Map<String, dynamic> _channels = const {};

  /// Quiet hours are stored as a window; the screen offers the one in its label.
  static const _quietStart = '22:00';
  static const _quietEnd = '06:00';

  @override
  void initState() {
    super.initState();
    if (widget.title == 'Notifications' && context.read<AppState>().isAuthenticated) {
      _loadPrefs();
    }
    if (widget.title == 'Security & devices' && context.read<AppState>().isAuthenticated) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadSessions());
    }
    if (widget.title == 'Billing & plan' && context.read<AppState>().isAuthenticated) {
      WidgetsBinding.instance.addObserver(this);
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadBilling());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Back from Safepay's checkout in the browser: ask the server how it went.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || widget.title != 'Billing & plan') return;
    if (_checkoutOpened || (_billingData?.hasPendingPayment ?? false)) {
      _checkoutOpened = false;
      _checkPayment();
    }
  }

  /// Signed in, the switches show what is stored — not the design's defaults.
  Future<void> _loadPrefs() async {
    try {
      final result = await context.read<AppState>().notificationPrefs();
      if (!mounted) return;
      final row = result.preferences;
      setState(() {
        _channels = result.channels;
        if (row != null) {
          toggles = {
            'push': row['push_alerts'] != false,
            'email': row['email_digest'] != false,
            'sms': row['sms_alerts'] == true,
            'quiet': row['quiet_hours_start'] != null,
          };
        }
      });
    } catch (_) {
      if (mounted) showToast(context, l.settingsCouldNotLoadSaved);
    }
  }

  /// Flip one switch: shown at once, saved, put back if the save fails.
  Future<void> _toggle(String key) async {
    final on = !(toggles[key] ?? false);
    setState(() => toggles[key] = on);
    final app = context.read<AppState>();
    if (!app.isAuthenticated) return;
    final changes = switch (key) {
      'push' => {'pushAlerts': on},
      'email' => {'emailDigest': on},
      'sms' => {'smsAlerts': on},
      _ => {'quietHoursStart': on ? _quietStart : null, 'quietHoursEnd': on ? _quietEnd : null},
    };
    try {
      await app.updateNotificationPrefs(changes);
      if (mounted) showToast(context, _confirmation(key, on));
    } catch (_) {
      if (!mounted) return;
      setState(() => toggles[key] = !on);
      showToast(context, l.settingsCouldNotSaveCheck);
    }
  }

  /// What a change means, in a line.
  String _confirmation(String key, bool on) => _ur
      ? switch (key) {
          'push' => on ? 'فون پر اطلاعات آن' : 'فون پر اطلاعات بند — اطلاعات ایپ میں ملتی رہیں گی',
          'email' => on ? 'ای میل خلاصہ آن — اگلا شام 7 بجے' : 'ای میل خلاصہ بند',
          'sms' => on
              ? (_channels['sms'] == true ? 'اہم اطلاعات کے لیے ایس ایم ایس آن' : 'محفوظ — ایس ایم ایس سروس شروع ہونے پر آئیں گے')
              : 'ایس ایم ایس بند',
          _ => on ? 'خاموش اوقات آن، رات 10 سے صبح 6' : 'خاموش اوقات بند',
        }
      : switch (key) {
        'push' => on ? 'Push notifications on' : 'Push notifications off — alerts stay in the app',
        'email' => on ? 'Email summary on — next one at 7 PM' : 'Email summary off',
        'sms' => on
            ? (_channels['sms'] == true
                ? 'SMS on for critical alerts'
                : 'Saved — SMS will start once a paid SMS gateway is enabled')
            : 'SMS off',
        _ => on ? 'Quiet hours on, 10 PM – 6 AM' : 'Quiet hours off',
        };

  /// The line under each switch: what it really does here, and anything in the
  /// way. Notes appear only once the server has said what is available.
  ({String desc, String? note}) _describe(String key, AppState app) {
    final loaded = _channels.isNotEmpty;
    if (_ur) {
      return switch (key) {
        'push' => (
            desc: 'اس فون پر اطلاعات، چاہے ایپ بند ہو',
            note: !loaded
                ? null
                : _channels['push'] != true
                    ? 'سرور پر ابھی یہ سہولت نہیں — اطلاعات ایپ میں ملتی رہیں گی۔'
                    : !app.pushActive
                        ? 'اس فون پر Cropsify کی اطلاعات بند ہیں — فون کی سیٹنگز میں اجازت دیں۔'
                        : null,
          ),
        'email' => (
            desc: 'شام 7 بجے روزانہ خلاصہ، صرف جس دن کوئی خبر ہو',
            note: loaded && _channels['email'] != true ? 'سرور پر ای میل کی سہولت نہیں۔' : null,
          ),
        'sms' => (
            desc: 'اہم اطلاعات ٹیکسٹ پیغام سے — موسم، فصل کی بیماری، رکا ہوا کام',
            note: !loaded
                ? null
                : _channels['phone'] != true
                    ? 'ٹیکسٹ پانے کے لیے پروفائل میں موبائل نمبر (03XXXXXXXXX) لکھیں۔'
                    : _channels['sms'] != true
                        ? 'اس کے لیے ایس ایم ایس سروس چاہیے جو ابھی شروع نہیں۔ آپ کی پسند محفوظ ہے۔'
                        : null,
          ),
        _ => (
            desc: 'رات 10 سے صبح 6 تک خاموش',
            note: 'ضروری اطلاعات (موسم، فصل کی بیماری، رکا ہوا کام) پھر بھی آئیں گی۔',
          ),
      };
    }
    return switch (key) {
      'push' => (
          desc: 'Alerts on this phone',
          note: !loaded
              ? null
              : _channels['push'] != true
                  ? 'Not set up yet — alerts stay in the app.'
                  : !app.pushActive
                      ? 'Turned off in phone settings.'
                      : null,
        ),
      'email' => (
          desc: 'Daily summary at 7 PM',
          note: loaded && _channels['email'] != true ? 'Email is not set up yet.' : null,
        ),
      'sms' => (
          desc: 'Urgent alerts by text',
          note: !loaded
              ? null
              : _channels['phone'] != true
                  ? 'Add your mobile number in Edit profile.'
                  : _channels['sms'] != true
                      ? 'SMS not available yet. Choice saved.'
                      : null,
        ),
      _ => (
          desc: 'Mute 10 PM – 6 AM',
          note: 'Urgent alerts still come through.',
        ),
    };
  }

  /// The icon for each notification switch, dark green on a leaf-green square.
  static const _notifIcons = {
    'push': Icons.notifications_active_outlined,
    'email': Icons.mail_outline,
    'sms': Icons.sms_outlined,
    'quiet': Icons.bedtime_outlined,
  };

  /// Styles that stay in Urdu's own font for the worker app.
  TextStyle _title() => _ur ? AppText.urdu(size: 15, height: 1.7) : MText.body(weight: FontWeight.w600);
  TextStyle _small({Color color = MColors.muted}) =>
      _ur ? AppText.urdu(size: 12.5, color: color, height: 1.9) : MText.secondary(color: color);

  @override
  Widget build(BuildContext context) {
    final ur = context.watch<AppState>().workerUrdu;
    return MPage(
      title: settingsRowLabel(widget.title, ur),
      children: switch (widget.title) {
        'Notifications' => _notifications(),
        'Offline & sync' => _sync(),
        'Security & devices' => _security(),
        'Billing & plan' => _billing(),
        _ => _help(),
      },
    );
  }

  // ---- Notifications ----

  List<Widget> _notifications() {
    final app = context.watch<AppState>();
    return [
      for (final t in _notifPrefs)
              _SettingRow(
                icon: _notifIcons[t.key] ?? Icons.notifications_none,
                on: toggles[t.key] ?? false,
                onTap: () => _toggle(t.key),
                title: Text(_ur ? _notifLabelsUr[t.key]! : t.label, style: _title()),
                desc: Text(_describe(t.key, app).desc, style: _small()),
                note: _describe(t.key, app).note == null
                    ? null
                    : Text(_describe(t.key, app).note!, style: _small(color: MColors.amber)),
              ),
    ];
  }

  // ---- Offline & sync ----

  /// The real state: online or not, when the data last came from the server,
  /// and every piece of field work still waiting on the phone — with the
  /// server's reason when it refused one, and Retry / Discard.
  List<Widget> _sync() {
    final app = context.watch<AppState>();
    final items = app.outbox.items;
    final last = app.lastSyncedAt;
    final status = app.isOffline
        ? l.menuOffline
        : app.syncing
            ? l.settingsSyncing
            : items.isEmpty
                ? l.menuUpToDate
                : l.settingsWaiting(items.length);
    final bad = app.isOffline || items.any((i) => i.failed);

    return [
      MCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              MIconBadge(app.isOffline ? Icons.cloud_off_outlined : Icons.cloud_done_outlined,
                  tone: bad ? MTone.clay : MTone.leaf),
              const SizedBox(width: 12),
              Flexible(child: MPill(l.settingsStatus(status), tone: bad ? MTone.clay : MTone.leaf)),
            ]),
            const SizedBox(height: 12),
            Text(last == null ? l.settingsNotSyncedYet : l.settingsLastSynced(_when(last)),
                style: _ur ? AppText.urdu(size: 20, height: 1.9) : MText.cardTitle().copyWith(fontSize: 19)),
            const SizedBox(height: 6),
            Text(
              _ur
                  ? (app.isOffline
                      ? 'سگنل نہیں۔ آپ وہی دیکھ رہے ہیں جو آخری بار ملا تھا۔ حاضری، کام کے نشان، '
                          'تصویری ثبوت اور پیغامات اس فون میں محفوظ ہیں اور سگنل آتے ہی خود بھیج دیے جائیں گے۔'
                      : 'ایپ کھلتے ہی معلومات تازہ ہو جاتی ہیں۔ سگنل کے بغیر کیا گیا کام سگنل آتے ہی خود بھیج دیا جاتا ہے۔')
                  : app.isOffline
                      ? 'No connection. You are seeing your farm as it was at the last sync. '
                          'Check-ins, job ticks, proof photos, expenses and messages are saved on '
                          'this phone and sent automatically when the signal returns.'
                      : 'Your data refreshes whenever the app opens. Work saved while offline is '
                          'sent automatically as soon as there is a connection.',
              style: _small(),
            ),
          ],
        ),
      ),
      if (items.isNotEmpty)
        MMenuGroup(
          title: l.settingsWaitingOnPhone(items.length),
          rows: [
            for (final item in items)
              MCard(
                radius: MShape.tile,
                padding: const EdgeInsets.all(12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    MIconBadge(item.failed ? Icons.error_outline : Icons.schedule,
                        tone: item.failed ? MTone.clay : MTone.leaf, size: 40),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(_ur ? item.labelUr : item.label, style: _title()),
                          Text(
                            item.failed
                                ? l.settingsNotAccepted(item.lastError ?? l.settingsRefusedByServer)
                                : l.settingsSavedWillSend(_when(item.createdAt)),
                            style: _small(color: item.failed ? MColors.clay : MColors.muted),
                          ),
                          Wrap(spacing: 4, children: [
                            if (item.failed)
                              TextButton(onPressed: () => app.retryQueued(item.id), child: Text(l.settingsRetry)),
                            TextButton(
                              style: TextButton.styleFrom(foregroundColor: MColors.clay),
                              onPressed: () => _confirmDiscard(app, item.id, _ur ? item.labelUr : item.label),
                              child: Text(l.settingsDiscard),
                            ),
                          ]),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      MPrimaryButton(
        label: app.syncing ? l.settingsSyncing : l.settingsSyncNow,
        icon: Icons.sync,
        loading: app.syncing,
        // Sends what is waiting, then reloads everything for this role.
        onTap: app.syncing
            ? null
            : () async {
                if (!app.isAuthenticated) {
                  showToast(context, l.settingsSignInToLoad);
                  return;
                }
                final result = await app.syncNow();
                if (!mounted) return;
                showToast(
                    context,
                    result == null
                        ? l.settingsAlreadySyncing
                        : result.offline || app.isOffline
                            ? l.settingsStillOfflineEverythingStays
                            : result.sent > 0
                                ? l.settingsSentItems(result.sent)
                                : l.settingsUpToDateReloaded);
              },
      ),
    ];
  }

  Future<void> _confirmDiscard(AppState app, String id, String label) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(l.settingsDiscardThis, style: _ur ? AppText.urdu(size: 18, height: 1.8) : MText.cardTitle()),
        content: Text(l.settingsDiscardWarning(label),
            style: _ur ? AppText.urdu(size: 14, color: MColors.body, height: 1.9) : MText.body(color: MColors.body)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(l.settingsKeep)),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: MColors.clay),
            onPressed: () => Navigator.pop(context, true),
            child: Text(l.settingsDiscard),
          ),
        ],
      ),
    );
    if (ok == true) await app.discardQueued(id);
  }

  /// "today, 9:41 AM", "yesterday, 6:05 PM", "12/10, 7:30 AM".
  String _when(DateTime at) {
    final t = at.toLocal();
    final now = DateTime.now();
    final hh = t.hour % 12 == 0 ? 12 : t.hour % 12;
    final clock = '$hh:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(t.year, t.month, t.day);
    if (day == today) return l.settingsTodayClock(clock);
    if (day == today.subtract(const Duration(days: 1))) return l.settingsYesterdayClock(clock);
    return '${t.day}/${t.month}, $clock';
  }

  // ---- Security & devices ----

  List<DeviceSession>? _sessions;
  String? _sessionsError;
  bool _sessionsLoading = false;

  /// The phone last tapped in the list, kept highlighted.
  String? _selectedSession;

  Future<void> _loadSessions() async {
    setState(() {
      _sessionsLoading = true;
      _sessionsError = null;
    });
    try {
      final list = await context.read<AppState>().deviceSessions();
      if (mounted) setState(() => _sessions = list);
    } on AppException catch (e) {
      if (mounted) {
        setState(() => _sessionsError = e.isNetwork ? l.settingsConnectInternetSeeDevices : e.message);
      }
    } finally {
      if (mounted) setState(() => _sessionsLoading = false);
    }
  }

  /// Like Instagram's "Login activity": every phone logged in to this account,
  /// where it is, when it logged in; log any of them out, or all but this one.
  List<Widget> _security() {
    final sessions = _sessions;
    final others = sessions?.where((s) => !s.current).toList() ?? const <DeviceSession>[];

    return [
      if (_sessionsError != null)
        MBanner(_sessionsError!, kind: MBannerKind.error, actionLabel: l.settingsTryAgain, onAction: _loadSessions)
      else if (sessions == null)
        const Padding(
          padding: EdgeInsets.all(30),
          child: Center(
            child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: MColors.forest)),
          ),
        )
      else ...[
        MMenuGroup(title: l.settingsWhereLoggedIn, rows: [for (final s in sessions) _sessionRow(s)]),
        if (others.isNotEmpty) ...[
          MSecondaryButton(
            label: _ur
                ? 'باقی ${others.length} فون سائن آؤٹ کریں'
                : others.length == 1
                    ? 'Log out the other device'
                    : 'Log out all ${others.length} other devices',
            icon: Icons.devices_other_outlined,
            color: MColors.clay,
            onTap: () => _logoutOthers(others.length),
          ),
          Text(l.settingsPhoneStaysLoggedOthers, style: _small()),
        ] else
          MBanner(l.settingsOnlyPhoneLoggedAccount, kind: MBannerKind.success, icon: Icons.verified_user_outlined),
      ],
      MPrimaryButton(
        label: l.settingsLogOutDevice,
        icon: Icons.logout,
        color: MColors.clay,
        onTap: () => showLogoutSheet(context),
      ),
      if (_sessionsLoading && sessions != null)
        const Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 1.8))),
    ];
  }

  Widget _sessionRow(DeviceSession s) {
    final selected = _selectedSession == s.id;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: selected ? MColors.leafWash : MColors.card,
        borderRadius: MShape.r(MShape.tile),
        border: Border.all(color: selected ? const Color(0xFFB9D6C0) : MColors.cardBorder),
        boxShadow: MShape.shadow,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: MShape.r(MShape.tile),
          highlightColor: MColors.leafWash,
          onTap: s.current
              ? null
              : () {
                  setState(() => _selectedSession = s.id);
                  _sessionSheet(s);
                },
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                MIconBadge(s.isIphone ? Icons.phone_iphone : Icons.phone_android,
                    tone: s.current || selected ? const MTone(MColors.forest, Colors.white) : MTone.leaf, size: 40),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Flexible(child: Text(s.model, style: MText.body(weight: FontWeight.w600))),
                        if (s.current) ...[
                          const SizedBox(width: 6),
                          Flexible(child: MPill(l.settingsThisDevice, tone: MTone.leaf)),
                        ],
                      ]),
                      Text(
                        [s.location ?? l.settingsLocationUnknown, if (!s.current) _lastActive(s.lastActiveAt)]
                            .join(' · '),
                        style: _small(color: MColors.body),
                      ),
                      Text(
                        [
                          if (s.startedAt != null) l.settingsLoggedInAt(_loginTime(s.startedAt!)),
                          if (s.system.isNotEmpty) s.system,
                        ].join(' · '),
                        style: MText.pill(color: MColors.muted, weight: FontWeight.w400),
                      ),
                    ],
                  ),
                ),
                if (!s.current) const Icon(Icons.more_vert, size: 20, color: MColors.forest),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Tap another phone: its details and "Log out".
  Future<void> _sessionSheet(DeviceSession s) async {
    final logout = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                MIconBadge(s.isIphone ? Icons.phone_iphone : Icons.phone_android),
                const SizedBox(width: 12),
                Expanded(child: Text(s.model, style: MText.cardTitle())),
              ]),
              const SizedBox(height: 12),
              for (final line in [
                s.location ?? l.settingsLocationUnknown,
                if (s.startedAt != null) l.settingsLoggedInAt(_loginTime(s.startedAt!)),
                l.settingsLastActive(_lastActive(s.lastActiveAt)),
                if (s.system.isNotEmpty) s.system,
              ])
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(line, style: MText.body(color: MColors.body).copyWith(fontSize: 14)),
                ),
              const SizedBox(height: 8),
              Text(l.settingsNotLogOutChange, style: _small()),
              const SizedBox(height: 16),
              MPrimaryButton(
                label: l.settingsLogOut,
                icon: Icons.logout,
                color: MColors.clay,
                onTap: () => Navigator.pop(ctx, true),
              ),
            ],
          ),
        ),
      ),
    );
    if (mounted) setState(() => _selectedSession = null);
    if (logout != true || !mounted) return;
    try {
      await context.read<AppState>().logoutDevice(s.id);
      if (!mounted) return;
      showToast(context, l.settingsDeviceLoggedOut(s.model));
      await _loadSessions();
    } on AppException catch (e) {
      if (mounted) showToast(context, e.isNetwork ? l.settingsNoConnectionTryAgain : e.message);
    }
  }

  Future<void> _logoutOthers(int count) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
            _ur
                ? 'باقی $count فون سائن آؤٹ کریں؟'
                : count == 1
                    ? 'Log out the other device?'
                    : 'Log out $count other devices?',
            style: _ur ? AppText.urdu(size: 18, height: 1.8) : MText.cardTitle()),
        content: Text(l.settingsEveryDeviceExceptPhone,
            style: _ur ? AppText.urdu(size: 14, color: MColors.body, height: 1.9) : MText.body(color: MColors.body)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l.settingsCancel)),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: MColors.clay),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l.settingsLogOut),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      final n = await context.read<AppState>().logoutOtherDevices();
      if (!mounted) return;
      showToast(
          context,
          _ur
              ? (n == 0 ? 'کوئی اور فون سائن ان نہیں تھا' : '$n فون سائن آؤٹ ہو گئے')
              : (n == 0 ? 'No other devices were logged in' : 'Logged out $n device${n == 1 ? '' : 's'}'));
      await _loadSessions();
    } on AppException catch (e) {
      if (mounted) showToast(context, e.isNetwork ? l.settingsNoConnectionTryAgain : e.message);
    }
  }

  /// "12 Oct, 8:04 AM" (with the year when it is not this year).
  static String _loginTime(DateTime at) {
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final l = at.toLocal();
    final hh = l.hour % 12 == 0 ? 12 : l.hour % 12;
    final clock = '$hh:${l.minute.toString().padLeft(2, '0')} ${l.hour < 12 ? 'AM' : 'PM'}';
    final year = l.year == DateTime.now().year ? '' : ' ${l.year}';
    return '${l.day} ${months[l.month - 1]}$year, $clock';
  }

  /// "Active now", "5 min ago", "3 h ago", "2 days ago".
  String _lastActive(DateTime? at) {
    if (at == null) return l.settingsActivityUnknown;
    final d = DateTime.now().difference(at);
    if (d.inMinutes < 5) return l.settingsActiveNow;
    if (d.inMinutes < 60) return l.settingsMinutesAgo(d.inMinutes);
    if (d.inHours < 24) return l.settingsHoursAgo(d.inHours);
    return d.inDays == 1 ? l.settingsYesterday : l.settingsDaysAgo(d.inDays);
  }

  // ---- Billing & plan ----

  Billing? _billingData;
  String? _billingError;
  bool _billingBusy = false;

  Future<void> _loadBilling() async {
    setState(() => _billingError = null);
    try {
      final b = await context.read<AppState>().billing();
      if (mounted) setState(() => _billingData = b);
    } on AppException catch (e) {
      if (mounted) {
        setState(() => _billingError = e.isNetwork ? 'Connect to the internet to see your plan.' : e.message);
      }
    }
  }

  /// Set when Safepay's checkout was opened, so coming back to the app asks
  /// the server how it went.
  bool _checkoutOpened = false;

  /// Upgrade or Renew: the server opens a Safepay checkout, and its page opens
  /// in the browser. The outcome is asked of the server when the app comes back.
  Future<void> _pay(Billing b) async {
    setState(() => _billingBusy = true);
    final app = context.read<AppState>();
    try {
      final c = await app.startCheckout();
      if (!mounted) return;
      setState(() => _billingData = c.billing);
      bool opened;
      try {
        opened = await launchUrl(Uri.parse(c.checkoutUrl), mode: LaunchMode.externalApplication);
      } catch (_) {
        opened = false;
      }
      if (!mounted) return;
      if (opened) {
        _checkoutOpened = true;
      } else {
        showToast(context, 'Could not open the Safepay page — no browser found');
      }
    } on AppException catch (e) {
      if (mounted) showToast(context, e.isNetwork ? l.settingsNoConnectionTryAgain : e.message);
    } finally {
      if (mounted) setState(() => _billingBusy = false);
    }
  }

  /// A payment still pending: ask the server, which asks Safepay.
  Future<void> _checkPayment() async {
    setState(() => _billingBusy = true);
    final app = context.read<AppState>();
    try {
      final r = await app.checkPayment();
      if (!mounted) return;
      setState(() => _billingData = r.billing);
      showToast(
          context,
          r.isPaid
              ? 'Payment received — you’re on Cropsify Pro'
              : r.isFailed
                  ? (r.message ?? 'The payment did not go through')
                  : r.status == null
                      ? 'Plan updated'
                      : 'Not paid yet — finish the payment on the Safepay page');
    } on AppException catch (e) {
      if (mounted) showToast(context, e.isNetwork ? l.settingsNoConnectionTryAgain : e.message);
    } finally {
      if (mounted) setState(() => _billingBusy = false);
    }
  }

  static String _date(DateTime? d) {
    if (d == null) return 'the end of this period';
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${d.day} ${months[d.month - 1]} ${d.year}';
  }

  /// 4500 → "PKR 4,500".
  static String _pkr(int n) {
    final s = n.toString();
    final buf = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
      buf.write(s[i]);
    }
    return 'PKR $buf';
  }

  /// The plan as Safepay and the server say it is: name, how long paid Pro
  /// runs, what is used against the limits, the account that paid, and the one
  /// action that fits — upgrade or renew.
  List<Widget> _billing() {
    final b = _billingData;
    if (_billingError != null && b == null) {
      return [MBanner(_billingError!, kind: MBannerKind.error, actionLabel: 'Try again', onAction: _loadBilling)];
    }
    if (b == null) {
      return const [
        Padding(
          padding: EdgeInsets.all(30),
          child: Center(
            child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: MColors.forest)),
          ),
        ),
      ];
    }

    final String planLine;
    if (b.isPaid) {
      planLine = '${_pkr(b.proPricePkr)} / month · paid until ${_date(b.paidUntil)}';
    } else if (b.isPro) {
      planLine = b.source == 'admin' ? 'Given by the Cropsify team — no payment needed' : 'Included';
    } else {
      planLine = 'Free · upgrade any time';
    }

    return [
      MCard(
        color: MColors.hero,
        child: Row(children: [
          const MIconBadge(Icons.workspace_premium_outlined, tone: MTone(Color(0x24FFFFFF), Colors.white)),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Current plan', style: MText.secondary(color: MColors.heroText)),
              Text(b.planName, style: MText.figure(size: 26, color: Colors.white).copyWith(height: 1.3)),
              Text(planLine, style: MText.pill(color: MColors.heroText, weight: FontWeight.w400)),
            ]),
          ),
        ]),
      ),
      if (b.hasPendingPayment)
        const MBanner('A Safepay payment has not been confirmed yet. If you finished it, tap Check payment.',
            kind: MBannerKind.warning),
      if (b.endsSoon && !b.hasPendingPayment)
        MBanner(
            'Pro ends on ${_date(b.paidUntil)} and does not renew by itself. Once it ends you can pay for the next '
            'month here.',
            kind: MBannerKind.warning),
      MCard(
        child: Column(children: [
          _usageRow('Parcels', Icons.landscape_outlined, b.parcelsUsed, b.limits.parcels),
          _usageRow('Managers', Icons.person_outline, b.managersUsed, b.limits.managers),
          _featureRow('Satellite crop monitoring', Icons.satellite_alt_outlined, b.limits.satellite),
          if (b.isPaid) _plainRow('Payment method', Icons.credit_card_outlined, 'Safepay'),
        ]),
      ),
      if (b.hasPendingPayment)
        MSecondaryButton(label: 'Check payment', icon: Icons.refresh, onTap: _billingBusy ? null : _checkPayment),
      if (!b.isPro) ..._upgradeBlock(b),
      // A paid month is never bought on top of another: the next one is paid
      // once this one ends, through the Upgrade block above.
      if (b.isPaid)
        Text(
          'Paid through Safepay. Pro is active until ${_date(b.paidUntil)} — you can pay for the next month once it ends.',
          style: MText.pill(color: MColors.muted, weight: FontWeight.w400),
        ),
    ];
  }

  List<Widget> _upgradeBlock(Billing b) => [
        MCard(
          highlight: const Color(0xFFCFE0D2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const MPill('Cropsify Pro', tone: MTone.leaf, icon: Icons.workspace_premium_outlined),
              const SizedBox(height: 8),
              Text('${_pkr(b.proPricePkr)} / month', style: MText.figure(size: 24)),
              const SizedBox(height: 10),
              for (final line in [
                'Up to ${b.proLimits.parcels ?? 'unlimited'} parcels (Free: ${b.freeLimits.parcels})',
                'Unlimited managers (Free: ${b.freeLimits.managers})',
                'Satellite crop-health monitoring with automatic alerts',
                'Paid a month at a time — nothing renews by itself, and your parcels and managers are always kept',
              ])
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(top: 2),
                        child: Icon(Icons.check_circle, size: 16, color: MColors.forest),
                      ),
                      const SizedBox(width: 8),
                      Expanded(child: Text(line, style: MText.secondary(color: MColors.body))),
                    ],
                  ),
                ),
            ],
          ),
        ),
        MPrimaryButton(
          label: 'Upgrade to Pro',
          icon: Icons.arrow_upward,
          loading: _billingBusy,
          onTap: _billingBusy || !b.canPay ? null : () => _pay(b),
        ),
        Text(
          b.paymentsEnabled
              ? 'Opens Safepay’s secure payment page. Cropsify never sees your card details.'
              : 'Payments are not set up on the server yet.',
          style: MText.pill(color: MColors.muted, weight: FontWeight.w400),
        ),
      ];

  /// "Parcels   2 of 2" with a bar; "3 · unlimited" on Pro.
  Widget _usageRow(String label, IconData icon, int used, int? max) {
    final full = max != null && used >= max;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          MIconBadge(icon, size: 40),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Expanded(child: Text(label, style: MText.body(weight: FontWeight.w600))),
                  Text(max == null ? '$used · unlimited' : '$used of $max',
                      style: MText.secondary(
                          color: full ? MColors.clay : MColors.muted, weight: full ? FontWeight.w600 : FontWeight.w400)),
                ]),
                if (max != null) ...[
                  const SizedBox(height: 6),
                  MProgressBar(max == 0 ? 1 : used / max, budget: true),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _featureRow(String label, IconData icon, bool included) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            MIconBadge(icon, size: 40),
            const SizedBox(width: 12),
            Expanded(child: Text(label, style: MText.body(weight: FontWeight.w600))),
            MPill(included ? 'Included' : 'Pro only', tone: included ? MTone.leaf : MTone.neutral),
          ],
        ),
      );

  Widget _plainRow(String label, IconData icon, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            MIconBadge(icon, size: 40),
            const SizedBox(width: 12),
            Expanded(child: Text(label, style: MText.body(weight: FontWeight.w600))),
            Text(value, style: MText.secondary()),
          ],
        ),
      );

  // ---- Help & support ----

  /// Search and FAQs first, then a request to the team, a call or an email.
  List<Widget> _help() => const [HelpCenter()];
}

/// One notification switch: a dark green icon, its name, what it does and any
/// note, with a green switch. The whole row toggles, and highlights green while
/// pressed.
class _SettingRow extends StatelessWidget {
  final IconData icon;
  final bool on;
  final VoidCallback onTap;
  final Widget title;
  final Widget desc;
  final Widget? note;

  const _SettingRow({
    required this.icon,
    required this.on,
    required this.onTap,
    required this.title,
    required this.desc,
    this.note,
  });

  /// Its own raised card. Turning it on or off changes only the switch; the
  /// icon and the card stay as they are. The row highlights while pressed.
  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: MColors.card,
        borderRadius: MShape.r(MShape.tile),
        border: Border.all(color: MColors.cardBorder),
        boxShadow: MShape.shadow,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: MShape.r(MShape.tile),
          highlightColor: MColors.leafWash,
          splashColor: MColors.forest.withOpacity(.12),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                MIconBadge(icon, size: 40),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      title,
                      desc,
                      if (note != null) ...[const SizedBox(height: 2), note!],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Switch(
                  value: on,
                  onChanged: (_) => onTap(),
                  thumbColor: WidgetStateProperty.all(Colors.white),
                  activeTrackColor: MColors.forest,
                  inactiveTrackColor: MColors.line,
                  trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
