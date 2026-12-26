import 'package:flutter/material.dart';
import '../../../core/app_theme.dart';
import '../../../data/database/app_database.dart';
import '../../chat/interactive_tutor_text.dart';
import '../../chat/message_bubble.dart';
import '../../chat/play_message_button.dart';

/// Jedna replika přepisu lekce, u studenta případně s opravou chyby a tlačítkem pro přidání
/// do kartiček. Problém u repliky nahlásí vlajka nebo dlouhý stisk mimo anglická slova
/// (podržené slovo se označí k překladu).
class TranscriptBubble extends StatelessWidget {
  final Transcript transcript;

  /// Chyba, kterou tutor v této replice opravil (párováno podle `userSaid`).
  final ErrorLog? error;

  /// Volá se po klepnutí na „Přidat do kartiček“.
  final VoidCallback onAddToFlashcards;

  /// Nahlášení problému u této repliky.
  final VoidCallback onReportIssue;

  /// Problémy nahlášené u této repliky.
  final List<SessionIssue> issues;

  const TranscriptBubble({
    super.key,
    required this.transcript,
    required this.error,
    required this.onAddToFlashcards,
    required this.onReportIssue,
    this.issues = const [],
  });

  @override
  Widget build(BuildContext context) {
    final error = this.error;
    final isUser = transcript.speaker == 'user';
    final hasCard = transcript.inFlashcard || (error != null && error.inFlashcard);
    final maxWidth = MessageBubble.maxWidth(context);

    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Column(
        crossAxisAlignment:
            isUser ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 12),
          MessageBubble(
            byStudent: isUser,
            onLongPress: onReportIssue,
            actions: [
              if (!isUser) PlayMessageButton(transcript.content),
              MessageAction(
                tooltip: 'Nahlásit problém',
                icon: Icons.flag_outlined,
                onPressed: onReportIssue,
              ),
              if (isUser && hasCard) ...[
                const Icon(Icons.style_rounded, size: 12, color: AppTheme.textSecondary),
                const SizedBox(width: 4),
                Text(
                  'V kartičkách',
                  style: AppTheme.font(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ],
            ],
            child: InteractiveTutorText(text: transcript.content, byStudent: isUser),
          ),
          const SizedBox(height: 4),
          for (final issue in issues) _issueNote(context, issue, maxWidth),
          if (error != null)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              constraints: BoxConstraints(maxWidth: maxWidth),
              decoration: BoxDecoration(
                color: AppTheme.success.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppTheme.success.withValues(alpha: 0.25)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.check_circle_rounded,
                          size: 14, color: AppTheme.success),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          error.correctForm,
                          style: AppTheme.font(
                            color: AppTheme.success,
                            fontWeight: FontWeight.w700,
                            fontSize: 13.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    error.explanation,
                    style: AppTheme.font(
                      fontSize: 12.5,
                      color: AppTheme.textSecondary,
                      height: 1.35,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      if (hasCard) _inFlashcardsBadge() else _addButton(),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _issueNote(BuildContext context, SessionIssue issue, double maxWidth) {
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.flag_rounded, size: 13, color: AppTheme.warning),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              issue.note,
              style: AppTheme.font(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppTheme.warning,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _inFlashcardsBadge() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: AppTheme.success.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: AppTheme.success.withValues(alpha: 0.35),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.style_rounded,
            size: 12,
            color: AppTheme.success,
          ),
          const SizedBox(width: 4),
          Text(
            'V kartičkách',
            style: AppTheme.font(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: AppTheme.success,
            ),
          ),
        ],
      ),
    );
  }

  Widget _addButton() {
    return InkWell(
      onTap: onAddToFlashcards,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: AppTheme.surfaceRaised,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: AppTheme.hairline,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.add_rounded,
              size: 14,
              color: AppTheme.textPrimary,
            ),
            const SizedBox(width: 4),
            Text(
              'Přidat do kartiček',
              style: AppTheme.font(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppTheme.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
