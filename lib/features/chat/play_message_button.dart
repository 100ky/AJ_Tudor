import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../services/gemini/gemini_tts_service.dart';
import 'message_bubble.dart';

/// Přečte zprávu tutora nahlas (Gemini TTS).
class PlayMessageButton extends ConsumerStatefulWidget {
  final String text;

  const PlayMessageButton(this.text, {super.key});

  @override
  ConsumerState<PlayMessageButton> createState() => _PlayMessageButtonState();
}

class _PlayMessageButtonState extends ConsumerState<PlayMessageButton> {
  bool _isPlaying = false;

  Future<void> _play() async {
    HapticFeedback.selectionClick();
    setState(() => _isPlaying = true);
    try {
      final success = await ref.read(geminiTtsServiceProvider).speak(widget.text);
      if (mounted && !success) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Nepodařilo se přehrát výslovnost. Zkontrolujte připojení.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isPlaying = false);
    }
  }

  @override
  Widget build(BuildContext context) => MessageAction(
        tooltip: 'Přehrát zprávu',
        icon: Icons.volume_up_rounded,
        isBusy: _isPlaying,
        onPressed: _play,
      );
}
