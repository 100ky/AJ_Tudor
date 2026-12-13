import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../data/models/chat_message.dart';
import '../../../services/gemini/gemini_tts_service.dart';
import '../../../core/app_theme.dart';
import 'interactive_tutor_text.dart';

/// Bublina zprávy v drilu a v hlasovém hovoru.
///
/// - Zpráva studenta: dlouhé stisknutí ji zkopíruje do schránky.
/// - Zpráva tutora: klepnutí na slovo otevře překlad ([InteractiveTutorText]) a tlačítko
///   s reproduktorem ji přečte nahlas (Gemini TTS).
class ChatBubble extends ConsumerStatefulWidget {
  final ChatMessage message;

  const ChatBubble({super.key, required this.message});

  @override
  ConsumerState<ChatBubble> createState() => _ChatBubbleState();
}

class _ChatBubbleState extends ConsumerState<ChatBubble> {
  /// Největší šířka bubliny v poměru k šířce obrazovky.
  static const double _maxWidthFraction = 0.85;

  bool _isPlayingTts = false;

  void _copyToClipboard(BuildContext context, String text) {
    HapticFeedback.lightImpact();
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(Icons.check_circle_rounded, color: Colors.white, size: 16),
            const SizedBox(width: 8),
            Text(
              'Zpráva zkopírována do schránky',
              style: GoogleFonts.hankenGrotesk(fontSize: 13),
            ),
          ],
        ),
        duration: const Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _playTts(String textToSpeak) async {
    HapticFeedback.selectionClick();
    setState(() => _isPlayingTts = true);

    final tts = ref.read(geminiTtsServiceProvider);
    final success = await tts.speak(textToSpeak);

    if (mounted) {
      setState(() => _isPlayingTts = false);
      if (!success) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Nepodařilo se přehrát výslovnost. Zkontrolujte připojení.'),
            backgroundColor: AppTheme.warning,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final msg = widget.message;
    final isUser = msg.isUser;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final screenWidth = MediaQuery.of(context).size.width;
    final maxBubbleWidth = screenWidth * _maxWidthFraction;

    final tutorBgColor = AppTheme.glassColor(context);
    final tutorTextColor = AppTheme.textColor(context);
    final tutorStrongColor =
        isDark ? AppTheme.primaryLight : AppTheme.primaryDark;

    return Padding(
      padding: const EdgeInsets.only(bottom: 14.0),
      child: Align(
        alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          mainAxisAlignment:
              isUser ? MainAxisAlignment.end : MainAxisAlignment.start,
          children: [
            Flexible(
              child: Container(
                constraints: BoxConstraints(maxWidth: maxBubbleWidth),
                decoration: BoxDecoration(
                  color: isUser ? AppTheme.surfaceHigh : tutorBgColor,
                  borderRadius: BorderRadius.only(
                    topLeft: Radius.circular(isUser ? 18 : 6),
                    topRight: Radius.circular(isUser ? 6 : 18),
                    bottomLeft: const Radius.circular(18),
                    bottomRight: const Radius.circular(18),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Hlavní text zprávy
                    GestureDetector(
                      onLongPress: isUser ? () => _copyToClipboard(context, msg.text) : null,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        child: isUser
                            ? Text(
                                msg.text,
                                style: GoogleFonts.hankenGrotesk(
                                  fontSize: 15,
                                  color: Colors.white,
                                  height: 1.45,
                                  fontWeight: FontWeight.w500,
                                ),
                              )
                            : InteractiveTutorText(
                                text: msg.text,
                                style: GoogleFonts.hankenGrotesk(
                                  fontSize: 15,
                                  color: tutorTextColor,
                                  height: 1.45,
                                ),
                                strongStyle: GoogleFonts.hankenGrotesk(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: tutorStrongColor,
                                ),
                                emStyle: GoogleFonts.hankenGrotesk(
                                  fontSize: 15,
                                  fontStyle: FontStyle.italic,
                                  color: tutorTextColor,
                                ),
                              ),
                      ),
                    ),

                    // Tlačítko poslechu pro zprávy tutora
                    if (!isUser) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            IconButton(
                              icon: _isPlayingTts
                                  ? const SizedBox(
                                      width: 14,
                                      height: 14,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 1.8,
                                        color: AppTheme.textSecondary,
                                      ),
                                    )
                                  : const Icon(
                                      Icons.volume_up_rounded,
                                      size: 17,
                                      color: AppTheme.textSecondary,
                                    ),
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(),
                              tooltip: 'Přehrát zprávu',
                              onPressed: _isPlayingTts
                                  ? null
                                  : () => _playTts(msg.text),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
