import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../data/api/app_exception.dart';
import '../data/models/billing.dart';
import '../data/models/device_session.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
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
  String _t(String en, String ur) => _ur ? ur : en;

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
      if (mounted) showToast(context, _t('Could not load your saved preferences', 'محفوظ ترتیبات نہیں مل سکیں'));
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
      showToast(context, _t('Could not save — check your connection', 'محفوظ نہیں ہوا — سگنل دیکھیں'));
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
    final email = app.user?.email;
    final phone = app.user?.phone;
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
          desc: 'Alerts on this phone, even when Cropsify is closed',
          note: !loaded
              ? null
              : _channels['push'] != true
                  ? 'Push is not set up on the server yet — alerts still appear in the app.'
                  : !app.pushActive
                      ? 'Notifications are off for Cropsify on this phone — allow them in Android settings.'
                      : null,
        ),
      'email' => (
          desc: 'Daily summary at 7 PM${email == null ? '' : ' to $email'} — only on days with news',
          note: loaded && _channels['email'] != true ? 'Email is not set up on the server.' : null,
        ),
      'sms' => (
          desc: 'Critical alerts by text${phone == null || phone.isEmpty ? '' : ' to $phone'}'
              ' — weather, crop disease, overdue work, budget',
          note: !loaded
              ? null
              : _channels['phone'] != true
                  ? 'Add a mobile number (03XXXXXXXXX) to your profile to receive texts.'
                  : _channels['sms'] != true
                      ? 'Needs a paid SMS gateway — not enabled in this version. Your choice is saved.'
                      : null,
        ),
      _ => (
          desc: 'Mute 10 PM – 6 AM',
          note: 'Urgent alerts (weather, crop disease, overdue work) still come through.',
        ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final ur = context.watch<AppState>().workerUrdu;
    return Directionality(
      textDirection: ur ? TextDirection.rtl : TextDirection.ltr,
      child: Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            SubScreenHeader(title: settingsRowLabel(widget.title, ur)),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                children: switch (widget.title) {
                  'Notifications' => _notifications(),
                  'Offline & sync' => _sync(),
                  'Security & devices' => _security(),
                  'Billing & plan' => _billing(),
                  _ => _help(),
                },
              ),
            ),
          ],
        ),
      ),
    ),
    );
  }

  // ---- Notifications ----

  List<Widget> _notifications() {
    final app = context.watch<AppState>();
    return [
      for (final t in _notifPrefs)
        Container(
          padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 2),
          decoration: BoxDecoration(
            border: Border(
              top: t == _notifPrefs.first ? const BorderSide(color: AppColors.ink) : BorderSide.none,
              bottom: const BorderSide(color: AppColors.line),
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_ur ? _notifLabelsUr[t.key]! : t.label,
                        style: _ur ? AppText.urdu(size: 15, height: 1.7) : AppText.sans(size: 13.5, weight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Text(_describe(t.key, app).desc,
                        style: AppText.sans(
                            size: 11.5, color: AppColors.muted, weight: FontWeight.w400, height: 1.45)),
                    if (_describe(t.key, app).note != null) ...[
                      const SizedBox(height: 5),
                      Text(_describe(t.key, app).note!,
                          style: AppText.sans(
                              size: 11, color: AppColors.amber, weight: FontWeight.w500, height: 1.45)),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 14),
              _PillToggle(
                on: toggles[t.key] ?? false,
                onTap: () => _toggle(t.key),
              ),
            ],
          ),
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
        ? _t('Offline', 'آف لائن')
        : app.syncing
            ? _t('Syncing…', 'بھیج رہے ہیں…')
            : items.isEmpty
                ? _t('Up to date', 'سب بھیج دیا گیا')
                : _t('${items.length} waiting', '${items.length} بھیجنے باقی');
    final statusColor = app.isOffline || items.any((i) => i.failed) ? AppColors.clay : AppColors.moss;

    return [
      Container(
        padding: const EdgeInsets.symmetric(vertical: 18),
        decoration: const BoxDecoration(
          border: Border(
            top: BorderSide(color: AppColors.ink),
            bottom: BorderSide(color: AppColors.line),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Kicker(_t('Status — $status', 'حالت — $status'), color: statusColor, size: 8.5, track: .18),
            const SizedBox(height: 8),
            Text(
                last == null
                    ? _t('Not synced yet', 'ابھی تک ہم آہنگ نہیں ہوا')
                    : _t('Last synced ${_when(last)}', 'آخری بار ${_when(last)}'),
                style: _ur ? AppText.urdu(size: 20, height: 1.9) : AppText.serif(size: 22)),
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
              style: AppText.sans(size: 12, color: AppColors.muted, weight: FontWeight.w400, height: 1.55),
            ),
          ],
        ),
      ),
      if (items.isNotEmpty) ...[
        const SizedBox(height: 18),
        Kicker(_t('Waiting on this phone · ${items.length}', 'اس فون میں باقی · ${items.length}'), size: 9, track: .2),
        const SizedBox(height: 4),
        for (final item in items)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 12),
            decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(item.failed ? Icons.error_outline : Icons.schedule,
                      size: 16, color: item.failed ? AppColors.clay : AppColors.brass),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_ur ? item.labelUr : item.label,
                          style: _ur ? AppText.urdu(size: 14, height: 1.7) : AppText.sans(size: 13, weight: FontWeight.w600)),
                      const SizedBox(height: 2),
                      Text(
                        item.failed
                            ? _t('Not accepted: ${item.lastError ?? 'refused by the server'}',
                                'قبول نہیں ہوا: ${item.lastError ?? 'سرور نے انکار کیا'}')
                            : _t('Saved ${_when(item.createdAt)} · will send automatically',
                                '${_when(item.createdAt)} محفوظ ہوا · خود بھیج دیا جائے گا'),
                        style: AppText.sans(
                            size: 11.5,
                            color: item.failed ? AppColors.clay : AppColors.muted,
                            weight: FontWeight.w400,
                            height: 1.45),
                      ),
                    ],
                  ),
                ),
                if (item.failed)
                  TextButton(onPressed: () => app.retryQueued(item.id), child: Text(_t('Retry', 'دوبارہ'))),
                TextButton(
                  onPressed: () => _confirmDiscard(app, item.id, _ur ? item.labelUr : item.label),
                  child: Text(_t('Discard', 'ہٹا دیں')),
                ),
              ],
            ),
          ),
      ],
      const SizedBox(height: 18),
      PrimaryButton(
        label: app.syncing ? _t('Syncing…', 'بھیج رہے ہیں…') : _t('Sync now', 'ابھی بھیجیں'),
        height: 54,
        track: .22,
        // Sends what is waiting, then reloads everything for this role.
        onTap: app.syncing
            ? null
            : () async {
                if (!app.isAuthenticated) {
                  showToast(context, _t('Sign in to load your farm’s data', 'معلومات کے لیے سائن ان کریں'));
                  return;
                }
                final result = await app.syncNow();
                if (!mounted) return;
                showToast(
                    context,
                    result == null
                        ? _t('Already syncing', 'پہلے سے بھیج رہے ہیں')
                        : result.offline || app.isOffline
                            ? _t('Still offline — everything stays saved on the phone',
                                'ابھی بھی سگنل نہیں — سب کچھ فون میں محفوظ ہے')
                            : result.sent > 0
                                ? _t('Sent ${result.sent} saved item${result.sent == 1 ? '' : 's'} and reloaded',
                                    '${result.sent} محفوظ چیزیں بھیج دی گئیں')
                                : _t('Up to date — reloaded from the server', 'سب تازہ ہے'));
              },
      ),
    ];
  }

  Future<void> _confirmDiscard(AppState app, String id, String label) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: AppColors.paper,
        title: Text(_t('Discard this?', 'اسے ہٹا دیں؟'),
            style: _ur ? AppText.urdu(size: 18, height: 1.8) : AppText.serif(size: 20)),
        content: Text(_t('“$label” will not be sent and cannot be recovered.', '“$label” نہیں بھیجا جائے گا اور واپس نہیں آئے گا۔'),
            style: _ur
                ? AppText.urdu(size: 14, color: AppColors.body, height: 1.9)
                : AppText.sans(size: 13, color: AppColors.body, weight: FontWeight.w400)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(_t('Keep', 'رہنے دیں'))),
          TextButton(onPressed: () => Navigator.pop(context, true), child: Text(_t('Discard', 'ہٹا دیں'))),
        ],
      ),
    );
    if (ok == true) await app.discardQueued(id);
  }

  /// "today, 9:41 AM", "yesterday, 6:05 PM", "12/10, 7:30 AM".
  String _when(DateTime at) {
    final l = at.toLocal();
    final now = DateTime.now();
    final hh = l.hour % 12 == 0 ? 12 : l.hour % 12;
    final clock = '$hh:${l.minute.toString().padLeft(2, '0')} ${l.hour < 12 ? 'AM' : 'PM'}';
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(l.year, l.month, l.day);
    if (day == today) return _t('today, $clock', 'آج، $clock');
    if (day == today.subtract(const Duration(days: 1))) return _t('yesterday, $clock', 'کل، $clock');
    return '${l.day}/${l.month}, $clock';
  }

  // ---- Security & devices ----

  List<DeviceSession>? _sessions;
  String? _sessionsError;
  bool _sessionsLoading = false;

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
        setState(() => _sessionsError = e.isNetwork
            ? _t('Connect to the internet to see the devices logged in to your account.',
                'اپنے اکاؤنٹ والے فون دیکھنے کے لیے انٹرنیٹ سے جڑیں۔')
            : e.message);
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
      Kicker(_t('Where you’re logged in', 'آپ کہاں سائن ان ہیں'), size: 9, track: .2),
      const SizedBox(height: 6),
      if (_sessionsError != null) ...[
        Container(
          padding: const EdgeInsets.all(16),
          margin: const EdgeInsets.only(top: 8),
          decoration: BoxDecoration(border: Border.all(color: AppColors.line)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_sessionsError!,
                  style: AppText.sans(size: 12.5, color: AppColors.body, weight: FontWeight.w400, height: 1.5)),
              const SizedBox(height: 8),
              TextButton(onPressed: _loadSessions, child: Text(_t('Try again', 'دوبارہ کوشش کریں'))),
            ],
          ),
        ),
      ] else if (sessions == null) ...[
        const Padding(
          padding: EdgeInsets.all(30),
          child: Center(
            child: SizedBox(
                width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.forest)),
          ),
        ),
      ] else ...[
        for (final s in sessions) _sessionRow(s),
        const SizedBox(height: 22),
        if (others.isNotEmpty) ...[
          OutlineActionButton(
            label: _ur
                ? 'باقی ${others.length} فون سائن آؤٹ کریں'
                : others.length == 1
                    ? 'Log out the other device'
                    : 'Log out all ${others.length} other devices',
            height: 54,
            color: AppColors.clay,
            borderColor: const Color(0xFFE4CFC8),
            onTap: () => _logoutOthers(others.length),
          ),
          const SizedBox(height: 6),
          Text(
              _t('This phone stays logged in. The others are sent to their login screen straight away.',
                  'یہ فون سائن ان رہے گا۔ باقی فون فوراً سائن آؤٹ ہو جائیں گے۔'),
              style: _ur
                  ? AppText.urdu(size: 12, color: AppColors.muted, height: 1.9)
                  : AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400, height: 1.5)),
          const SizedBox(height: 18),
        ] else
          Padding(
            padding: const EdgeInsets.only(bottom: 18),
            child: Text(_t('Only this phone is logged in to your account.', 'آپ کا اکاؤنٹ صرف اسی فون پر کھلا ہے۔'),
                style: _ur
                    ? AppText.urdu(size: 13, color: AppColors.muted, height: 1.9)
                    : AppText.sans(size: 12, color: AppColors.muted, weight: FontWeight.w400)),
          ),
      ],
      PrimaryButton(
        label: _t('Log out of this device', 'اس فون سے سائن آؤٹ'),
        height: 54,
        background: AppColors.clay,
        onTap: () => showLogoutSheet(context),
      ),
      if (_sessionsLoading && sessions != null)
        const Padding(
          padding: EdgeInsets.only(top: 14),
          child: Center(
            child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 1.6)),
          ),
        ),
    ];
  }

  Widget _sessionRow(DeviceSession s) {
    return InkWell(
      onTap: s.current ? null : () => _sessionSheet(s),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 2),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: AppColors.brass)),
              child: Icon(s.isIphone ? Icons.phone_iphone : Icons.phone_android,
                  size: 19, color: AppColors.forest),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(s.model, style: AppText.sans(size: 14, weight: FontWeight.w600)),
                  const SizedBox(height: 3),
                  Text(
                    [
                      s.location ?? _t('Location unknown', 'مقام معلوم نہیں'),
                      s.current ? _t('This device', 'یہ فون') : _lastActive(s.lastActiveAt),
                    ].join(' · '),
                    style: AppText.sans(
                        size: 12,
                        color: s.current ? AppColors.moss : AppColors.body,
                        weight: s.current ? FontWeight.w600 : FontWeight.w400),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      if (s.startedAt != null) _t('Logged in ${_loginTime(s.startedAt!)}', 'سائن ان ${_loginTime(s.startedAt!)}'),
                      if (s.system.isNotEmpty) s.system,
                    ].join(' · '),
                    style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400),
                  ),
                ],
              ),
            ),
            if (!s.current) const Icon(Icons.more_vert, size: 18, color: AppColors.faint),
          ],
        ),
      ),
    );
  }

  /// Tap another phone: its details and "Log out".
  Future<void> _sessionSheet(DeviceSession s) async {
    final logout = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: AppColors.paper,
      builder: (ctx) => Directionality(
        textDirection: _ur ? TextDirection.rtl : TextDirection.ltr,
        child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 20, 22, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(s.model, style: AppText.serif(size: 24)),
              const SizedBox(height: 10),
              for (final line in [
                s.location ?? _t('Location unknown', 'مقام معلوم نہیں'),
                if (s.startedAt != null) _t('Logged in ${_loginTime(s.startedAt!)}', 'سائن ان ${_loginTime(s.startedAt!)}'),
                _t('Last active ${_lastActive(s.lastActiveAt)}', 'آخری بار ${_lastActive(s.lastActiveAt)}'),
                if (s.system.isNotEmpty) s.system,
              ])
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(line,
                      style: AppText.sans(size: 13, color: AppColors.body, weight: FontWeight.w400)),
                ),
              const SizedBox(height: 10),
              Text(_t('Not you? Log it out and change your password.', 'یہ آپ نہیں؟ اسے سائن آؤٹ کریں اور پاس ورڈ بدلیں۔'),
                  style: _ur
                      ? AppText.urdu(size: 12, color: AppColors.muted, height: 1.9)
                      : AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400)),
              const SizedBox(height: 18),
              PrimaryButton(
                label: _t('Log out', 'سائن آؤٹ'),
                height: 52,
                background: AppColors.clay,
                onTap: () => Navigator.pop(ctx, true),
              ),
            ],
          ),
        ),
      ),
      ),
    );
    if (logout != true || !mounted) return;
    try {
      await context.read<AppState>().logoutDevice(s.id);
      if (!mounted) return;
      showToast(context, _t('${s.model} has been logged out', '${s.model} سائن آؤٹ ہو گیا'));
      await _loadSessions();
    } on AppException catch (e) {
      if (mounted) showToast(context, e.isNetwork ? _t('No connection — try again when online', 'سگنل نہیں — بعد میں کوشش کریں') : e.message);
    }
  }

  Future<void> _logoutOthers(int count) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.paper,
        title: Text(
            _ur
                ? 'باقی $count فون سائن آؤٹ کریں؟'
                : count == 1
                    ? 'Log out the other device?'
                    : 'Log out $count other devices?',
            style: _ur ? AppText.urdu(size: 18, height: 1.8) : AppText.serif(size: 20)),
        content: Text(_t('Every device except this phone will be logged out straight away.', 'اس فون کے سوا سب فون فوراً سائن آؤٹ ہو جائیں گے۔'),
            style: _ur
                ? AppText.urdu(size: 14, color: AppColors.body, height: 1.9)
                : AppText.sans(size: 13, color: AppColors.body, weight: FontWeight.w400)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(_t('Cancel', 'واپس'))),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(_t('Log out', 'سائن آؤٹ'))),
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
      if (mounted) showToast(context, e.isNetwork ? _t('No connection — try again when online', 'سگنل نہیں — بعد میں کوشش کریں') : e.message);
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
    if (at == null) return _t('activity unknown', 'معلوم نہیں');
    final d = DateTime.now().difference(at);
    if (d.inMinutes < 5) return _t('Active now', 'ابھی فعال');
    if (d.inMinutes < 60) return _t('${d.inMinutes} min ago', '${d.inMinutes} منٹ پہلے');
    if (d.inHours < 24) return _t('${d.inHours} h ago', '${d.inHours} گھنٹے پہلے');
    return d.inDays == 1 ? _t('yesterday', 'کل') : _t('${d.inDays} days ago', '${d.inDays} دن پہلے');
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
        setState(() => _billingError =
            e.isNetwork ? 'Connect to the internet to see your plan.' : e.message);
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
      if (mounted) showToast(context, e.isNetwork ? _t('No connection — try again when online', 'سگنل نہیں — بعد میں کوشش کریں') : e.message);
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
      if (mounted) showToast(context, e.isNetwork ? _t('No connection — try again when online', 'سگنل نہیں — بعد میں کوشش کریں') : e.message);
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
      return [
        Container(
          padding: const EdgeInsets.all(16),
          margin: const EdgeInsets.only(top: 8),
          decoration: BoxDecoration(border: Border.all(color: AppColors.line)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_billingError!,
                  style: AppText.sans(size: 12.5, color: AppColors.body, weight: FontWeight.w400, height: 1.5)),
              const SizedBox(height: 8),
              TextButton(onPressed: _loadBilling, child: const Text('Try again')),
            ],
          ),
        ),
      ];
    }
    if (b == null) {
      return const [
        Padding(
          padding: EdgeInsets.all(30),
          child: Center(
            child: SizedBox(
                width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.forest)),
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
      Container(
        padding: const EdgeInsets.symmetric(vertical: 18),
        decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: AppColors.ink), bottom: BorderSide(color: AppColors.line)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Kicker('Current plan', color: AppColors.brass, size: 8.5, track: .18),
            const SizedBox(height: 8),
            Text(b.planName, style: AppText.serif(size: 28)),
            const SizedBox(height: 6),
            Text(planLine,
                style: AppText.sans(size: 12, color: AppColors.muted, weight: FontWeight.w400, height: 1.55)),
          ],
        ),
      ),
      if (b.hasPendingPayment)
        _billingNote('A Safepay payment has not been confirmed yet. If you finished it, '
            'tap Check payment.'),
      if (b.endsSoon && !b.hasPendingPayment)
        _billingNote('Pro ends on ${_date(b.paidUntil)} and does not renew by itself. '
            'Once it ends you can pay for the next month here.'),
      const SizedBox(height: 14),
      _usageRow('Parcels', b.parcelsUsed, b.limits.parcels),
      _usageRow('Managers', b.managersUsed, b.limits.managers),
      _featureRow('Satellite crop monitoring', b.limits.satellite),
      if (b.isPaid)
        Container(
          padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 2),
          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Payment method', style: AppText.sans(size: 13, weight: FontWeight.w600)),
              Text('Safepay',
                  style: AppText.sans(size: 12, color: AppColors.muted, weight: FontWeight.w400)),
            ],
          ),
        ),
      const SizedBox(height: 20),
      if (b.hasPendingPayment) ...[
        OutlineActionButton(
          label: 'Check payment',
          height: 52,
          onTap: _billingBusy ? null : _checkPayment,
        ),
        const SizedBox(height: 12),
      ],
      if (!b.isPro) ..._upgradeBlock(b),
      // A paid month is never bought on top of another: the next one is paid
      // once this one ends, through the Upgrade block above.
      if (b.isPaid)
        Text(
          'Paid through Safepay. Pro is active until ${_date(b.paidUntil)} — '
          'you can pay for the next month once it ends.',
          style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400, height: 1.5),
        ),
    ];
  }

  List<Widget> _upgradeBlock(Billing b) => [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: AppColors.card, border: Border.all(color: AppColors.hair)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Kicker('Cropsify Pro', color: AppColors.brass, size: 8.5, track: .18),
              const SizedBox(height: 6),
              Text('${_pkr(b.proPricePkr)} / month', style: AppText.serif(size: 22)),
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
                        child: Icon(Icons.check, size: 15, color: AppColors.moss),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(line,
                            style: AppText.sans(size: 12.5, color: AppColors.body, weight: FontWeight.w400)),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        PrimaryButton(
          label: 'Upgrade to Pro',
          height: 54,
          loading: _billingBusy,
          onTap: _billingBusy || !b.canPay ? null : () => _pay(b),
        ),
        const SizedBox(height: 10),
        Text(
          b.paymentsEnabled
              ? 'Opens Safepay’s secure payment page. Cropsify never sees your card details.'
              : 'Payments are not set up on the server yet.',
          style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400, height: 1.5),
        ),
      ];

  Widget _billingNote(String text) => Container(
        margin: const EdgeInsets.only(top: 14),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppColors.amberWash,
          border: Border.all(color: AppColors.amber.withOpacity(.4)),
        ),
        child: Text(text, style: AppText.sans(size: 12, color: AppColors.ink, weight: FontWeight.w500, height: 1.5)),
      );

  /// "Parcels   2 of 2" with a bar; "3 · unlimited" on Pro.
  Widget _usageRow(String label, int used, int? max) {
    final full = max != null && used >= max;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 2),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(label, style: AppText.sans(size: 13, weight: FontWeight.w600)),
              Text(max == null ? '$used · unlimited' : '$used of $max',
                  style: AppText.sans(
                      size: 12,
                      color: full ? AppColors.clay : AppColors.muted,
                      weight: full ? FontWeight.w600 : FontWeight.w400)),
            ],
          ),
          if (max != null) ...[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: max == 0 ? 1 : (used / max).clamp(0, 1).toDouble(),
                minHeight: 4,
                backgroundColor: AppColors.line,
                color: full ? AppColors.clay : AppColors.forest,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _featureRow(String label, bool included) => Container(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 2),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: AppText.sans(size: 13, weight: FontWeight.w600)),
            Text(included ? 'Included' : 'Pro only',
                style: AppText.sans(size: 12, color: included ? AppColors.moss : AppColors.muted, weight: FontWeight.w500)),
          ],
        ),
      );

  // ---- Help & support ----

  /// Search and FAQs first, then a request to the team, a call or an email.
  List<Widget> _help() => const [HelpCenter()];
}

/// `44x26` hair-outlined pill with a 20px knob — the mock's toggle switch.
class _PillToggle extends StatelessWidget {
  final bool on;
  final VoidCallback onTap;
  const _PillToggle({required this.on, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 44,
        height: 26,
        padding: const EdgeInsets.all(2),
        alignment: on ? Alignment.centerRight : Alignment.centerLeft,
        decoration: BoxDecoration(
          border: Border.all(color: AppColors.hair),
          borderRadius: BorderRadius.circular(99),
        ),
        child: Container(
          width: 20,
          height: 20,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: on ? AppColors.forest : AppColors.hair,
          ),
        ),
      ),
    );
  }
}
