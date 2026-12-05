import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/models/task_model.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';

/// A task's proof photos as a row of thumbnails, fetched behind auth (the file
/// endpoint needs the token, so a plain network image will not do).
///
/// Tap one to see it full size. With [onRemove], each carries a remove button -
/// for the manager replacing a blurred shot before submitting.
class ProofPhotoStrip extends StatelessWidget {
  final List<ProofPhoto> photos;
  final void Function(ProofPhoto photo)? onRemove;
  const ProofPhotoStrip({super.key, required this.photos, this.onRemove});

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final p in photos)
          SizedBox(
            width: 100,
            height: 100,
            child: Stack(
              children: [
                Positioned.fill(
                  child: InkWell(
                    onTap: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => _ProofPhotoViewer(photo: p),
                    )),
                    child: ClipRRect(
                      borderRadius: MShape.r(MShape.field),
                      child: _ProofImage(photo: p, fit: BoxFit.cover),
                    ),
                  ),
                ),
                if (onRemove != null)
                  Positioned(
                    top: 4,
                    right: 4,
                    child: InkWell(
                      onTap: () => onRemove!(p),
                      child: Container(
                        padding: const EdgeInsets.all(3),
                        decoration: const BoxDecoration(color: Color(0xCC101A14), shape: BoxShape.circle),
                        child: const Icon(Icons.close, size: 14, color: Colors.white),
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

/// One photo at a given size - an expense receipt, say. Tap to see it full size.
class ProofPhotoTile extends StatelessWidget {
  final ProofPhoto photo;
  final double height;
  const ProofPhotoTile({super.key, required this.photo, this.height = 220});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      width: double.infinity,
      child: InkWell(
        onTap: () => Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => _ProofPhotoViewer(photo: photo),
        )),
        child: ClipRRect(
          borderRadius: MShape.r(MShape.field),
          child: _ProofImage(photo: photo, fit: BoxFit.cover),
        ),
      ),
    );
  }
}

/// Where and when the phone said a photo was taken, for the viewer's caption.
String proofCaption(ProofPhoto p) {
  final parts = <String>[
    if (p.lat != null && p.lng != null)
      '${p.lat!.toStringAsFixed(5)}°N, ${p.lng!.toStringAsFixed(5)}°E'
    else
      'No GPS fix',
    if ((p.capturedAt ?? p.createdAt) case final at?)
      '${at.day}/${at.month}/${at.year} ${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}',
  ];
  return parts.join(' · ');
}

class _ProofImage extends StatelessWidget {
  final ProofPhoto photo;
  final BoxFit fit;
  const _ProofImage({required this.photo, required this.fit});

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List?>(
      // Cached per id for the session, so scrolling does not refetch.
      future: context.read<AppState>().userPhoto(photo.id),
      builder: (context, snap) {
        if (snap.data != null) return Image.memory(snap.data!, fit: fit);
        return Container(
          color: MColors.skeleton,
          alignment: Alignment.center,
          child: snap.connectionState == ConnectionState.done
              ? const Icon(Icons.broken_image_outlined, color: MColors.muted)
              : const SizedBox(
                  width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: MColors.forest)),
        );
      },
    );
  }
}

class _ProofPhotoViewer extends StatelessWidget {
  final ProofPhoto photo;
  const _ProofPhotoViewer({required this.photo});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(proofCaption(photo), style: const TextStyle(fontSize: 13)),
      ),
      body: Center(
        child: InteractiveViewer(child: _ProofImage(photo: photo, fit: BoxFit.contain)),
      ),
    );
  }
}
