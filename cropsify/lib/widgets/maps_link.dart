import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme.dart';
import 'common.dart';

/// The Google Maps link the server writes into a satellite zone and into its
/// investigation task (M3 FE-3, FE-4) — the manager's way to the stressed patch.
final RegExp _mapsLink = RegExp(r'https://(www\.)?google\.com/maps\S*');

/// The first Google Maps link in [text], without trailing punctuation, or null.
String? findMapsLink(String text) {
  final match = _mapsLink.firstMatch(text)?.group(0);
  return match?.replaceFirst(RegExp(r'[.,;)\]]+$'), '');
}

/// [text] with its Google Maps links removed, plus the " — " the server puts in
/// front of one (`Location: 33.68, 73.04 — https://…`). The link is offered as a
/// button instead, so nobody has to read a 90-character URL.
String withoutMapsLink(String text) => text
    .replaceAll(RegExp(r'\s*[—–-]?\s*https://(www\.)?google\.com/maps\S*'), '')
    .trim();

/// A small "Open in Maps" button, for a task card or a line of instructions.
class MapsChip extends StatelessWidget {
  final String url;
  const MapsChip({super.key, required this.url});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => openMapsLink(context, url),
      borderRadius: BorderRadius.circular(4),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
        decoration: BoxDecoration(
          border: Border.all(color: const Color(0xFFCFC7B6)),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.map_outlined, size: 13, color: AppColors.forest),
            const SizedBox(width: 6),
            Text('OPEN IN MAPS', style: AppText.kicker(color: AppColors.forest, size: 8.5, letterSpacing: .14)),
          ],
        ),
      ),
    );
  }
}

/// Opens [url] in the phone's Maps app (or a browser). When nothing can open it
/// the link is copied instead, so the manager is never left with nothing.
Future<void> openMapsLink(BuildContext context, String url) async {
  var opened = false;
  try {
    opened = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  } catch (_) {
    opened = false;
  }
  if (opened) return;
  await Clipboard.setData(ClipboardData(text: url));
  if (context.mounted) showToast(context, 'No maps app found — link copied');
}
