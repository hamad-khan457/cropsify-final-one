import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/services.dart' show rootBundle;
import 'package:image/image.dart' as img;
import 'package:tflite_flutter/tflite_flutter.dart';

import '../models/scan_result_model.dart';

const _modelAsset = 'assets/ml/cropsify_disease_b3_fp16.tflite';
const _labelAsset = 'assets/ml/label.json';

/// Danger-severity keywords for the crop__disease label taxonomy.
/// Anything not matched (and not "healthy") falls back to "warning".
const _dangerKeywords = [
  'blight', 'blast', 'virus', 'mosaic', 'greening',
  'wilt', 'rot', 'smut', 'canker', 'tungro', 'dieback',
];

/// The model could not be loaded. Carries a message a person can act on — the
/// weights are gitignored inside `cropsify/assets/ml/` (they live once in
/// `ml/model/`), so "file not found" here is a setup step, not a bug.
class DiseaseModelUnavailable implements Exception {
  final String message;
  const DiseaseModelUnavailable(this.message);
  @override
  String toString() => message;
}

/// The photo does not look like a crop leaf, so no diagnosis is given.
///
/// The model only knows 67 crop-disease classes and has no "not a plant"
/// answer: a photo of a cup still comes back as its nearest disease. This is
/// raised instead, before that meaningless label can reach the farmer.
class NotACropPhoto implements Exception {
  const NotACropPhoto();
  @override
  String toString() => 'The photo does not look like a crop leaf.';
}

/// Below this share of plant-coloured pixels the photo is treated as not a
/// leaf. Diseased leaves keep plenty of green or yellow-brown tissue around the
/// lesions, so a real leaf photo sits far above it; a desk, a wall, a face or a
/// screen sits below.
const _minPlantPixelShare = 0.15;

/// On-device disease detection (FR6.1–FR6.3).
///
/// Inference runs on the phone. That is not an optimisation — a leaf photo is
/// around 2 MB and rural connectivity is the constraint the SRS names, so the
/// API only records the result the phone already computed.
///
/// Two accuracy numbers come out of `label.json` and both matter to the UI: the
/// model is [openAccuracy] accurate over all 67 classes, and
/// [cropConditionedAccuracy] when told which crop it is looking at. That gap is
/// why [predict] takes a `crop`, and why the screen asks for one instead of
/// quietly guessing.
class DiseaseDetectionService {
  static final DiseaseDetectionService _instance = DiseaseDetectionService._();
  DiseaseDetectionService._();
  factory DiseaseDetectionService() => _instance;

  Interpreter? _interpreter;
  IsolateInterpreter? _isolateInterpreter;
  List<String>? _classes;
  Map<String, List<int>>? _cropMask;
  List<String>? _crops;
  int _inputSize = 300;
  double? _openAccuracy;
  double? _cropConditionedAccuracy;

  /// Guards against two screens calling [init] at once — loading a 21 MB model
  /// twice in parallel leaks the first interpreter.
  Future<void>? _loading;

  bool get isReady => _isolateInterpreter != null;

  List<String> get availableCrops => List.unmodifiable(_crops ?? const []);

  /// Field accuracy across all classes, when the crop is unknown.
  double? get openAccuracy => _openAccuracy;

  /// Field accuracy when the crop is given — materially higher, which is why
  /// the screen asks for it.
  double? get cropConditionedAccuracy => _cropConditionedAccuracy;

  /// Loads the model and label metadata once. Safe to call repeatedly and from
  /// more than one screen.
  Future<void> init() {
    if (isReady) return Future.value();
    return _loading ??= _load()..whenComplete(() => _loading = null);
  }

  Future<void> _load() async {
    // Labels first: they are 3 KB and tell us the input size the weights want.
    final Map<String, dynamic> labelJson;
    try {
      labelJson =
          jsonDecode(await rootBundle.loadString(_labelAsset)) as Map<String, dynamic>;
    } catch (_) {
      throw const DiseaseModelUnavailable(
        'Disease model labels are missing from the app bundle. Reinstall the app.',
      );
    }

    _classes = (labelJson['classes'] as List).cast<String>();
    _crops = (labelJson['crops'] as List).cast<String>();
    _inputSize = labelJson['input_size'] as int? ?? 300;
    _cropMask = (labelJson['crop_mask'] as Map<String, dynamic>).map(
      (crop, indices) => MapEntry(crop, (indices as List).cast<int>()),
    );

    final metrics = labelJson['metrics'] as Map<String, dynamic>?;
    _openAccuracy = (metrics?['field_accuracy_open'] as num?)?.toDouble();
    _cropConditionedAccuracy =
        (metrics?['field_accuracy_crop_conditioned'] as num?)?.toDouble();

    try {
      final interpreter = await Interpreter.fromAsset(_modelAsset);
      _interpreter = interpreter;
      _isolateInterpreter =
          await IsolateInterpreter.create(address: interpreter.address);
    } catch (e) {
      // The weights are gitignored inside the Flutter package on purpose, so a
      // fresh clone lands here. Name the fix rather than the stack trace.
      throw DiseaseModelUnavailable(
        'The disease model is not in this build. Copy it in and rebuild:\n'
        'cp ml/model/cropsify_disease_b3_fp16.tflite cropsify/assets/ml/\n($e)',
      );
    }
  }

  /// Classifies the photo at [imagePath].
  ///
  /// When [crop] is one of [availableCrops], only that crop's classes compete
  /// and the scores are renormalised across them. That is the accurate mode, but
  /// it can also make a wrong answer look certain — so the result reports
  /// [ScanResultModel.openTopCrop] when the unconstrained model actually
  /// favoured a different crop, and the screen says so.
  Future<ScanResultModel> predict(String imagePath, {String? crop}) async {
    if (!isReady) await init();

    final classes = _classes!;
    // Decoding a 12 MP photo and building 270k floats takes long enough to drop
    // frames, so it happens off the UI isolate. Inference itself is already off
    // it via IsolateInterpreter.
    final prepared = await _prepareInputInIsolate(imagePath, _inputSize);
    if (prepared.plantShare < _minPlantPixelShare) throw const NotACropPhoto();
    final input = prepared.input;
    final output = [List.filled(classes.length, 0.0)];

    await _isolateInterpreter!.run(input, output);

    final probs = _normalizeProbabilities(output[0]);

    final masked = crop != null && (_cropMask?.containsKey(crop) ?? false);
    final candidateIndices =
        masked ? _cropMask![crop]! : List.generate(classes.length, (i) => i);

    final denom = candidateIndices.fold<double>(0, (sum, i) => sum + probs[i]);
    final ranked = candidateIndices
        .map((i) => MapEntry(i, denom > 0 ? probs[i] / denom : 0.0))
        .toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    final top5 = ranked.take(5).map((e) {
      final raw = classes[e.key];
      return ScanCandidate(
        disease: _formatLabel(raw),
        rawLabel: raw,
        confidence: double.parse((e.value * 100).toStringAsFixed(1)),
        status: _classifyStatus(raw),
      );
    }).toList();

    // What the model thought before the crop was imposed. Reported only when it
    // disagrees about the crop itself: renormalising inside one crop's classes
    // hides that disagreement completely, and a 95% wheat answer on a photo the
    // model reads as rice is exactly the case a farmer must not spray on.
    String? openTopCrop;
    if (masked) {
      var best = 0;
      for (var i = 1; i < probs.length; i++) {
        if (probs[i] > probs[best]) best = i;
      }
      final bestCrop = classes[best].split('__').first;
      if (bestCrop != crop) openTopCrop = bestCrop;
    }

    final top1 = top5.first;
    return ScanResultModel(
      disease: top1.disease,
      rawLabel: top1.rawLabel,
      confidence: top1.confidence,
      status: top1.status,
      crop: crop,
      top5: top5,
      scanTime: DateTime.now(),
      openTopCrop: openTopCrop,
    );
  }

  List<double> _normalizeProbabilities(List<double> raw) {
    final sum = raw.fold<double>(0, (a, b) => a + b);
    final looksNormalized =
        sum > 0.98 && sum < 1.02 && raw.every((v) => v >= -0.001 && v <= 1.001);
    if (looksNormalized) return raw;

    final maxVal = raw.reduce(math.max);
    final exps = raw.map((v) => math.exp(v - maxVal)).toList();
    final expSum = exps.fold<double>(0, (a, b) => a + b);
    return exps.map((v) => v / expSum).toList();
  }

  String _formatLabel(String raw) {
    final words = raw
        .split('__')
        .join(' ')
        .replaceAll('_', ' ')
        .split(' ')
        .where((w) => w.isNotEmpty)
        .map((w) => w[0].toUpperCase() + w.substring(1).toLowerCase());
    return words.join(' ');
  }

  ScanStatus _classifyStatus(String raw) {
    final lo = raw.toLowerCase();
    if (lo.contains('healthy')) return ScanStatus.healthy;
    if (_dangerKeywords.any((k) => lo.contains(k))) return ScanStatus.danger;
    return ScanStatus.warning;
  }

  /// Frees the interpreter. Called on sign-out — the model is tens of megabytes
  /// resident and a signed-out app has no use for it.
  Future<void> dispose() async {
    await _isolateInterpreter?.close();
    _interpreter?.close();
    _isolateInterpreter = null;
    _interpreter = null;
  }
}

/// Builds the closure for [Isolate.run] outside any instance method.
///
/// A closure written inside [DiseaseDetectionService.predict] shares that
/// method's context, which holds `this` — and `this` holds the
/// [IsolateInterpreter] and its `ReceivePort`, which cannot cross isolates.
/// Created here, the closure captures only the path and the size.
Future<({List<List<List<List<double>>>> input, double plantShare})> _prepareInputInIsolate(
        String imagePath, int inputSize) =>
    Isolate.run(() => _prepareInput(imagePath, inputSize));

/// True for a pixel whose colour a leaf can have: green through yellow and
/// brown (hue 25–170°), with enough colour that it is not grey, white or black.
/// Blue, red, pink, purple and neutral surfaces fall outside it.
bool _isPlantColoured(num r, num g, num b) {
  final rf = r / 255, gf = g / 255, bf = b / 255;
  final maxC = math.max(rf, math.max(gf, bf));
  final minC = math.min(rf, math.min(gf, bf));
  final delta = maxC - minC;
  if (maxC < 0.12 || delta / maxC < 0.20) return false;
  double hue;
  if (maxC == rf) {
    hue = 60 * (((gf - bf) / delta) % 6);
  } else if (maxC == gf) {
    hue = 60 * (((bf - rf) / delta) + 2);
  } else {
    hue = 60 * (((rf - gf) / delta) + 4);
  }
  return hue >= 25 && hue <= 170;
}

/// Top-level so it can run in an isolate: a closure capturing `this` could not.
///
/// EXIF rotation is baked into the pixels before the resize — camera photos
/// routinely carry it, and a sideways leaf is a different image to the model.
/// Also returns the share of plant-coloured pixels, for [NotACropPhoto].
({List<List<List<List<double>>>> input, double plantShare}) _prepareInput(
    String imagePath, int inputSize) {
  final bytes = File(imagePath).readAsBytesSync();
  var decoded = img.decodeImage(bytes);
  if (decoded == null) {
    throw const FormatException('That file is not an image the app can read.');
  }

  decoded = img.bakeOrientation(decoded);
  final resized = img.copyResize(decoded, width: inputSize, height: inputSize);

  // [0,255] float32, no normalization — per label.json's explicit instruction.
  var plant = 0;
  final input = [
    List.generate(
      inputSize,
      (y) => List.generate(inputSize, (x) {
        final p = resized.getPixel(x, y);
        if (_isPlantColoured(p.r, p.g, p.b)) plant++;
        return [p.r.toDouble(), p.g.toDouble(), p.b.toDouble()];
      }),
    ),
  ];
  return (input: input, plantShare: plant / (inputSize * inputSize));
}
