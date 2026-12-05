import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/ml/disease_detection_service.dart';
import '../data/models/scan_result_model.dart';
import '../l10n/app_localizations.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import '../theme.dart' show AppText;

/// A plant photo attached to a chat question (SRS M9 FE-1).
///
/// The photo is diagnosed on this phone by the same disease model as the Scan
/// screen and recorded as a scan; the question then carries that scan's id, and
/// the assistant explains the result from the knowledge base. The image itself
/// never leaves the phone, and no second AI model is involved.
class ChatPhoto {
  final String path;
  final ScanResultModel scan;
  const ChatPhoto({required this.path, required this.scan});

  /// "Leaf rust · 88%", with a note when the model is unsure.
  String label(AppLocalizations l) {
    final pct = '${scan.confidence.round()}%';
    return scan.isLowConfidence
        ? '${scan.disease} · $pct (${l.chatPhotoUnsure})'
        : '${scan.disease} · $pct';
  }

  /// Said when the chosen crop narrowed the model away from what the leaf looked
  /// like: crop conditioning can turn a wrong crop into a confident wrong answer.
  String? cropWarning(AppLocalizations l) =>
      scan.crossesCrop ? l.chatPhotoOtherCrop(scan.openTopCrop!) : null;
}

/// Opens the attach sheet. Resolves to the diagnosed, recorded photo, or null if
/// the user closed the sheet.
Future<ChatPhoto?> pickChatPhoto(BuildContext context) => showModalBottomSheet<ChatPhoto>(
      context: context,
      isScrollControlled: true,
      backgroundColor: MColors.page,
      builder: (_) => const _ChatPhotoSheet(),
    );

/// The paperclip beside the chat's text field.
class ChatPhotoButton extends StatelessWidget {
  final VoidCallback? onTap;
  const ChatPhotoButton({super.key, this.onTap});

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: AppLocalizations.of(context).chatPhotoAttach,
        onPressed: onTap,
        icon: const Icon(Icons.add_a_photo_outlined, size: 20, color: MColors.forest),
      );
}

/// The attached photo above the text field, before it is sent.
class ChatPhotoPreview extends StatelessWidget {
  final ChatPhoto photo;
  final VoidCallback onRemove;
  const ChatPhotoPreview({super.key, required this.photo, required this.onRemove});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: MColors.card,
        border: Border.all(color: MColors.line),
        borderRadius: MShape.r(MShape.field),
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: MShape.r(10),
            child: Image.file(File(photo.path), width: 48, height: 48, fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => const SizedBox(width: 48, height: 48)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(photo.label(l),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: MText.body(color: photo.scan.isLowConfidence ? MColors.clay : MColors.ink, weight: FontWeight.w500).copyWith(fontSize: 13.0)),
                if (photo.cropWarning(l) != null)
                  Text(photo.cropWarning(l)!,
                      style: MText.body(color: MColors.clay, weight: FontWeight.w400).copyWith(fontSize: 11.5)),
              ],
            ),
          ),
          IconButton(
            tooltip: l.chatPhotoRemove,
            onPressed: onRemove,
            icon: const Icon(Icons.close, size: 18, color: MColors.muted),
          ),
        ],
      ),
    );
  }
}

class _ChatPhotoSheet extends StatefulWidget {
  const _ChatPhotoSheet();
  @override
  State<_ChatPhotoSheet> createState() => _ChatPhotoSheetState();
}

class _ChatPhotoSheetState extends State<_ChatPhotoSheet> {
  final _picker = ImagePicker();
  String? _crop;
  bool _busy = false;
  String? _error;
  bool _modelReady = false;

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  /// Load the model before the photo is taken, so a missing model is said at once.
  Future<void> _prepare() async {
    try {
      await context.read<AppState>().prepareDetector();
      if (mounted) setState(() => _modelReady = true);
    } on DiseaseModelUnavailable catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = AppLocalizations.of(context).chatPhotoUnreadable);
    }
  }

  Future<void> _take(ImageSource source) async {
    final l = AppLocalizations.of(context);
    final app = context.read<AppState>();
    XFile? file;
    try {
      // The model reads 300 px; 1600 keeps the decode fast on a mid-range phone.
      file = await _picker.pickImage(source: source, maxWidth: 1600, imageQuality: 90);
    } catch (_) {
      if (mounted) setState(() => _error = l.chatPhotoNoCamera);
      return;
    }
    if (file == null || !mounted) return;
    setState(() { _busy = true; _error = null; });

    ScanResultModel result;
    try {
      result = await app.diagnose(file.path, crop: _crop);
    } on DiseaseModelUnavailable catch (e) {
      if (mounted) setState(() { _busy = false; _error = e.message; });
      return;
    } catch (_) {
      if (mounted) setState(() { _busy = false; _error = l.chatPhotoUnreadable; });
      return;
    }
    // The assistant reads the scan from the server, so it must be recorded first.
    try {
      final saved = await app.recordScan(result);
      if (!mounted) return;
      Navigator.of(context).pop(ChatPhoto(path: file.path, scan: saved));
    } on AppException {
      if (mounted) setState(() { _busy = false; _error = l.chatPhotoNotSaved; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final app = context.watch<AppState>();
    final rtl = app.lang == 'ur';
    final crops = app.diseaseCrops;
    String title(String c) => c.isEmpty ? c : '${c[0].toUpperCase()}${c.substring(1)}';

    Widget chip(String label, bool on, VoidCallback tap) => ChoiceChip(
          label: Text(label, style: MText.body(color: on ? Colors.white : MColors.ink, weight: FontWeight.w500).copyWith(fontSize: 12.5)),
          selected: on,
          onSelected: _busy ? null : (_) => tap(),
          selectedColor: MColors.forest,
          backgroundColor: MColors.card,
          showCheckmark: false,
          side: const BorderSide(color: MColors.line),
        );

    return Padding(
        padding: const EdgeInsets.fromLTRB(22, 22, 22, 26),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l.chatPhotoTitle, style: rtl ? AppText.urdu(size: 20) : MText.cardTitle()),
              const SizedBox(height: 6),
              Text(l.chatPhotoHint,
                  style: rtl
                      ? AppText.urdu(size: 13, color: MColors.muted)
                      : MText.body(color: MColors.muted, weight: FontWeight.w400).copyWith(fontSize: 12.5)),
              if (crops.isNotEmpty) ...[
                const SizedBox(height: 18),
                Text(l.chatPhotoCrop, style: MText.body(color: MColors.forest, weight: FontWeight.w600).copyWith(fontSize: 12.0)),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final c in crops) chip(title(c), _crop == c, () => setState(() => _crop = c)),
                    chip(l.chatPhotoNotSure, _crop == null, () => setState(() => _crop = null)),
                  ],
                ),
              ],
              const SizedBox(height: 20),
              if (_busy)
                Row(
                  children: [
                    const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                    const SizedBox(width: 12),
                    Text(l.chatPhotoChecking, style: MText.body(weight: FontWeight.w500).copyWith(fontSize: 13.5)),
                  ],
                )
              else
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    FilledButton.icon(
                      onPressed: _modelReady ? () => _take(ImageSource.camera) : null,
                      style: FilledButton.styleFrom(backgroundColor: MColors.forest),
                      icon: const Icon(Icons.photo_camera_outlined, size: 18),
                      label: Text(l.chatPhotoCamera),
                    ),
                    OutlinedButton.icon(
                      onPressed: _modelReady ? () => _take(ImageSource.gallery) : null,
                      icon: const Icon(Icons.photo_library_outlined, size: 18, color: MColors.forest),
                      label: Text(l.chatPhotoGallery, style: const TextStyle(color: MColors.forest)),
                    ),
                  ],
                ),
              if (_error != null) ...[
                const SizedBox(height: 14),
                Text(_error!, style: MText.body(color: MColors.clay, weight: FontWeight.w500).copyWith(fontSize: 13.0)),
              ],
            ],
          ),
        ),
    );
  }
}
