import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/app_theme.dart';
import '../../data/models/chat_message.dart';
import 'interactive_tutor_text.dart';
import 'message_bubble.dart';
import 'play_message_button.dart';

/// Zpráva v drilu a v hlasovém hovoru.
///
/// - Klepnutí na anglické slovo otevře překlad ([InteractiveTutorText]).
/// - Zpráva tutora má vedle sebe tlačítko, které ji přečte nahlas.
/// - Zprávu studenta zkopíruje dlouhé stisknutí mimo anglická slova.
class ChatBubble extends StatelessWidget {
  final ChatMessage message;

  /// Blikání kurzoru, dokud zpráva vzniká (tutor nebo student právě mluví). Text přirůstá
  /// v bublině, ve které zůstane, takže na konci nic neposkočí.
  final Animation<double>? cursor;

  const ChatBubble({super.key, required this.message, this.cursor});

  void _copyToClipboard(BuildContext context) {
    HapticFeedback.lightImpact();
    Clipboard.setData(ClipboardData(text: message.text));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(Icons.check_circle_rounded, color: Colors.white, size: 16),
            const SizedBox(width: 8),
            Text('Zpráva zkopírována do schránky', style: AppTheme.font(fontSize: 13)),
          ],
        ),
        duration: const Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isUser = message.isUser;

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        mainAxisAlignment: isUser ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Flexible(
            child: MessageBubble(
              byStudent: isUser,
              onLongPress: isUser ? () => _copyToClipboard(context) : null,
              // Nová slova bublinu plynule rozšíří, řádek u pravého okraje by jinak poskakoval
              child: AnimatedSize(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOut,
                alignment: Alignment.topLeft,
                child: InteractiveTutorText(text: message.text, byStudent: isUser, cursor: cursor),
              ),
            ),
          ),
          // Dokud tutor mluví, tlačítko vidět není, ale místo drží: text se na konci nezalomí jinak
          if (!isUser)
            Visibility(
              visible: cursor == null,
              maintainSize: true,
              maintainAnimation: true,
              maintainState: true,
              child: PlayMessageButton(message.text),
            ),
        ],
      ),
    );
  }
}
