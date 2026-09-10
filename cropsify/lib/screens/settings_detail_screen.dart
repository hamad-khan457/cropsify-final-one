import 'package:flutter/material.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'logout_sheet.dart';

/// Detail page behind each row of the profile settings list. Each section has
/// its own shape in the design: toggles for notifications, a status card for
/// sync, a device list for security, a plan summary for billing, and a set of
/// links for help.
class SettingsDetailScreen extends StatefulWidget {
  final String title;
  const SettingsDetailScreen({super.key, required this.title});
  @override
  State<SettingsDetailScreen> createState() => _SettingsDetailScreenState();
}

class _SettingsDetailScreenState extends State<SettingsDetailScreen> {
  static const _notifPrefs = [
    (key: 'push', label: 'Push notifications', desc: 'Alerts on this device', on: true),
    (key: 'email', label: 'Email', desc: 'Daily summary to your inbox', on: true),
    (key: 'sms', label: 'SMS', desc: 'Critical alerts by text', on: false),
    (key: 'quiet', label: 'Quiet hours', desc: 'Mute 10 PM – 6 AM', on: false),
  ];

  late Map<String, bool> toggles = {for (final t in _notifPrefs) t.key: t.on};

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            SubScreenHeader(title: widget.title),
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
    );
  }

  // ---- Notifications ----

  List<Widget> _notifications() => [
        for (final t in _notifPrefs)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 2),
            decoration: BoxDecoration(
              border: Border(
                top: t == _notifPrefs.first
                    ? const BorderSide(color: AppColors.ink)
                    : BorderSide.none,
                bottom: const BorderSide(color: AppColors.line),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(t.label, style: AppText.sans(size: 13.5, weight: FontWeight.w600)),
                      const SizedBox(height: 2),
                      Text(t.desc,
                          style: AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400)),
                    ],
                  ),
                ),
                const SizedBox(width: 14),
                _PillToggle(
                  on: toggles[t.key] ?? false,
                  onTap: () => setState(() => toggles[t.key] = !(toggles[t.key] ?? false)),
                ),
              ],
            ),
          ),
      ];

  // ---- Offline & sync ----

  List<Widget> _sync() => [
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
              const Kicker('Status — up to date', color: AppColors.moss, size: 8.5, track: .18),
              const SizedBox(height: 8),
              Text('Last synced today, 9:41 AM', style: AppText.serif(size: 22)),
              const SizedBox(height: 6),
              Text(
                'Field data syncs automatically over Wi-Fi. Photos and proof upload when a connection is available.',
                style: AppText.sans(size: 12, color: AppColors.muted, weight: FontWeight.w400, height: 1.55),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        PrimaryButton(
          label: 'Sync now',
          height: 54,
          track: .22,
          onTap: () => showToast(context, 'Sync complete'),
        ),
      ];

  // ---- Security & devices ----

  List<Widget> _security() {
    const devices = [
      (name: 'This device — Multan', seen: 'Active now', badge: 'Current'),
      (name: 'Tablet — Lahore', seen: 'Last seen 2h ago', badge: 'Active'),
      (name: 'Web console', seen: 'Last seen yesterday', badge: 'Active'),
    ];
    return [
      for (final d in devices)
        Container(
          padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 2),
          decoration: BoxDecoration(
            border: Border(
              top: d == devices.first ? const BorderSide(color: AppColors.ink) : BorderSide.none,
              bottom: const BorderSide(color: AppColors.line),
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(d.name, style: AppText.sans(size: 13.5, weight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Text(d.seen,
                        style: AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400)),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Text(d.badge.toUpperCase(),
                  style: AppText.kicker(
                      color: d.badge == 'Current' ? AppColors.moss : AppColors.faint,
                      size: 8.5,
                      letterSpacing: .14)),
            ],
          ),
        ),
      const SizedBox(height: 18),
      OutlineActionButton(
        label: 'Sign out other devices',
        height: 54,
        color: AppColors.clay,
        borderColor: const Color(0xFFE4CFC8),
        onTap: () => showLogoutSheet(context),
      ),
    ];
  }

  // ---- Billing & plan ----

  List<Widget> _billing() => [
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
              const Kicker('Current plan', color: AppColors.brass, size: 8.5, track: .18),
              const SizedBox(height: 8),
              Text('Cropsify Pro', style: AppText.serif(size: 28)),
              const SizedBox(height: 6),
              Text('PKR 4,500 / month · renews 12 Sep 2026 · up to 8 parcels',
                  style: AppText.sans(size: 12, color: AppColors.muted, weight: FontWeight.w400, height: 1.55)),
            ],
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 2),
          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Payment method', style: AppText.sans(size: 13, weight: FontWeight.w600)),
              Text('HBL •••• 4471',
                  style: AppText.sans(size: 12, color: AppColors.muted, weight: FontWeight.w400)),
            ],
          ),
        ),
        const SizedBox(height: 16),
        OutlineActionButton(
          label: 'Manage subscription',
          height: 52,
          color: AppColors.forest,
          borderColor: AppColors.hair,
          onTap: () => showToast(context, 'Opening billing portal…'),
        ),
      ];

  // ---- Help & support ----

  List<Widget> _help() {
    const rows = [
      (title: 'Getting started guide', desc: 'Walkthroughs for every module', toast: 'Opening the getting-started guide…'),
      (title: 'Contact support', desc: 'support@cropsify.pk · +92 300 1234567', toast: 'Opening support…'),
      (title: 'Report a problem', desc: 'Send diagnostics to our team', toast: 'Diagnostics sent — thank you'),
    ];
    return [
      for (final r in rows)
        InkWell(
          onTap: () => showToast(context, r.toast),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 2),
            decoration: BoxDecoration(
              border: Border(
                top: r == rows.first ? const BorderSide(color: AppColors.ink) : BorderSide.none,
                bottom: const BorderSide(color: AppColors.line),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(r.title, style: AppText.sans(size: 13.5, weight: FontWeight.w600)),
                      const SizedBox(height: 2),
                      Text(r.desc,
                          style: AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400)),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                const Icon(Icons.chevron_right, size: 13, color: Color(0xFFC3CBC4)),
              ],
            ),
          ),
        ),
    ];
  }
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
