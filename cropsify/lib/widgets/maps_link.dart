import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'common.dart';

/// The Google Maps link the server writes into a satellite zone and into its
/// investigation task (M3 FE-3, FE-4) — the manager's way to the stressed patch.
final RegExp _mapsLink = RegExp(r'https://(www\.)?google\.com/maps\S*');

/// The first Google Maps link in [text], without trailing punctuation, or null.
String? findMapsLink(String text) {
  final match = _mapsLink.firstMatch(text)?.group(0);
  return match?.replaceFirst(RegExp(r'[.,;)\]]+$'), '');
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
