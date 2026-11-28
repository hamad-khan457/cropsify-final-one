import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/device/speech_service.dart';
import '../l10n/l10n.dart';
import '../state/app_state.dart';
import '../theme.dart';
import 'common.dart';

/// Google's speech engine, which carries the Urdu voice on most Android phones.
final Uri speechServicesUrl =
    Uri.parse('https://play.google.com/store/apps/details?id=com.google.android.tts');

/// Read [text] aloud in the app's language, or say honestly why it cannot be.
///
/// A phone with no Urdu voice gets a one-time Urdu explanation with the link
/// to install one — never the text read out by an English voice.
Future<void> readAloudOrExplain(BuildContext context, String text) async {
  final app = context.read<AppState>();
  final l = AppLocalizations.of(context);
  final outcome = await app.readAloud(text);
  if (!context.mounted) return;
  switch (outcome) {
    case SpeakOutcome.spoken:
      break;
    case SpeakOutcome.noVoice:
      if (app.workerUrdu && !app.noVoiceExplained) {
        app.noVoiceExplained = true;
        await showDialog<void>(context: context, builder: (_) => const NoUrduVoiceDialog());
      } else {
        showToast(context, l.listenNoVoice);
      }
    case SpeakOutcome.failed:
      showToast(context, l.listenFailed);
  }
}

/// A small outlined speaker button that reads [text] aloud.
class ListenButton extends StatelessWidget {
  final String Function() text;
  final double size;
  const ListenButton({super.key, required this.text, this.size = 38});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return SizedBox(
      width: size,
      height: size,
      child: Tooltip(
        message: l.listenTooltip,
        child: OutlinedButton(
          onPressed: () => readAloudOrExplain(context, text()),
          style: OutlinedButton.styleFrom(
            padding: EdgeInsets.zero,
            backgroundColor: AppColors.card,
            side: const BorderSide(color: AppColors.line2),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(3)),
          ),
          child: Icon(Icons.volume_up_outlined, size: size * .45, color: AppColors.forest),
        ),
      ),
    );
  }
}

/// Why nothing was read: the phone has no Urdu voice, and how to get one.
class NoUrduVoiceDialog extends StatelessWidget {
  const NoUrduVoiceDialog({super.key});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(l.listenNoUrduTitle, style: AppText.urdu(size: 18, height: 1.8)),
      content: Text(l.listenNoUrduBody, style: AppText.urdu(size: 14, height: 2)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l.listenNotNow, style: AppText.urdu(size: 13, height: 1.6)),
        ),
        TextButton(
          onPressed: () async {
            Navigator.pop(context);
            await launchUrl(speechServicesUrl, mode: LaunchMode.externalApplication);
          },
          child: Text(l.listenInstallVoice, style: AppText.urdu(size: 13, height: 1.6)),
        ),
      ],
    );
  }
}
