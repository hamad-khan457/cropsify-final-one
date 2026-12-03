import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/api/app_exception.dart';
import '../data/ml/disease_detection_service.dart';
import '../data/ml/treatment_guide.dart';
import '../data/models/scan_result_model.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'scan_history_screen.dart';

/// Disease scan (FR6.1–FR6.3).
///
/// The model runs on this device: no leaf photo crosses the network, which is the
/// point on a rural connection. The API is told the answer afterwards so the scan
/// shows up in history and in the parcel's record.
///
/// Two things this screen refuses to fake:
///
/// * **Treatment.** Steps come only from the bundled pest & disease control
///   table (`assets/ml/treatments.json`). Where that table has no entry for the
///   diagnosed class the screen says so rather than inventing a fungicide, and
///   where the entry is general rather than written for this crop it says that.
/// * **Certainty.** Telling the model which crop it is looking at lifts field
///   accuracy from ~75% to ~90%, so the screen asks — and when the crop is given
///   but the unconstrained model favoured a different crop entirely, it says so
///   instead of showing a renormalised 95%.
/// * **A guess.** Below [ScanResultModel.lowConfidenceBelow] the result is
///   labelled uncertain, no treatment is shown, and the farmer is given the
///   helpline below to call instead (FR6.6, ER26).
class CropScanScreen extends StatefulWidget {
  /// Pre-selects a parcel when the scan was opened from one.
  final String? parcelId;

  /// The task this scan answers — a satellite investigation's "scan this zone"
  /// (SRS M3 FE-3). The server files the result on that task's history.
  final String? taskId;
  const CropScanScreen({super.key, this.parcelId, this.taskId});

  @override
  State<CropScanScreen> createState() => _CropScanScreenState();
}

enum _Phase { idle, scanning, result }

/// Where an uncertain diagnosis is referred (ER26). The Punjab Agriculture
/// Department's free farmer helpline.
const _helplineName = 'Punjab Agriculture helpline';
const _helplineDisplay = '0800-17000';
const _helplineDial = '080017000';

class _CropScanScreenState extends State<CropScanScreen> {
  final _picker = ImagePicker();

  _Phase phase = _Phase.idle;
  String? _imagePath;
  String? _crop;
  String? _parcelId;

  ScanResultModel? _result;

  /// Guidance for [_result]. Null with [_treatmentLoaded] set means the table
  /// has no entry for that disease.
  Treatment? _treatment;
  bool _treatmentLoaded = false;

  /// Set when the model itself could not be loaded — a missing asset, not a bad
  /// photo. Blocks scanning entirely, so it is kept apart from [_error].
  String? _modelError;

  /// A failed scan or a failed save. The diagnosis stays on screen when only the
  /// save failed, because it is still a valid answer.
  String? _error;
  bool _saved = false;
  bool _taskCreating = false;

  @override
  void initState() {
    super.initState();
    _parcelId = widget.parcelId;
    _prepare();
  }

  /// Loads the interpreter up front so the first scan is not also the first 21 MB
  /// read. Failure here is reported as soon as it is known rather than when the
  /// farmer has already framed a photo.
  Future<void> _prepare() async {
    final app = context.read<AppState>();
    try {
      await app.prepareDetector();
      if (!mounted) return;
      // A parcel already carries the crop growing on it, which is the crop the
      // model should be conditioned on. Only pre-fill when the model recognises
      // that crop name.
      final target = app.parcelChoices.where((t) => t.id == _parcelId).firstOrNull;
      final crop = target?.crop?.toLowerCase();
      setState(() {
        if (crop != null && app.diseaseCrops.contains(crop)) _crop = crop;
      });
    } on DiseaseModelUnavailable catch (e) {
      if (mounted) setState(() => _modelError = e.message);
    } catch (e) {
      if (mounted) setState(() => _modelError = 'Could not load the disease model. $e');
    }
  }

  Future<void> _pick(ImageSource source) async {
    try {
      // 1600px is far more than the model's 300px input needs, and it cuts the
      // decode of a 12 MP photo to something a mid-range phone does quickly.
      final file = await _picker.pickImage(source: source, maxWidth: 1600, imageQuality: 90);
      if (file == null || !mounted) return;
      setState(() {
        _imagePath = file.path;
        _result = null;
        _treatment = null;
        _treatmentLoaded = false;
        _error = null;
        _saved = false;
        phase = _Phase.idle;
      });
    } catch (e) {
      // Denied camera permission lands here, and on a desktop build so does
      // "no camera at all".
      if (mounted) setState(() => _error = 'Could not open the camera or gallery. $e');
    }
  }

  Future<void> _diagnose() async {
    final path = _imagePath;
    if (path == null) return;

    final app = context.read<AppState>();
    setState(() {
      phase = _Phase.scanning;
      _error = null;
      _saved = false;
    });

    ScanResultModel result;
    try {
      result = await app.diagnose(path, crop: _crop);
    } on DiseaseModelUnavailable catch (e) {
      if (mounted) setState(() { _modelError = e.message; phase = _Phase.idle; });
      return;
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Could not read that photo. Try another one. ($e)';
          phase = _Phase.idle;
        });
      }
      return;
    }

    if (!mounted) return;
    setState(() {
      _result = result;
      _treatment = null;
      _treatmentLoaded = false;
      phase = _Phase.result;
    });
    _loadTreatment(result);

    // The diagnosis is already complete and correct without the server, so a
    // failed save is a footnote on the result, never a replacement for it.
    if (!app.isAuthenticated) return;
    try {
      // The task only belongs with the parcel it was opened for; a farmer who
      // switched parcel is scanning something else.
      final forTask = _parcelId != null && _parcelId == widget.parcelId ? widget.taskId : null;
      final saved = await app.recordScan(result, parcelId: _parcelId, taskId: forTask);
      if (mounted) setState(() { _result = saved; _saved = true; });
    } on AppException catch (e) {
      if (mounted) setState(() => _error = 'Diagnosed, but not saved: ${e.message}');
    }
  }

  /// Looks the diagnosis up in the treatment table. A healthy leaf has nothing
  /// to look up. A failed read only hides the steps; the diagnosis still stands.
  Future<void> _loadTreatment(ScanResultModel result) async {
    if (result.status == ScanStatus.healthy) return;
    Treatment? treatment;
    try {
      treatment = await context.read<AppState>().treatmentFor(result.rawLabel);
    } catch (_) {
      treatment = null;
    }
    if (!mounted || _result?.rawLabel != result.rawLabel) return;
    setState(() {
      _treatment = treatment;
      _treatmentLoaded = true;
    });
  }

  /// Opens a task off the back of the diagnosis.
  ///
  /// The title and the evidence come from the scan, and the steps from the
  /// treatment table when it has an entry. Without one, whoever picks the task
  /// up writes what to spray — an invented fungicide on a 76% guess is the one
  /// output of this screen that could cost a farmer a crop.
  Future<void> _createTask() async {
    final result = _result;
    final parcelId = _parcelId;
    if (result == null || parcelId == null) return;

    final app = context.read<AppState>();
    setState(() => _taskCreating = true);
    try {
      await app.createTask(
        parcelId: parcelId,
        title: 'Treat ${result.disease}',
        instructions: _evidence(result),
        successCriteria: 'Affected area treated and re-scanned; the scan comes '
            'back healthy or visibly improved.',
        priority: result.status == ScanStatus.danger ? Priority.high : Priority.medium,
        dueAt: DateTime.now().add(
          result.status == ScanStatus.danger
              ? const Duration(days: 1)
              : const Duration(days: 3),
        ),
        // Links the task to the saved scan: the server marks it a disease task,
        // and completing it asks what was applied. An unsaved scan has no id, and
        // the task is then an ordinary one.
        scanId: result.id,
      );
      if (!mounted) return;
      showToast(context, 'Treatment task created');
      Navigator.of(context).maybePop();
    } on AppException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _taskCreating = false);
    }
  }

  /// What the task carries: the diagnosis, its confidence, and the runners-up.
  /// A manager reading it later can see how sure the scan actually was.
  String _evidence(ScanResultModel r) {
    final lines = <String>[
      'On-device scan: ${r.disease} at ${r.confidence.toStringAsFixed(0)}% confidence'
          '${r.crop == null ? ' (crop not declared)' : ' on ${r.crop}'}.',
    ];
    if (r.crossesCrop) {
      lines.add('Caution: without the crop narrowed to ${r.crop}, the model '
          'favoured a ${r.openTopCrop} disease. Confirm the crop before treating.');
    }
    final others = r.top5.skip(1).take(2);
    if (others.isNotEmpty) {
      lines.add('Also possible: ${others.map((c) =>
          '${c.disease} ${c.confidence.toStringAsFixed(0)}%').join(', ')}.');
    }
    final t = _treatment;
    if (t == null) {
      lines.add('No treatment guidance is stored for this disease yet — record what '
          'was applied when the task is completed.');
    } else {
      if (!t.cropSpecific) {
        lines.add('General guidance for ${t.standardName} (no entry written for '
            '${r.crop ?? 'this crop'}).');
      }
      final steps = t.steps;
      for (var i = 0; i < steps.length; i++) {
        final st = steps[i];
        final detail = [
          if (st.body != null) st.body!,
          for (final p in st.points) '• $p',
          if (st.warning != null) st.warning!,
        ].join('\n');
        lines.add('${i + 1}. ${st.title}\n$detail');
      }
    }
    return lines.join('\n\n');
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final targets = app.parcelChoices;

    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            SubScreenHeader(
              title: 'Disease scan',
              trailing: app.isAuthenticated
                  ? IconButton(
                      tooltip: 'Disease history',
                      icon: const Icon(Icons.history, color: AppColors.forest),
                      onPressed: () {
                        final parcel = targets.where((t) => t.id == _parcelId).firstOrNull;
                        Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => ScanHistoryScreen(parcelId: parcel?.id, parcelName: parcel?.name),
                        ));
                      },
                    )
                  : null,
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                children: [
                  _preview(),
                  const SizedBox(height: 20),

                  if (_modelError != null) _modelUnavailable(),

                  if (_modelError == null) ...[
                    if (phase != _Phase.result) ...[
                      _cropPicker(app),
                      if (targets.isNotEmpty) ...[
                        const SizedBox(height: 22),
                        _parcelPicker(targets),
                      ],
                      const SizedBox(height: 22),
                      _captureButtons(),
                    ],

                    if (phase == _Phase.scanning) ...[
                      const SizedBox(height: 22),
                      _analysing(),
                    ],

                    if (phase == _Phase.result && _result != null) _resultBlock(_result!, targets),
                  ],

                  if (_error != null) ...[
                    const SizedBox(height: 16),
                    _notice(_error!, AppColors.clay, AppColors.clayWash),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Pieces ──────────────────────────────────────────────────────────────────

  Widget _preview() {
    return AspectRatio(
      aspectRatio: 1,
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          borderRadius: context.corners.br,
          color: const Color(0xFF2A3D30),
          border: Border.all(color: AppColors.line),
        ),
        alignment: Alignment.center,
        child: _imagePath == null
            ? const Icon(Icons.center_focus_weak, size: 44, color: AppColors.brass)
            : Image.file(File(_imagePath!), fit: BoxFit.cover, width: double.infinity,
                // A file that vanished between picking and building (a temp
                // camera file the OS cleaned up) must not take the screen down.
                errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined,
                    size: 44, color: AppColors.brass)),
      ),
    );
  }

  Widget _modelUnavailable() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Kicker('Model unavailable', color: AppColors.clay),
        const SizedBox(height: 8),
        Text(
          'Scanning is off on this build.',
          style: AppText.serif(size: 22),
        ),
        const SizedBox(height: 10),
        Text(_modelError!,
            style: AppText.sans(
                size: 12, color: AppColors.muted, weight: FontWeight.w400, height: 1.6)),
      ],
    );
  }

  Widget _cropPicker(AppState app) {
    final crops = app.diseaseCrops;
    final open = app.diseaseOpenAccuracy;
    final conditioned = app.diseaseCropAccuracy;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const FieldLabel('Which crop?'),
        const SizedBox(height: 6),
        // Stated, not buried: the crop is the single biggest lever the user has
        // over whether the answer is right.
        Text(
          open == null || conditioned == null
              ? 'Naming the crop narrows the model to that crop’s diseases and '
                  'improves accuracy.'
              : 'Naming the crop lifts field accuracy from '
                  '${(open * 100).round()}% to ${(conditioned * 100).round()}%.',
          style: AppText.sans(
              size: 11.5, color: AppColors.muted, weight: FontWeight.w400, height: 1.55),
        ),
        const SizedBox(height: 10),
        if (crops.isEmpty)
          Text('Loading the model…',
              style: AppText.sans(size: 12, color: AppColors.faint, weight: FontWeight.w400))
        else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final c in crops)
                _chip(_title(c), _crop == c, () => setState(() => _crop = c)),
              // Allowed, but it is the weaker mode and the copy above says why.
              _chip('Not sure', _crop == null, () => setState(() => _crop = null)),
            ],
          ),
      ],
    );
  }

  Widget _parcelPicker(List<ParcelChoice> targets) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const FieldLabel('Which parcel?'),
        const SizedBox(height: 6),
        Text(
          'A scan filed against a parcel joins its record and can become a task. '
          'Without one it is only saved to your own scan history.',
          style: AppText.sans(
              size: 11.5, color: AppColors.muted, weight: FontWeight.w400, height: 1.55),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final t in targets)
              _chip(t.name, _parcelId == t.id, () {
                setState(() {
                  _parcelId = t.id;
                  final crop = t.crop?.toLowerCase();
                  final known = context.read<AppState>().diseaseCrops.contains(crop);
                  if (crop != null && known) _crop = crop;
                });
              }),
            _chip('No parcel', _parcelId == null, () => setState(() => _parcelId = null)),
          ],
        ),
      ],
    );
  }

  Widget _captureButtons() {
    return Column(
      children: [
        PrimaryButton(
          label: _imagePath == null ? 'Take a photo' : 'Retake photo',
          height: 56,
          icon: Icons.photo_camera_outlined,
          onTap: () => _pick(ImageSource.camera),
        ),
        const SizedBox(height: 8),
        OutlineActionButton(
          label: 'Choose from gallery',
          height: 52,
          color: AppColors.forest,
          borderColor: AppColors.hair,
          onTap: () => _pick(ImageSource.gallery),
        ),
        if (_imagePath != null) ...[
          const SizedBox(height: 14),
          PrimaryButton(
            label: 'Diagnose',
            height: 56,
            background: AppColors.brassDeep,
            onTap: phase == _Phase.scanning ? null : _diagnose,
          ),
        ],
      ],
    );
  }

  Widget _analysing() {
    return Column(
      children: [
        const SizedBox(
          width: 28,
          height: 28,
          child: CircularProgressIndicator(strokeWidth: 1.8, color: AppColors.brass),
        ),
        const SizedBox(height: 16),
        Text('Analysing leaf…', style: AppText.serif(size: 20)),
        const SizedBox(height: 6),
        Text('On this device · nothing is uploaded',
            style: AppText.sans(
                size: 11, color: const Color(0xFFA7ADA2), weight: FontWeight.w400)),
      ],
    );
  }

  Widget _resultBlock(ScanResultModel r, List<ParcelChoice> targets) {
    final uncertain = r.isLowConfidence;
    final tone = uncertain
        ? AppColors.amber
        : switch (r.status) {
            ScanStatus.healthy => AppColors.moss,
            ScanStatus.warning => AppColors.amber,
            ScanStatus.danger => AppColors.clay,
          };
    final kicker = uncertain
        ? 'UNCERTAIN'
        : switch (r.status) {
            ScanStatus.healthy => 'NO DISEASE FOUND',
            ScanStatus.warning => 'DETECTED',
            ScanStatus.danger => 'DETECTED — ACT SOON',
          };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.only(top: 18, bottom: 6),
          decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.ink))),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('$kicker — ${r.confidence.toStringAsFixed(0)}% CONFIDENCE',
                  style: AppText.kicker(color: tone, size: 8.5)),
              const SizedBox(height: 8),
              Text(r.disease, style: AppText.serif(size: 28, height: 1.1)),
              const SizedBox(height: 6),
              Text(
                r.crop == null
                    ? 'Crop not declared — weighed against all 67 classes.'
                    : 'Weighed against ${_title(r.crop!)} diseases only.',
                style: AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400),
              ),
            ],
          ),
        ),

        // FR6.6 / ER26: a low score is a guess. Say so, withhold the treatment
        // below, and give the farmer someone to call.
        if (uncertain) ...[
          const SizedBox(height: 14),
          _notice(
            'The model is not sure — ${r.confidence.toStringAsFixed(0)}% is below the '
            '${ScanResultModel.lowConfidenceBelow.toStringAsFixed(0)}% it needs. '
            'Retake the photo in daylight, close to one affected leaf, with the crop '
            'selected above. If it stays uncertain, call the $_helplineName before '
            'spraying anything.',
            AppColors.amber,
            AppColors.amberWash,
          ),
          const SizedBox(height: 10),
          OutlineActionButton(
            label: 'Call $_helplineDisplay',
            height: 48,
            color: AppColors.amber,
            borderColor: AppColors.amber.withOpacity(.45),
            onTap: _callHelpline,
          ),
        ],

        // The one warning this screen exists to give. Crop conditioning
        // renormalises inside the chosen crop, so a wrong crop produces a
        // confident, wrong, unfalsifiable-looking answer.
        if (r.crossesCrop) ...[
          const SizedBox(height: 14),
          _notice(
            'Left to itself the model read this leaf as ${_title(r.openTopCrop!)}, '
            'not ${_title(r.crop!)}. The percentage above is calculated within '
            '${_title(r.crop!)} only. Check the crop before you treat anything.',
            AppColors.clay,
            AppColors.clayWash,
          ),
        ],

        if (r.top5.length > 1) ...[
          const SizedBox(height: 18),
          const Kicker('Other possibilities'),
          const SizedBox(height: 10),
          for (final c in r.top5.skip(1).take(3))
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(c.disease,
                        style: AppText.sans(
                            size: 12.5, color: AppColors.body, weight: FontWeight.w500)),
                  ),
                  Text('${c.confidence.toStringAsFixed(0)}%',
                      style: AppText.sans(size: 12, color: AppColors.faint, weight: FontWeight.w600)),
                ],
              ),
            ),
        ],

        if (r.status != ScanStatus.healthy && !uncertain) ...[
          const SizedBox(height: 22),
          _treatmentBlock(r),
        ],
        if (r.status != ScanStatus.healthy && uncertain) ...[
          const SizedBox(height: 22),
          Text(
            'Treatment is hidden until a clearer photo confirms the disease. '
            'A wrong spray costs money and can harm the crop.',
            style: AppText.sans(size: 12, color: AppColors.muted, weight: FontWeight.w400, height: 1.5),
          ),
        ],

        const SizedBox(height: 14),
        Text(
          _saved
              ? 'Saved to scan history.'
              : 'Not saved — this diagnosis is on this phone only.',
          style: AppText.sans(
              size: 11, color: _saved ? AppColors.faint : AppColors.amber, weight: FontWeight.w500),
        ),

        // ER27: the server's disease agent may already have raised the
        // treatment task and alerted the landowner. Say so, and do not offer a
        // second task for the same disease.
        if (r.agentMessage != null) ...[
          const SizedBox(height: 12),
          _notice(r.agentMessage!, AppColors.forest, AppColors.linen),
        ],

        const SizedBox(height: 16),
        // No treatment task off an uncertain result: it would carry steps for a
        // disease the model could not confirm.
        if (r.status != ScanStatus.healthy && !uncertain && r.agentTaskId == null)
          PrimaryButton(
            label: _parcelId == null ? 'Pick a parcel to open a task' : 'Create treatment task',
            height: 54,
            loading: _taskCreating,
            onTap: _parcelId == null || _taskCreating ? null : _createTask,
          ),
        if (r.status != ScanStatus.healthy && !uncertain && _parcelId == null && targets.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text('A task belongs to a parcel. Scan again with one selected to open one.',
              style: AppText.sans(
                  size: 11, color: AppColors.faint, weight: FontWeight.w400, height: 1.5)),
        ],
        const SizedBox(height: 8),
        OutlineActionButton(
          label: 'Scan again',
          height: 52,
          color: AppColors.forest,
          borderColor: const Color(0xFFCFC7B6),
          onTap: () => setState(() {
            phase = _Phase.idle;
            _result = null;
            _treatment = null;
            _treatmentLoaded = false;
            _imagePath = null;
            _error = null;
            _saved = false;
          }),
        ),
      ],
    );
  }

  /// The cure, step by step — or, when the table has no entry for this disease,
  /// a plain statement that it has none. The latter is the honest option: the
  /// alternative is a made-up chemical name on a leaf the model was
  /// three-quarters sure about.
  Widget _treatmentBlock(ScanResultModel r) {
    if (!_treatmentLoaded) {
      return Text('Looking up treatment…',
          style: AppText.sans(size: 12, color: AppColors.faint, weight: FontWeight.w400));
    }

    final t = _treatment;
    if (t == null) {
      return Container(
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: const BoxDecoration(
          border: Border(
            top: BorderSide(color: AppColors.line),
            bottom: BorderSide(color: AppColors.line),
          ),
        ),
        child: Text(
          'Cropsify does not yet carry treatment guidance for this disease, so '
          'it will not suggest a chemical or a dose. Open a task and have '
          'whoever treats the field record what they applied.',
          style: AppText.sans(
              size: 13, color: AppColors.moss, weight: FontWeight.w400, height: 1.62),
        ),
      );
    }

    final steps = t.steps;
    final hosts = t.sourceHosts;
    return Container(
      padding: const EdgeInsets.only(top: 18),
      decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.ink))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Kicker('Treatment — step by step'),
          const SizedBox(height: 8),
          Text(t.standardName, style: AppText.serif(size: 22, height: 1.15)),
          if (!t.cropSpecific) ...[
            const SizedBox(height: 12),
            _notice(
              'General guidance for this disease group, taken from the '
              '${t.sourceCrop} entry — there is no entry written for '
              '${r.crop == null ? 'this crop' : _title(r.crop!)}. Check product '
              'labels cover your crop before spraying.',
              AppColors.amber,
              AppColors.amberWash,
            ),
          ],
          if (t.mappingNote != null || t.dataNote != null) ...[
            const SizedBox(height: 10),
            Text(
              [t.mappingNote, t.dataNote].whereType<String>().join(' '),
              style: AppText.sans(
                  size: 11.5, color: AppColors.muted, weight: FontWeight.w400, height: 1.55),
            ),
          ],
          if (t.hasDiagnosis) ...[
            const SizedBox(height: 18),
            _diagnosis(t),
          ],
          if (t.hasSafety) ...[
            const SizedBox(height: 14),
            _safetyCard(t),
          ],
          const SizedBox(height: 16),
          for (var i = 0; i < steps.length; i++) _stepRow(i + 1, steps[i]),
          if (hosts.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              'Source: ${hosts.join(' · ')} (record ${t.recordId}).',
              style: AppText.sans(
                  size: 10.5, color: AppColors.faint, weight: FontWeight.w400, height: 1.5),
            ),
          ],
        ],
      ),
    );
  }

  /// FE-2: where it shows, how it travels, what weather favours it — the things
  /// that let a farmer check the model's answer against the field.
  Widget _diagnosis(Treatment t) {
    final rows = <(String, String)>[
      if (t.affectedParts != null) ('Look at', t.affectedParts!),
      if (t.spread != null) ('Spreads by', t.spread!),
      if (t.favourableConditions != null) ('Favoured by', t.favourableConditions!),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Kicker('Diagnosis'),
        const SizedBox(height: 8),
        for (final (label, text) in rows)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 86,
                  child: Text(label,
                      style: AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w600, height: 1.5)),
                ),
                Expanded(
                  child: Text(text,
                      style: AppText.sans(size: 12.5, color: AppColors.body, weight: FontWeight.w400, height: 1.5)),
                ),
              ],
            ),
          ),
      ],
    );
  }

  /// FE-4: protective equipment, re-entry and pre-harvest interval. The two
  /// intervals are label figures, so without a sourced one the card says to read
  /// the label rather than print a number nobody can trace.
  Widget _safetyCard(Treatment t) {
    final style = AppText.sans(size: 12, color: AppColors.clay, weight: FontWeight.w500, height: 1.55);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.clayWash,
        border: Border.all(color: AppColors.clay.withOpacity(.35)),
        borderRadius: context.corners.br,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Kicker('Safety before you spray', color: AppColors.clay),
          const SizedBox(height: 8),
          if (t.ppe != null) Text('Wear: ${t.ppe}.', style: style),
          const SizedBox(height: 4),
          Text(
            t.reentryHours == null
                ? 'Re-entry: keep people out of the sprayed area for the time on the product label.'
                : 'Re-entry: keep people out for ${t.reentryHours} hours after spraying.',
            style: style,
          ),
          const SizedBox(height: 4),
          Text(
            t.phiDays == null
                ? 'Harvest: wait the pre-harvest interval (PHI) printed on the label before picking or grazing.'
                : 'Harvest: wait ${t.phiDays} days after the last spray (pre-harvest interval).',
            style: style,
          ),
        ],
      ),
    );
  }

  Widget _stepRow(int n, TreatmentStep step) {
    final bodyStyle =
        AppText.sans(size: 12.5, color: AppColors.body, weight: FontWeight.w400, height: 1.55);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 26,
            height: 26,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              border: Border.all(color: AppColors.brass),
              borderRadius: BorderRadius.circular(13),
            ),
            child: Text('$n',
                style: AppText.sans(size: 12, color: AppColors.brassDeep, weight: FontWeight.w700)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 3),
                Text(step.title,
                    style: AppText.sans(size: 13.5, color: AppColors.ink, weight: FontWeight.w600)),
                if (step.body != null) ...[
                  const SizedBox(height: 4),
                  Text(step.body!, style: bodyStyle),
                ],
                for (final p in step.points)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('•  ', style: bodyStyle),
                        Expanded(child: Text(p, style: bodyStyle)),
                      ],
                    ),
                  ),
                if (step.warning != null) ...[
                  const SizedBox(height: 6),
                  Text(step.warning!,
                      style: AppText.sans(
                          size: 11.5, color: AppColors.clay, weight: FontWeight.w600, height: 1.5)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _callHelpline() async {
    var opened = false;
    try {
      opened = await launchUrl(Uri(scheme: 'tel', path: _helplineDial));
    } catch (_) {
      opened = false;
    }
    if (!opened && mounted) showToast(context, 'No phone app found — dial $_helplineDisplay');
  }

  Widget _notice(String text, Color ink, Color wash) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: wash,
        border: Border.all(color: ink.withOpacity(.35)),
        borderRadius: context.corners.br,
      ),
      child: Text(text,
          style: AppText.sans(size: 12, color: ink, weight: FontWeight.w500, height: 1.55)),
    );
  }

  Widget _chip(String label, bool on, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: on ? AppColors.brassWash : Colors.transparent,
          border: Border.all(color: on ? AppColors.brass : AppColors.line),
          borderRadius: context.corners.br,
        ),
        child: Text(label,
            style: AppText.sans(
                size: 12,
                color: on ? AppColors.brassDeep : AppColors.muted,
                weight: FontWeight.w600)),
      ),
    );
  }

  String _title(String raw) =>
      raw.isEmpty ? raw : raw[0].toUpperCase() + raw.substring(1);
}
