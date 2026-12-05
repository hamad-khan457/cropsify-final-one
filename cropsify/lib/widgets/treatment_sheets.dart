import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/scan_treatment_model.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import 'common.dart' show showToast;
import 'manager_ui.dart';

/// "What was applied?" — records a treatment against a scan (FR6.5, M6 FE-5).
///
/// Opened from the scan history and when a disease task is completed. Pre-filled
/// from the task where there is one; the parcel and the time are the server's.
/// Resolves true when a treatment was recorded.
Future<bool> showRecordTreatmentSheet(
  BuildContext context, {
  required String scanId,
  required String disease,
  String? taskId,
  TreatmentMethod method = TreatmentMethod.cultural,
}) async {
  final saved = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: const Color(0x8C101A14),
    builder: (_) => _RecordTreatmentSheet(
        scanId: scanId, disease: disease, taskId: taskId, initialMethod: method),
  );
  return saved ?? false;
}

/// "Did it work?" — rates a treatment 1–5 (FR6.5). [followUpScanId] links the
/// newer scan of the same spot when the caller knows one. A photo is optional and
/// uploaded only if the user picks one here. Resolves true when saved.
Future<bool> showRateTreatmentSheet(
  BuildContext context, {
  required ScanTreatment treatment,
  required String disease,
  String? followUpScanId,
  String? followUpScanLabel,
}) async {
  final saved = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: const Color(0x8C101A14),
    builder: (_) => _RateTreatmentSheet(
      treatment: treatment,
      disease: disease,
      followUpScanId: followUpScanId,
      followUpScanLabel: followUpScanLabel,
    ),
  );
  return saved ?? false;
}

class _SheetFrame extends StatelessWidget {
  final String title;
  final String kicker;
  final List<Widget> children;
  const _SheetFrame({required this.title, required this.kicker, required this.children});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: Container(
          padding: const EdgeInsets.fromLTRB(MShape.gutter, 12, MShape.gutter, 20),
          decoration: const BoxDecoration(
            color: MColors.page,
            borderRadius: BorderRadius.vertical(top: Radius.circular(MShape.card)),
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(color: MColors.line, borderRadius: MShape.r(2)),
                  ),
                ),
                const SizedBox(height: 14),
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const MIconBadge(Icons.healing_rounded, size: 40),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(title, style: MText.pageTitle()),
                      Text(kicker, style: MText.secondary()),
                    ]),
                  ),
                ]),
                mGap,
                MCard(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Widget _choice(BuildContext context, String label, bool on, VoidCallback onTap) =>
    MChoiceChip(label: label, selected: on, onTap: onTap);

Widget _errorLine(String text) => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: MBanner(text, kind: MBannerKind.error),
    );

class _RecordTreatmentSheet extends StatefulWidget {
  final String scanId;
  final String disease;
  final String? taskId;
  final TreatmentMethod initialMethod;
  const _RecordTreatmentSheet(
      {required this.scanId, required this.disease, required this.initialMethod, this.taskId});

  @override
  State<_RecordTreatmentSheet> createState() => _RecordTreatmentSheetState();
}

class _RecordTreatmentSheetState extends State<_RecordTreatmentSheet> {
  late TreatmentMethod _method = widget.initialMethod;
  final _product = TextEditingController();
  final _dose = TextEditingController();
  final _notes = TextEditingController();
  bool _saving = false;
  AppException? _error;

  @override
  void dispose() {
    _product.dispose();
    _dose.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() { _saving = true; _error = null; });
    try {
      await context.read<AppState>().recordTreatment(
            widget.scanId,
            method: _method,
            product: _product.text,
            doseText: _dose.text,
            notes: _notes.text,
            taskId: widget.taskId,
          );
      if (mounted) Navigator.of(context).pop(true);
    } on AppException catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final chemical = _method == TreatmentMethod.chemical;
    final general = _error != null &&
            _error!.errorFor('product') == null &&
            _error!.errorFor('doseText') == null &&
            _error!.errorFor('notes') == null
        ? _error!.message
        : null;
    return _SheetFrame(
      title: 'What was applied?',
      kicker: widget.disease,
      children: [
        const MFieldLabel('Method'),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final m in TreatmentMethod.values)
            _choice(context, m.label, _method == m, () => setState(() => _method = m)),
        ]),
        const SizedBox(height: 18),
        MTextField(
          label: chemical ? 'Product sprayed' : 'What was done (optional)',
          hint: chemical ? 'Name on the label, e.g. Propiconazole 25 EC' : 'e.g. Removed infected plants',
          controller: _product,
          error: _error?.errorFor('product'),
        ),
        if (chemical) ...[
          const SizedBox(height: 16),
          MTextField(
            label: 'Dose used',
            hint: 'As mixed, e.g. 200 ml in 100 L per acre',
            controller: _dose,
            error: _error?.errorFor('doseText'),
          ),
        ],
        const SizedBox(height: 16),
        MTextField(
          label: 'Notes (optional)',
          hint: 'Which part of the field, weather, anything unusual',
          controller: _notes,
          error: _error?.errorFor('notes'),
        ),
        const SizedBox(height: 12),
        Text(
          'Saved with today’s date and your name. A record cannot be edited later — '
          'if something was wrong, add another one.',
          style: MText.secondary(),
        ),
        if (general != null) _errorLine(general),
        const SizedBox(height: 16),
        MPrimaryButton(
            label: 'Save treatment', icon: Icons.check_rounded, loading: _saving, onTap: _saving ? null : _save),
        const SizedBox(height: 8),
        MSecondaryButton(
          label: 'Not now',
          color: MColors.forest,
          onTap: () => Navigator.of(context).pop(false),
        ),
      ],
    );
  }
}

class _RateTreatmentSheet extends StatefulWidget {
  final ScanTreatment treatment;
  final String disease;
  final String? followUpScanId;
  final String? followUpScanLabel;
  const _RateTreatmentSheet(
      {required this.treatment, required this.disease, this.followUpScanId, this.followUpScanLabel});

  @override
  State<_RateTreatmentSheet> createState() => _RateTreatmentSheetState();
}

class _RateTreatmentSheetState extends State<_RateTreatmentSheet> {
  int? _score;
  late bool _linkScan = widget.followUpScanId != null;
  String? _photoPath;
  final _notes = TextEditingController();
  bool _saving = false;
  AppException? _error;

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  Future<void> _pickPhoto() async {
    try {
      final file = await ImagePicker()
          .pickImage(source: ImageSource.camera, maxWidth: 1600, imageQuality: 85);
      if (file != null && mounted) setState(() => _photoPath = file.path);
    } catch (e) {
      if (mounted) showToast(context, 'Could not open the camera. $e');
    }
  }

  Future<void> _save() async {
    final score = _score;
    if (score == null) return;
    setState(() { _saving = true; _error = null; });
    try {
      await context.read<AppState>().rateTreatment(
            widget.treatment.id,
            effectiveness: score,
            followUpScanId: _linkScan ? widget.followUpScanId : null,
            photoPath: _photoPath,
            notes: _notes.text,
          );
      if (mounted) Navigator.of(context).pop(true);
    } on AppException catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final fieldError = _error?.errorFor('effectiveness') ??
        _error?.errorFor('followUpScanId') ??
        _error?.errorFor('photoId');
    return _SheetFrame(
      title: 'Did it work?',
      kicker: '${widget.disease} · ${widget.treatment.summary}',
      children: [
        const MFieldLabel('How well was it controlled?'),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final e in ScanFollowUp.labels.entries)
            _choice(context, '${e.key} · ${e.value}', _score == e.key, () => setState(() => _score = e.key)),
        ]),
        if (widget.followUpScanId != null) ...[
          const SizedBox(height: 16),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            activeColor: MColors.forest,
            value: _linkScan,
            onChanged: (v) => setState(() => _linkScan = v ?? false),
            title: Text('Compare with the scan of ${widget.followUpScanLabel ?? 'this spot'}',
                style: MText.secondary(color: MColors.body, weight: FontWeight.w500)),
          ),
        ],
        const SizedBox(height: 14),
        MTextField(
          label: 'Notes (optional)',
          hint: 'What you saw on the plants',
          controller: _notes,
          error: _error?.errorFor('notes'),
        ),
        const SizedBox(height: 16),
        // Opt-in, and said plainly: scans never upload a photo, this does.
        Text(
          _photoPath == null
              ? 'You can add an after photo. It is uploaded to Cropsify so the landowner '
                  'can see it — leave it out to keep photos on this phone.'
              : 'Photo added. It will be uploaded when you save.',
          style: MText.secondary(),
        ),
        const SizedBox(height: 8),
        MSecondaryButton(
          label: _photoPath == null ? 'Add an after photo' : 'Remove the photo',
          icon: _photoPath == null ? Icons.add_a_photo_outlined : Icons.delete_outline_rounded,
          color: MColors.forest,
          onTap: _photoPath == null ? _pickPhoto : () => setState(() => _photoPath = null),
        ),
        if (fieldError != null) _errorLine(fieldError),
        if (_error != null && fieldError == null && _error!.errorFor('notes') == null)
          _errorLine(_error!.message),
        const SizedBox(height: 16),
        MPrimaryButton(
          label: 'Save rating',
          icon: Icons.check_rounded,
          loading: _saving,
          onTap: _score == null || _saving ? null : _save,
        ),
      ],
    );
  }
}
