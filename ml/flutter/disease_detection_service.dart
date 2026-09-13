import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart' show rootBundle;
import 'package:image/image.dart' as img;
import 'package:tflite_flutter/tflite_flutter.dart';

import '../models/scan_result_model.dart';

const _modelAsset = 'assets/ml/cropsify_disease_b3_fp16.tflite';
const _labelAsset = 'assets/ml/label.json';

/// Danger-severity keywords for the new crop__disease label taxonomy.
/// Anything not matched (and not "healthy") falls back to "warning".
const _dangerKeywords = [
  'blight', 'blast', 'virus', 'mosaic', 'greening',
  'wilt', 'rot', 'smut', 'canker', 'tungro', 'dieback',
];

class DiseaseDetectionService {
  static final DiseaseDetectionService _instance = DiseaseDetectionService._();
  DiseaseDetectionService._();
  factory DiseaseDetectionService() => _instance;

  Interpreter?        _interpreter;
  IsolateInterpreter?  _isolateInterpreter;
  List<String>?        _classes;
  Map<String, List<int>>? _cropMask;
  List<String>?        _crops;
  int                   _inputSize = 300;

  bool get isReady => _isolateInterpreter != null;

  /// Loads the model + label metadata once. Safe to call multiple times.
  Future<void> init() async {
    if (isReady) return;

    final interpreter = await Interpreter.fromAsset(_modelAsset);
    _interpreter = interpreter;
    _isolateInterpreter = await IsolateInterpreter.create(address: interpreter.address);

    final labelJson = jsonDecode(await rootBundle.loadString(_labelAsset)) as Map<String, dynamic>;
    _classes    = (labelJson['classes'] as List).cast<String>();
    _crops      = (labelJson['crops']   as List).cast<String>();
    _inputSize  = labelJson['input_size'] as int? ?? 300;
    _cropMask   = (labelJson['crop_mask'] as Map<String, dynamic>).map(
      (crop, indices) => MapEntry(crop, (indices as List).cast<int>()),
    );
  }

  List<String> get availableCrops => List.unmodifiable(_crops ?? const []);

  Future<ScanResultModel> predict(String imagePath, {String? crop}) async {
    if (!isReady) await init();

    final classes  = _classes!;
    final input    = await _prepareInput(imagePath);
    final output   = [List.filled(classes.length, 0.0)];

    await _isolateInterpreter!.run(input, output);

    final probs = _normalizeProbabilities(output[0]);

    final candidateIndices = (crop != null && (_cropMask?.containsKey(crop) ?? false))
        ? _cropMask![crop]!
        : List.generate(classes.length, (i) => i);

    final denom = candidateIndices.fold<double>(0, (sum, i) => sum + probs[i]);
    final ranked = candidateIndices
        .map((i) => MapEntry(i, denom > 0 ? probs[i] / denom : 0.0))
        .toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    final top5 = ranked.take(5).map((e) {
      final raw = classes[e.key];
      return ScanCandidate(
        disease:    _formatLabel(raw),
        rawLabel:   raw,
        confidence: double.parse((e.value * 100).toStringAsFixed(1)),
        status:     _classifyStatus(raw),
      );
    }).toList();

    final top1 = top5.first;
    return ScanResultModel(
      disease:    top1.disease,
      rawLabel:   top1.rawLabel,
      confidence: top1.confidence,
      status:     top1.status,
      crop:       crop,
      top5:       top5,
      scanTime:   DateTime.now(),
    );
  }

  Future<List<List<List<List<double>>>>> _prepareInput(String imagePath) async {
    final bytes = await File(imagePath).readAsBytes();
    var decoded = img.decodeImage(bytes);
    if (decoded == null) {
      throw const FormatException('Could not decode image for detection.');
    }

    // Camera photos often carry EXIF rotation — bake it into the pixels
    // before resizing, otherwise sideways/upside-down leaves get fed to the model.
    decoded = img.bakeOrientation(decoded);

    final resized = img.copyResize(decoded, width: _inputSize, height: _inputSize);

    // [0,255] float32, no normalization — per label.json's explicit instruction.
    return [
      List.generate(_inputSize, (y) => List.generate(_inputSize, (x) {
            final p = resized.getPixel(x, y);
            return [p.r.toDouble(), p.g.toDouble(), p.b.toDouble()];
          })),
    ];
  }

  List<double> _normalizeProbabilities(List<double> raw) {
    final sum = raw.fold<double>(0, (a, b) => a + b);
    final looksNormalized = sum > 0.98 && sum < 1.02 && raw.every((v) => v >= -0.001 && v <= 1.001);
    if (looksNormalized) return raw;

    final maxVal = raw.reduce(math.max);
    final exps   = raw.map((v) => math.exp(v - maxVal)).toList();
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

  Future<void> dispose() async {
    await _isolateInterpreter?.close();
    _interpreter?.close();
    _isolateInterpreter = null;
    _interpreter = null;
  }
}
