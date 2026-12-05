import 'dart:async';

import 'package:flutter/material.dart';
import '../l10n/l10n.dart';
import 'package:just_audio/just_audio.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import 'common.dart' show styleFor;

/// A voice message inside a chat bubble: play/pause, a progress bar that can be
/// dragged, and the time. The audio is downloaded on first play and cached by
/// [AppState.voiceFile], so a second play is instant and works offline.
///
/// Only one voice message plays at a time: starting one stops the last.
class VoiceMessage extends StatefulWidget {
  final ChatBubble bubble;
  final Color tint;
  final Color text;

  const VoiceMessage({super.key, required this.bubble, required this.tint, required this.text});

  @override
  State<VoiceMessage> createState() => _VoiceMessageState();
}

class _VoiceMessageState extends State<VoiceMessage> {
  /// The player currently making sound, across every bubble on screen.
  static AudioPlayer? _playing;

  AudioPlayer? _player;
  StreamSubscription<PlayerState>? _stateSub;
  StreamSubscription<Duration>? _posSub;
  bool _loading = false;
  bool _isPlaying = false;
  Duration _position = Duration.zero;

  Duration get _length => Duration(milliseconds: widget.bubble.durationMs ?? 0);

  @override
  void dispose() {
    _stateSub?.cancel();
    _posSub?.cancel();
    if (identical(_playing, _player)) _playing = null;
    _player?.dispose();
    super.dispose();
  }

  Future<void> _toggle() async {
    final audioId = widget.bubble.audioId;
    if (audioId == null || _loading) return;

    final player = _player;
    if (player != null && _isPlaying) {
      await player.pause();
      return;
    }

    try {
      if (player == null) {
        setState(() => _loading = true);
        final path = await context.read<AppState>().voiceFile(audioId);
        final p = AudioPlayer();
        await p.setFilePath(path);
        _stateSub = p.playerStateStream.listen((s) {
          if (!mounted) return;
          if (s.processingState == ProcessingState.completed) {
            p.pause();
            p.seek(Duration.zero);
          }
          setState(() => _isPlaying = s.playing && s.processingState != ProcessingState.completed);
        });
        _posSub = p.positionStream.listen((pos) {
          if (mounted) setState(() => _position = pos);
        });
        _player = p;
      }
      if (!identical(_playing, _player)) await _playing?.pause();
      _playing = _player;
      await _player!.play();
    } on AppException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(AppLocalizations.of(context).chatVoiceFailed)));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final b = widget.bubble;
    final total = _length.inMilliseconds > 0 ? _length : (_player?.duration ?? Duration.zero);
    final progress = total.inMilliseconds == 0
        ? 0.0
        : (_position.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0);
    final shown = _isPlaying || _position > Duration.zero ? _position : total;

    final IconData icon;
    if (b.sending) {
      icon = Icons.schedule;
    } else if (b.audioId == null) {
      icon = Icons.mic_off_outlined; // removed, or a sample bubble
    } else {
      icon = _isPlaying ? Icons.pause : Icons.play_arrow;
    }

    return SizedBox(
      width: 200,
      child: Row(
        children: [
          InkWell(
            onTap: b.sending ? null : _toggle,
            customBorder: const CircleBorder(),
            child: Padding(
              padding: const EdgeInsets.all(2),
              child: _loading
                  ? SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2, color: widget.tint))
                  : Icon(icon, size: 24, color: widget.tint),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 2.5,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
                overlayShape: SliderComponentShape.noOverlay,
                activeTrackColor: widget.tint,
                inactiveTrackColor: widget.tint.withOpacity(.3),
                thumbColor: widget.tint,
              ),
              child: Slider(
                value: progress,
                onChanged: _player == null || total.inMilliseconds == 0
                    ? null
                    : (v) => _player!.seek(Duration(milliseconds: (v * total.inMilliseconds).round())),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            b.outboxId != null
                ? b.dur // queued offline: its length; the bubble says it is waiting
                : b.sending
                    ? AppLocalizations.of(context).chatSending
                    : formatVoiceDuration(shown.inMilliseconds),
            // The app's font, and Nastaliq for "Sending…" in Urdu.
            style: styleFor(AppLocalizations.of(context).chatSending,
                MText.pill(color: widget.text.withOpacity(.85), weight: FontWeight.w500), minUrdu: 12, height: 1.5),
          ),
        ],
      ),
    );
  }
}
