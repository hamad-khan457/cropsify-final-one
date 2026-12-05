import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/device/speech_service.dart';
import '../l10n/l10n.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import '../theme.dart' show AppText;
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

/// A round white speaker button that reads [text] aloud: on each instruction
/// step, and anywhere a single sentence can be heard.
class ListenButton extends StatelessWidget {
  final String Function() text;
  final double size;
  const ListenButton({super.key, required this.text, this.size = 40});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Tooltip(
      message: l.listenTooltip,
      child: Material(
        color: MColors.leafWash,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: () => readAloudOrExplain(context, text()),
          child: SizedBox(
            width: size,
            height: size,
            child: Icon(Icons.volume_up_rounded, size: size * .5, color: MColors.forest),
          ),
        ),
      ),
    );
  }
}

/// "Listen" beside a page title: a green pill with a speaker that reads the
/// page's main instruction aloud, for a worker who reads little (FR1.37).
class ListenPill extends StatelessWidget {
  final String Function() text;
  const ListenPill({super.key, required this.text});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Material(
      color: MColors.forest,
      shape: const StadiumBorder(),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: () => readAloudOrExplain(context, text()),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.volume_up_rounded, size: 20, color: Colors.white),
              const SizedBox(width: 6),
              Text(l.listenTooltip,
                  style: styleFor(l.listenTooltip, MText.body(color: Colors.white, weight: FontWeight.w600).copyWith(fontSize: 14),
                      minUrdu: 14, height: 1.5)),
            ]),
          ),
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
