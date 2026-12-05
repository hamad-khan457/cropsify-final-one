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
import '../manager_theme.dart';
import '../widgets/common.dart' show showToast;
import '../widgets/manager_ui.dart';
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
      // The technical cause is for the developer's console, not the farmer.
      debugPrint('Disease model failed to load: $e');
      if (mounted) {
        setState(() => _modelError =
            'The crop scanner could not start on this phone. Close the app, open it again and retry.');
      }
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
      debugPrint('Image picker failed: $e');
      if (mounted) {
        setState(() => _error = 'Could not open the camera or gallery. Allow Cropsify to use the '
            'camera and photos in your phone settings, then try again.');
      }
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
    } on NotACropPhoto {
      if (mounted) {
        setState(() {
          _error = 'This photo does not look like a crop leaf. Take a close photo of one '
              'leaf in daylight, filling most of the frame, and try again.';
          phase = _Phase.idle;
        });
      }
      return;
    } catch (e) {
      debugPrint('Scan failed: $e');
      if (mounted) {
        setState(() {
          _error = 'Could not read that photo. Please take a new photo, or choose a '
              'different one from the gallery.';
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
      debugPrint('Scan save failed: ${e.message}');
      if (mounted) {
        setState(() => _error = e.isNetwork
            ? 'Diagnosis done, but it was not saved to history because there is no '
                'connection. The result above is still correct.'
            : 'Diagnosis done, but it could not be saved to history. The result above '
                'is still correct.');
      }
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

    return MPage(
      title: 'Disease scan',
      actions: [
        if (app.isAuthenticated)
          MIconButton(
            icon: Icons.history,
            tooltip: 'Past scans',
            onTap: () {
              final parcel = targets.where((t) => t.id == _parcelId).firstOrNull;
              Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => ScanHistoryScreen(parcelId: parcel?.id, parcelName: parcel?.name),
              ));
            },
          ),
      ],
      children: [
        _preview(),
        if (_modelError != null) _modelUnavailable(),
        if (_modelError == null) ...[
          if (phase != _Phase.result) ...[
            Row(
              children: [
                Expanded(
                  child: MPrimaryButton(
                    label: _imagePath == null ? 'Camera' : 'Retake',
                    icon: Icons.photo_camera_outlined,
                    onTap: phase == _Phase.scanning ? null : () => _pick(ImageSource.camera),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: MSecondaryButton(
                    label: 'Gallery',
                    icon: Icons.photo_library_outlined,
                    onTap: phase == _Phase.scanning ? null : () => _pick(ImageSource.gallery),
                  ),
                ),
              ],
            ),
            MCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _cropPicker(app),
                  if (targets.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    _parcelPicker(targets),
                  ],
                  if (_imagePath != null) ...[
                    const SizedBox(height: 16),
                    MPrimaryButton(
                      label: 'Diagnose',
                      icon: Icons.auto_awesome,
                      loading: phase == _Phase.scanning,
                      onTap: phase == _Phase.scanning ? null : _diagnose,
                    ),
                  ],
                ],
              ),
            ),
          ],
          if (phase == _Phase.scanning) _analysing(),
          if (phase == _Phase.result && _result != null) _resultBlock(_result!, targets),
        ],
        if (_error != null) MBanner(_error!, kind: MBannerKind.error),
      ],
    );
  }

  // ── Pieces ──────────────────────────────────────────────────────────────────

  /// The camera frame: the photo once there is one, else a dark panel with
  /// corner guides and a leaf outline showing how to frame the shot.
  Widget _preview() {
    return ClipRRect(
      borderRadius: MShape.r(28),
      child: SizedBox(
        height: 300,
        child: _imagePath != null
            ? Image.file(File(_imagePath!), fit: BoxFit.cover, width: double.infinity,
                // A file that vanished between picking and building (a temp
                // camera file the OS cleaned up) must not take the screen down.
                errorBuilder: (_, __, ___) => const ColoredBox(
                      color: Color(0xFF1D3A28),
                      child: Center(child: Icon(Icons.broken_image_outlined, size: 44, color: Color(0xFF8FC4A0))),
                    ))
            : ColoredBox(
                color: const Color(0xFF1D3A28),
                child: Stack(
                  children: [
                    const Positioned(top: 40, left: 60, child: _Corner(top: true, left: true)),
                    const Positioned(top: 40, right: 60, child: _Corner(top: true, left: false)),
                    const Positioned(bottom: 70, left: 60, child: _Corner(top: false, left: true)),
                    const Positioned(bottom: 70, right: 60, child: _Corner(top: false, left: false)),
                    const Align(
                      alignment: Alignment(0, -.2),
                      child: Icon(Icons.eco_outlined, size: 96, color: Color(0xFF8FC4A0)),
                    ),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 22,
                      child: Text('Fit one leaf inside the frame, in daylight',
                          textAlign: TextAlign.center,
                          style: MText.secondary(color: const Color(0xFFE3F0E6)).copyWith(fontSize: 14)),
                    ),
                  ],
                ),
              ),
      ),
    );
  }

  Widget _modelUnavailable() {
    return MCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const MPill('Model unavailable', tone: MTone.clay),
          const SizedBox(height: 10),
          Text('Scanning is off on this build.', style: MText.cardTitle()),
          const SizedBox(height: 6),
          Text(_modelError!, style: MText.secondary()),
        ],
      ),
    );
  }

  Widget _cropPicker(AppState app) {
    final crops = app.diseaseCrops;
    final open = app.diseaseOpenAccuracy;
    final conditioned = app.diseaseCropAccuracy;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Stated, not buried: the crop is the single biggest lever the user has
        // over whether the answer is right.
        Text.rich(TextSpan(
          text: 'Crop',
          style: MText.label(color: MColors.body),
          children: [
            TextSpan(
              text: open == null || conditioned == null
                  ? ' · makes the result more accurate'
                  : ' · lifts accuracy from ${(open * 100).round()}% to ${(conditioned * 100).round()}%',
              style: MText.secondary(),
            ),
          ],
        )),
        const SizedBox(height: 8),
        if (crops.isEmpty)
          Text('Loading the model…', style: MText.secondary())
        else
          _chipRow([
            for (final c in crops)
              MChoiceChip(label: _title(c), selected: _crop == c, onTap: () => setState(() => _crop = c)),
            // Allowed, but it is the weaker mode and the line above says why.
            MChoiceChip(label: 'Not sure', selected: _crop == null, onTap: () => setState(() => _crop = null)),
          ]),
      ],
    );
  }

  Widget _parcelPicker(List<ParcelChoice> targets) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const MFieldLabel('Parcel'),
        const SizedBox(height: 2),
        _chipRow([
          for (final t in targets)
            MChoiceChip(
              label: t.name,
              selected: _parcelId == t.id,
              onTap: () {
                setState(() {
                  _parcelId = t.id;
                  final crop = t.crop?.toLowerCase();
                  final known = context.read<AppState>().diseaseCrops.contains(crop);
                  if (crop != null && known) _crop = crop;
                });
              },
            ),
          MChoiceChip(label: 'No parcel', selected: _parcelId == null, onTap: () => setState(() => _parcelId = null)),
        ]),
        const SizedBox(height: 6),
        Text('A scan on a parcel joins its record and can become a task.',
            style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
      ],
    );
  }

  /// Chips in one line that scrolls sideways, running to the card's edges.
  Widget _chipRow(List<Widget> chips) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      clipBehavior: Clip.none,
      child: Row(
        children: [
          for (final c in chips) ...[c, const SizedBox(width: 8)],
        ],
      ),
    );
  }

  Widget _analysing() {
    return const MEmptyState(
      icon: Icons.autorenew,
      message: 'Checking the leaf… works without internet.',
    );
  }

  Widget _resultBlock(ScanResultModel r, List<ParcelChoice> targets) {
    final uncertain = r.isLowConfidence;
    final (MTone tone, String label, IconData icon) = uncertain
        ? (MTone.amber, 'Uncertain', Icons.help_outline)
        : switch (r.status) {
            ScanStatus.healthy => (MTone.goodSolid, 'No disease found', Icons.check),
            ScanStatus.warning => (const MTone(MColors.barWarn, Colors.white), 'Detected', Icons.warning_amber_rounded),
            ScanStatus.danger => (MTone.warningSolid, 'Detected — act soon', Icons.warning_amber_rounded),
          };
    final barColor = uncertain
        ? MColors.barWarn
        : switch (r.status) {
            ScanStatus.healthy => MColors.barGood,
            ScanStatus.warning => MColors.barWarn,
            ScanStatus.danger => MColors.barOver,
          };
    final border = r.status == ScanStatus.danger && !uncertain ? const Color(0xFFEBC3B9) : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MCard(
          highlight: border,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  MPill(label, tone: tone, icon: icon),
                  const Spacer(),
                  MMeta(_saved ? Icons.check : Icons.cloud_off_outlined,
                      _saved ? 'Saved to history' : 'Not saved yet'),
                ],
              ),
              const SizedBox(height: 12),
              Text(r.disease, style: MText.cardTitle().copyWith(fontSize: 22, height: 1.25)),
              const SizedBox(height: 4),
              Text(
                r.crop == null
                    ? 'Crop not declared — weighed against all 67 classes.'
                    : 'Weighed against ${_title(r.crop!)} diseases only.',
                style: MText.secondary(),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(child: Text('Confidence', style: MText.secondary())),
                  Text('${r.confidence.toStringAsFixed(0)}%', style: MText.body(weight: FontWeight.w600)),
                ],
              ),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: MShape.r(99),
                child: LinearProgressIndicator(
                  value: (r.confidence / 100).clamp(0.0, 1.0),
                  minHeight: 10,
                  backgroundColor: barColor.withOpacity(.15),
                  color: barColor,
                ),
              ),

              // FR6.6 / ER26: a low score is a guess. Say so, withhold the
              // treatment below, and give the farmer someone to call.
              if (uncertain) ...[
                const SizedBox(height: 14),
                MBanner(
                  'The model is not sure — ${r.confidence.toStringAsFixed(0)}% is below the '
                  '${ScanResultModel.lowConfidenceBelow.toStringAsFixed(0)}% it needs. Retake the photo in '
                  'daylight, close to one affected leaf. Treatment is hidden until an expert checks.',
                  kind: MBannerKind.warning,
                ),
                const SizedBox(height: 10),
                MPrimaryButton(label: 'Call $_helplineName · $_helplineDisplay', icon: Icons.call, onTap: _callHelpline),
              ],

              // The one warning this screen exists to give. Crop conditioning
              // renormalises inside the chosen crop, so a wrong crop produces a
              // confident, wrong, unfalsifiable-looking answer.
              if (r.crossesCrop) ...[
                const SizedBox(height: 12),
                MBanner(
                  'This looks like ${_title(r.openTopCrop!)}, not ${_title(r.crop!)}. The percentage is '
                  'calculated within ${_title(r.crop!)} only — check the crop before you treat anything.',
                  kind: MBannerKind.warning,
                ),
              ],

              if (r.top5.length > 1) ...[
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(color: const Color(0xFFF7F8F6), borderRadius: MShape.r(16)),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Other possibilities', style: MText.pill(color: MColors.muted)),
                      for (final c in r.top5.skip(1).take(3))
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Row(
                            children: [
                              Expanded(child: Text(c.disease, style: MText.body().copyWith(fontSize: 14))),
                              Text('${c.confidence.toStringAsFixed(0)}%', style: MText.secondary()),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ],

              if (r.status != ScanStatus.healthy && !uncertain) ...[
                const SizedBox(height: 16),
                _treatmentBlock(r),
              ],

              // ER27: the server's disease agent may already have raised the
              // treatment task and alerted the landowner. Say so, and do not
              // offer a second task for the same disease.
              if (r.agentMessage != null) ...[
                const SizedBox(height: 12),
                MBanner(r.agentMessage!, kind: MBannerKind.success, icon: Icons.auto_awesome),
              ],

              // No treatment task off an uncertain result: it would carry steps
              // for a disease the model could not confirm.
              if (r.status != ScanStatus.healthy && !uncertain && r.agentTaskId == null) ...[
                const SizedBox(height: 16),
                MPrimaryButton(
                  label: _parcelId == null ? 'Pick a parcel to open a task' : 'Create treatment task',
                  icon: Icons.add,
                  loading: _taskCreating,
                  onTap: _parcelId == null || _taskCreating ? null : _createTask,
                ),
                if (_parcelId == null && targets.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text('A task belongs to a parcel. Scan again with one selected to open one.',
                      style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
                ],
              ],
            ],
          ),
        ),
        mGap,
        MSecondaryButton(
          label: 'Scan again',
          icon: Icons.refresh,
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
    if (!_treatmentLoaded) return Text('Looking up treatment…', style: MText.secondary());

    final t = _treatment;
    if (t == null) {
      return const MBanner(
        'Cropsify does not yet carry treatment guidance for this disease, so it will not suggest a '
        'chemical or a dose. Open a task and have whoever treats the field record what they applied.',
      );
    }

    final steps = t.steps;
    final hosts = t.sourceHosts;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Treatment', style: MText.body(weight: FontWeight.w600).copyWith(fontSize: 16)),
        Text(t.standardName, style: MText.secondary()),
        if (!t.cropSpecific) ...[
          const SizedBox(height: 10),
          MBanner(
            'General guidance for this disease group, from the ${t.sourceCrop} entry — there is none written '
            'for ${r.crop == null ? 'this crop' : _title(r.crop!)}. Check product labels cover your crop.',
            kind: MBannerKind.warning,
          ),
        ],
        if (t.mappingNote != null || t.dataNote != null) ...[
          const SizedBox(height: 8),
          Text([t.mappingNote, t.dataNote].whereType<String>().join(' '), style: MText.secondary()),
        ],
        if (t.hasDiagnosis) ...[
          const SizedBox(height: 12),
          _diagnosis(t),
        ],
        if (t.hasSafety) ...[
          const SizedBox(height: 12),
          _safetyCard(t),
        ],
        const SizedBox(height: 12),
        for (var i = 0; i < steps.length; i++) _stepRow(i + 1, steps[i]),
        if (hosts.isNotEmpty)
          Text('Source: ${hosts.join(' · ')} (record ${t.recordId}).',
              style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
      ],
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
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(color: const Color(0xFFF7F8F6), borderRadius: MShape.r(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (label, text) in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 92, child: Text(label, style: MText.secondary(weight: FontWeight.w500))),
                  Expanded(child: Text(text, style: MText.secondary(color: MColors.body))),
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// FE-4: protective equipment, re-entry and pre-harvest interval. The two
  /// intervals are label figures, so without a sourced one the card says to read
  /// the label rather than print a number nobody can trace.
  Widget _safetyCard(Treatment t) {
    final lines = [
      if (t.ppe != null) 'Wear: ${t.ppe}.',
      t.reentryHours == null
          ? 'Re-entry: keep people out of the sprayed area for the time on the product label.'
          : 'Re-entry: keep people out for ${t.reentryHours} hours after spraying.',
      t.phiDays == null
          ? 'Harvest: wait the pre-harvest interval (PHI) printed on the label before picking or grazing.'
          : 'Harvest: wait ${t.phiDays} days after the last spray (pre-harvest interval).',
    ];
    return MBanner('Safety before you spray\n${lines.join('\n')}',
        kind: MBannerKind.error, icon: Icons.health_and_safety_outlined);
  }

  Widget _stepRow(int n, TreatmentStep step) {
    final bodyStyle = MText.body(color: MColors.body).copyWith(fontSize: 14);
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 26,
            height: 26,
            alignment: Alignment.center,
            decoration: const BoxDecoration(color: MColors.clayWash, shape: BoxShape.circle),
            child: Text('$n', style: MText.secondary(color: MColors.clay, weight: FontWeight.w600)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 3),
                Text(step.title, style: MText.body(weight: FontWeight.w600).copyWith(fontSize: 14)),
                if (step.body != null) ...[
                  const SizedBox(height: 2),
                  Text(step.body!, style: bodyStyle),
                ],
                for (final p in step.points)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('•  ', style: bodyStyle),
                        Expanded(child: Text(p, style: bodyStyle)),
                      ],
                    ),
                  ),
                if (step.warning != null) ...[
                  const SizedBox(height: 4),
                  Text(step.warning!, style: MText.secondary(color: MColors.clay, weight: FontWeight.w600)),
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

  String _title(String raw) => raw.isEmpty ? raw : raw[0].toUpperCase() + raw.substring(1);
}

/// One white corner of the framing guide.
class _Corner extends StatelessWidget {
  final bool top;
  final bool left;
  const _Corner({required this.top, required this.left});

  @override
  Widget build(BuildContext context) {
    const side = BorderSide(color: Colors.white, width: 4);
    return Container(
      width: 34,
      height: 34,
      decoration: BoxDecoration(
        border: Border(
          top: top ? side : BorderSide.none,
          bottom: top ? BorderSide.none : side,
          left: left ? side : BorderSide.none,
          right: left ? BorderSide.none : side,
        ),
        borderRadius: BorderRadius.only(
          topLeft: top && left ? const Radius.circular(14) : Radius.zero,
          topRight: top && !left ? const Radius.circular(14) : Radius.zero,
          bottomLeft: !top && left ? const Radius.circular(14) : Radius.zero,
          bottomRight: !top && !left ? const Radius.circular(14) : Radius.zero,
        ),
      ),
    );
  }
}
