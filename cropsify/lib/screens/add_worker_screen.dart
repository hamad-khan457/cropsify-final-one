import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../data/api/app_exception.dart';
import '../data/models/worker_model.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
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
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            SubScreenHeader(title: _candidate == null ? 'Register worker' : 'Hire worker'),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 14, 22, 26),
                children: [
                  if (_candidate != null)
                    _CandidateHeader(candidate: _candidate!)
                  else ...[
                    UnderlineField(label: 'Full name', hint: 'e.g. Imran Shah', controller: name),
                    const SizedBox(height: 22),
                    UnderlineField(
                      label: 'Phone',
                      hint: '03xx-xxxxxxx',
                      controller: phone,
                      keyboardType: TextInputType.phone,
                    ),
                  ],
                  if (app.isAuthenticated) ...[
                    const SizedBox(height: 22),
                    const FieldLabel('Parcel'),
                    const SizedBox(height: 10),
                    if (_parcels(app).isEmpty)
                      Text(
                          app.parcelChoices.isEmpty
                              ? 'No parcels available to you yet.'
                              : 'They already work on every parcel you run.',
                          style: AppText.sans(size: 12, color: AppColors.faint, weight: FontWeight.w400))
                    else
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: _parcels(app).map((c) {
                          final choices = _parcels(app);
                          final on =
                              (parcelId ?? (choices.length == 1 ? choices.first.id : null)) == c.id;
                          return InkWell(
                            onTap: () => setState(() => parcelId = c.id),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                              decoration: BoxDecoration(
                                color: on ? AppColors.brassWash : Colors.transparent,
                                border: Border.all(color: on ? AppColors.brass : AppColors.line2),
                                borderRadius: BorderRadius.circular(3),
                              ),
                              child: Text(c.name,
                                  style: AppText.sans(
                                      size: 12,
                                      color: on ? AppColors.brassDeep : AppColors.muted,
                                      weight: FontWeight.w600)),
                            ),
                          );
                        }).toList(),
                      ),
                  ],
                  const SizedBox(height: 22),
                  const FieldLabel('Role'),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: _roles.map((r) {
                      final on = role == r;
                      return InkWell(
                        onTap: () => setState(() => role = r),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          decoration: BoxDecoration(
                            color: on ? AppColors.brassWash : Colors.transparent,
                            border: Border.all(color: on ? AppColors.brass : AppColors.line2),
                            borderRadius: BorderRadius.circular(3),
                          ),
                          child: Text(r,
                              style: AppText.sans(
                                  size: 12,
                                  color: on ? AppColors.brassDeep : AppColors.muted,
                                  weight: FontWeight.w600)),
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 22),
                  UnderlineField(
                    label: 'Daily wage (PKR)',
                    hint: '1400',
                    controller: wage,
                    keyboardType: TextInputType.number,
                  ),
                  const SizedBox(height: 22),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(top: 1),
                        child: Icon(Icons.info_outline, size: 15, color: AppColors.brass),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'GPS check-in and check-out will be enabled automatically. Wages calculate from verified attendance.',
                          style: AppText.sans(
                              size: 11.5, color: AppColors.muted, weight: FontWeight.w400, height: 1.6),
                        ),
                      ),
                    ],
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 18),
                    Text(_error!, style: AppText.sans(size: 12, color: AppColors.clay, weight: FontWeight.w500)),
                  ],
                  const SizedBox(height: 30),
                  PrimaryButton(
                      label: _candidate != null
                          ? (_saving ? 'Hiring…' : 'Hire ${_candidate!.fullName.split(' ').first}')
                          : (_saving ? 'Registering…' : 'Register worker'),
                      height: 56,
                      onTap: _saving ? null : _save),
                ],
              ),
            ),
          ],
        ),
      ),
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
    return Container(
      padding: const EdgeInsets.only(top: 12, bottom: 4),
      decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.ink))),
      child: Row(children: [
        UserAvatar(photoId: c.photoId, initials: c.initials, size: 46, initialsSize: 15),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(c.fullName, style: AppText.serif(size: 20, height: 1.1)),
            const SizedBox(height: 4),
            Kicker(c.location ?? 'Area not given', size: 10.5, track: .12),
          ]),
        ),
      ]),
    );
  }
}
