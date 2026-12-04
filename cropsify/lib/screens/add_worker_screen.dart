import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../data/api/app_exception.dart';
import '../data/models/worker_model.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import '../widgets/common.dart' show showToast;
import '../widgets/manager_ui.dart';
import '../widgets/user_avatar.dart';

/// Registers a worker on one of the manager's parcels (FR1.28).
///
/// Two ways in: typed by hand (name and phone of someone who may not have the
/// app), or with a [candidate] picked from the Hire workers directory, whose
/// name and phone come from their own account and are not asked for again.
class AddWorkerScreen extends StatefulWidget {
  final WorkerCandidate? candidate;

  const AddWorkerScreen({super.key, this.candidate});
  @override
  State<AddWorkerScreen> createState() => _AddWorkerScreenState();
}

class _AddWorkerScreenState extends State<AddWorkerScreen> {
  static const roles = ['Field hand', 'Irrigation', 'Sprayer', 'Harvest'];

  final name = TextEditingController();
  final phone = TextEditingController();
  final wage = TextEditingController();
  late String role = widget.candidate?.skills.firstOrNull ?? roles.first;

  WorkerCandidate? get _candidate => widget.candidate;

  /// The fixed roles, plus whatever the candidate listed as their skills.
  List<String> get _roles => {...roles, ...?_candidate?.skills}.toList();

  /// Parcels to offer: a candidate's existing ones are left out, since the
  /// server refuses the same person twice on one parcel.
  List<ParcelChoice> _parcels(AppState app) => app.parcelChoices
      .where((c) => !(_candidate?.hiredParcels.contains(c.name) ?? false))
      .toList();

  @override
  void dispose() {
    name.dispose();
    phone.dispose();
    wage.dispose();
    super.dispose();
  }

  String? parcelId;
  bool _saving = false;
  String? _error;

  Future<void> _save() async {
    final app = context.read<AppState>();
    if (_candidate == null && name.text.trim().isEmpty) {
      showToast(context, 'Enter the worker’s name');
      return;
    }
    if (app.isAuthenticated) {
      await _register(app);
      return;
    }

    // Signed out: the demo's sample roster, which has no server side.
    final initials = name.text
        .trim()
        .split(' ')
        .where((s) => s.isNotEmpty)
        .map((s) => s[0])
        .take(2)
        .join()
        .toUpperCase();
    context.read<AppState>().addWorker(Worker(
          id: 'w${DateTime.now().millisecondsSinceEpoch}',
          name: name.text.trim(),
          role: role,
          initials: initials,
          rating: 0,
          days: 0,
          wage: int.tryParse(wage.text.trim()) ?? 1400,
          present: false,
          checkIn: '—',
          gps: 'Not checked in',
        ));
    showToast(context, 'Worker registered — GPS check-in enabled');
    Navigator.of(context).maybePop();
  }

  /// Register on the server (FR1.6). The wage is the record their pay is
  /// computed from, so a missing or zero wage is refused, not defaulted.
  Future<void> _register(AppState app) async {
    final choices = _parcels(app);
    final pid = parcelId ?? (choices.length == 1 ? choices.first.id : null);
    if (pid == null) {
      setState(() => _error = 'Choose the parcel this worker works on');
      return;
    }
    final dailyWage = double.tryParse(wage.text.trim());
    if (dailyWage == null || dailyWage <= 0) {
      setState(() => _error = 'Enter the daily wage in rupees');
      return;
    }
    // Typed as 03xx-xxxxxxx; the server takes digits only.
    final digits = phone.text.replaceAll(RegExp(r'\D'), '');

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final candidate = _candidate;
      if (candidate != null) {
        await app.hireWorker(
            candidate: candidate, parcelId: pid, dailyWagePkr: dailyWage, skill: role);
      } else {
        await app.registerWorker(
          parcelId: pid,
          fullName: name.text.trim(),
          dailyWagePkr: dailyWage,
          phone: digits.isEmpty ? null : digits,
          skill: role,
        );
      }
      if (!mounted) return;
      showToast(
          context,
          candidate != null
              ? '${candidate.fullName} hired — they have been notified'
              : 'Worker registered — GPS check-in enabled');
      Navigator.of(context).maybePop(true);
    } on AppException catch (e) {
      if (mounted) {
        setState(() => _error = e.errorFor('phone') ?? e.errorFor('dailyWagePkr') ?? e.message);
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not reach the server. Try again.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final choices = _parcels(app);
    final selectedParcel = parcelId ?? (choices.length == 1 ? choices.first.id : null);

    return MPage(
      title: _candidate == null ? 'Register worker' : 'Hire worker',
      bottom: MPrimaryButton(
        label: _candidate != null
            ? (_saving ? 'Hiring…' : 'Hire ${_candidate!.fullName.split(' ').first}')
            : (_saving ? 'Saving…' : 'Save worker'),
        loading: _saving,
        onTap: _saving ? null : _save,
      ),
      children: [
        if (_candidate != null)
          _CandidateHeader(candidate: _candidate!)
        else
          MCard(
            child: Column(
              children: [
                MTextField(controller: name, label: 'Full name', hint: 'e.g. Nasreen Bibi'),
                const SizedBox(height: 16),
                MTextField(
                  controller: phone,
                  label: 'Phone',
                  hint: '03XX XXXXXXX',
                  keyboardType: TextInputType.phone,
                ),
              ],
            ),
          ),
        MCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (app.isAuthenticated) ...[
                const MFieldLabel('Parcel'),
                if (choices.isEmpty)
                  Text(
                    app.parcelChoices.isEmpty
                        ? 'No parcels available to you yet.'
                        : 'They already work on every parcel you run.',
                    style: MText.secondary(),
                  )
                else
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final c in choices)
                        MChoiceChip(
                          label: c.name,
                          selected: selectedParcel == c.id,
                          onTap: () => setState(() => parcelId = c.id),
                        ),
                    ],
                  ),
                const SizedBox(height: 16),
              ],
              const MFieldLabel('Role'),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final r in _roles)
                    MChoiceChip(label: r, selected: role == r, onTap: () => setState(() => role = r)),
                ],
              ),
            ],
          ),
        ),
        MCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const MFieldLabel('Daily wage'),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                decoration: BoxDecoration(
                  color: MColors.field,
                  border: Border.all(color: MColors.fieldBorder),
                  borderRadius: MShape.r(MShape.field),
                ),
                child: Row(
                  children: [
                    Text('PKR', style: MText.body(color: MColors.muted, weight: FontWeight.w500)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: wage,
                        keyboardType: TextInputType.number,
                        style: MText.figure(size: 24),
                        decoration: InputDecoration(
                          filled: false,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          hintText: '800',
                          hintStyle: MText.figure(size: 24, color: MColors.line),
                        ),
                      ),
                    ),
                    Text('/ day', style: MText.secondary()),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              const MBanner(
                'GPS check-in and check-out are switched on automatically. Wages are worked out from verified attendance.',
                icon: Icons.location_on_outlined,
              ),
            ],
          ),
        ),
        if (_error != null) MBanner(_error!, kind: MBannerKind.error),
      ],
    );
  }
}

/// Who is being hired, in place of the name and phone fields: both come from
/// their account.
class _CandidateHeader extends StatelessWidget {
  final WorkerCandidate candidate;
  const _CandidateHeader({required this.candidate});

  @override
  Widget build(BuildContext context) {
    final c = candidate;
    return MCard(
      child: Row(children: [
        UserAvatar(photoId: c.photoId, initials: c.initials, size: 48, initialsSize: 15),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(c.fullName, style: MText.cardTitle()),
            Text(c.location ?? 'Area not given', style: MText.secondary()),
          ]),
        ),
      ]),
    );
  }
}
