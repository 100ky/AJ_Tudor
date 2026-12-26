import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/app_theme.dart';
import '../../core/widgets/glass_container.dart';
import '../../services/agents/voice_tutor_agent.dart';
import '../../services/gemini/gemini_rest_core.dart' show stripModelFormatting;
import '../../services/gemini/gemini_tts_service.dart';
import '../../services/gemini/translation_service.dart';
import 'phrase_selection.dart';
import 'word_translation_controller.dart';

/// Spodní karta s překladem označeného slova nebo fráze, výslovností a uložením do Smart
/// Flashcards tlačítkem „+ Uložit“.
///
/// Stav a akce má [WordTranslationController], tady je jen vzhled.
class WordTranslationSheet extends ConsumerWidget {
  final String englishText;

  /// Zpráva, ze které text pochází.
  final String? contextSentence;

  /// Zprávu řekl student (viz [WordTranslationRequest]).
  final bool byStudent;

  /// Kolikáté slovo zprávy je v označeném textu první (viz [PhraseSelection.isWord]).
  final int wordPosition;

  const WordTranslationSheet({
    super.key,
    required this.englishText,
    this.contextSentence,
    this.byStudent = false,
    this.wordPosition = 0,
  });

  /// Otevře kartu. Probíhající hovor po dobu překladu pozastaví a po zavření ho obnoví.
  static Future<void> show(
    BuildContext context, {
    required String englishText,
    String? contextSentence,
    bool byStudent = false,
    int wordPosition = 0,
    VoidCallback? onDismissed,
  }) async {
    HapticFeedback.selectionClick();

    // Kontejner, a ne `ref` bubliny: ta může mezitím zmizet a hovor by zůstal pozastavený
    final container = ProviderScope.containerOf(context, listen: false);
    final pausesCall = switch (container.read(voiceTutorAgentProvider).status) {
      TutorState.listening || TutorState.speaking || TutorState.thinking => true,
      _ => false,
    };
    if (pausesCall) unawaited(container.read(voiceTutorAgentProvider.notifier).pauseSession());

    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        barrierColor: Colors.black.withValues(alpha: 0.35),
        builder: (_) => WordTranslationSheet(
          englishText: englishText,
          contextSentence: contextSentence,
          byStudent: byStudent,
          wordPosition: wordPosition,
        ),
      );
    } finally {
      onDismissed?.call();
      if (pausesCall && container.read(voiceTutorAgentProvider).status == TutorState.paused) {
        await container.read(voiceTutorAgentProvider.notifier).resumeSession();
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = wordTranslationProvider(
      (text: englishText, sentence: contextSentence, byStudent: byStudent, position: wordPosition),
    );
    final state = ref.watch(provider);
    final controller = ref.read(provider.notifier);
    final phrase = state.phrase;
    final sentence = stripModelFormatting(contextSentence ?? '');
    // Věta, která je celá označená, se pod překladem neopakuje
    final showsSentence = sentence.isNotEmpty &&
        WordTranslationService.cleanWord(sentence).toLowerCase() != phrase.text.toLowerCase();

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          bottom: MediaQuery.of(context).viewInsets.bottom + 16,
        ),
        child: GlassContainer(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
          borderRadius: BorderRadius.circular(24),
          color: AppTheme.surface,
          border: Border.all(color: AppTheme.hairline, width: 1),
          // Dlouhá věta s překladem a slovíčky k výběru se na výšku nevejde (9. 11.)
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const _Header(),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        phrase.text,
                        style: AppTheme.font(
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.textPrimary,
                          letterSpacing: -0.2,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _PronunciationButton(phrase.text),
                  ],
                ),
                if (phrase.canExpandLeft || phrase.canExpandRight) ...[
                  const SizedBox(height: 6),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        if (phrase.canExpandLeft)
                          _ExpandButton(
                            '+ Slovo vlevo',
                            Icons.arrow_back_rounded,
                            arrowFirst: true,
                            onTap: state.isLoading ? null : controller.expandLeft,
                          ),
                        if (phrase.canExpandRight)
                          _ExpandButton(
                            '+ Slovo vpravo',
                            Icons.arrow_forward_rounded,
                            onTap: state.isLoading ? null : controller.expandRight,
                          ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                _Translation(state, onRetry: controller.retry),
                if (showsSentence) ...[
                  const SizedBox(height: 10),
                  _ContextSentence(sentence),
                ],
                if (phrase.isSentence && state.translation != null) ...[
                  const SizedBox(height: 12),
                  _WordPicker(
                    phrase.singleWords,
                    onPicked: (word) => controller.select(word, save: true),
                  ),
                ],
                const SizedBox(height: 14),
                _FlashcardBar(state, onSave: controller.saveCard, onUndo: controller.undoSave),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Úchyt, štítek a zavírací křížek.
class _Header extends StatelessWidget {
  const _Header();

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Container(
          width: 40,
          height: 4,
          margin: const EdgeInsets.only(bottom: 10),
          decoration: BoxDecoration(
            color: AppTheme.outline,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: AppTheme.surfaceRaised,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.translate_rounded, size: 14, color: AppTheme.textSecondary),
                  const SizedBox(width: 6),
                  Text(
                    'Překlad do češtiny',
                    style: AppTheme.font(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              icon: const Icon(Icons.close_rounded, size: 20),
              tooltip: 'Zavřít',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
              color: AppTheme.textSecondary,
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        ),
      ],
    );
  }
}

/// Přehrání výslovnosti (Gemini TTS). Dokud se přehrává, ukazuje kolečko.
class _PronunciationButton extends ConsumerStatefulWidget {
  final String text;

  const _PronunciationButton(this.text);

  @override
  ConsumerState<_PronunciationButton> createState() => _PronunciationButtonState();
}

class _PronunciationButtonState extends ConsumerState<_PronunciationButton> {
  bool _isPlaying = false;

  Future<void> _play() async {
    HapticFeedback.selectionClick();
    setState(() => _isPlaying = true);
    try {
      await ref.read(geminiTtsServiceProvider).speak(widget.text);
    } finally {
      if (mounted) setState(() => _isPlaying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: 'Přehrát výslovnost',
      onPressed: _isPlaying ? null : _play,
      style: IconButton.styleFrom(
        backgroundColor: AppTheme.surfaceRaised,
        foregroundColor: AppTheme.textPrimary,
      ),
      icon: _isPlaying
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.textPrimary),
            )
          : const Icon(Icons.volume_up_rounded, size: 20),
    );
  }
}

/// Rozšíření výběru o sousední slovo.
class _ExpandButton extends StatelessWidget {
  final String label;
  final IconData arrow;
  final bool arrowFirst;
  final VoidCallback? onTap;

  const _ExpandButton(this.label, this.arrow, {this.arrowFirst = false, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final icon = Icon(arrow, size: 12, color: AppTheme.textSecondary);
    final text = Text(
      label,
      style: AppTheme.font(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.textPrimary),
    );
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: _Chip(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4.5),
        onTap: onTap,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 4,
          children: arrowFirst ? [icon, text] : [text, icon],
        ),
      ),
    );
  }
}

/// Malé tlačítko v rámečku pro změnu překládané fráze.
class _Chip extends StatelessWidget {
  final EdgeInsets padding;
  final VoidCallback? onTap;
  final Widget child;

  const _Chip({required this.padding, required this.onTap, required this.child});

  @override
  Widget build(BuildContext context) {
    final onTap = this.onTap;
    return InkWell(
      onTap: onTap == null
          ? null
          : () {
              HapticFeedback.selectionClick();
              onTap();
            },
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: padding,
        decoration: BoxDecoration(
          color: AppTheme.surfaceRaised,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppTheme.hairline),
        ),
        child: child,
      ),
    );
  }
}

/// Český překlad, čekání na něj, nebo chyba s tlačítkem „Zkusit znovu“.
class _Translation extends StatelessWidget {
  final WordTranslationState state;
  final VoidCallback onRetry;

  const _Translation(this.state, {required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final WordTranslationState(:translation, :error) = state;

    if (translation != null) {
      return Text(
        translation,
        style: AppTheme.font(fontSize: 17, fontWeight: FontWeight.w600, color: AppTheme.textPrimary),
      );
    }

    if (error != null) {
      return Row(
        children: [
          Expanded(
            child: Text(error, style: AppTheme.font(fontSize: 14, color: AppTheme.error)),
          ),
          InkWell(
            onTap: onRetry,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.refresh_rounded, size: 14, color: AppTheme.textPrimary),
                  const SizedBox(width: 4),
                  Text(
                    'Zkusit znovu',
                    style: AppTheme.font(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          const SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.textPrimary),
          ),
          const SizedBox(width: 10),
          Text(
            'Překládám v kontextu věty...',
            style: AppTheme.font(
              fontSize: 14,
              color: AppTheme.textSecondary,
              fontStyle: FontStyle.italic,
            ),
          ),
        ],
      ),
    );
  }
}

/// Věta, ze které označený text pochází.
class _ContextSentence extends StatelessWidget {
  final String sentence;

  const _ContextSentence(this.sentence);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: AppTheme.surfaceRaised,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppTheme.hairline),
      ),
      child: Text(
        '„$sentence“',
        style: AppTheme.font(
          fontSize: 12.5,
          fontStyle: FontStyle.italic,
          color: AppTheme.textSecondary,
          height: 1.35,
        ),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}

/// Výběr slovíčka z označené věty (zásada atomických kartiček).
class _WordPicker extends StatelessWidget {
  final List<PhraseSelection> words;
  final ValueChanged<PhraseSelection> onPicked;

  const _WordPicker(this.words, {required this.onPicked});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Vyber slovíčko z věty pro kartičku:',
          style: AppTheme.font(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.textSecondary),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final word in words)
              _Chip(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                onTap: () => onPicked(word),
                child: Text(
                  word.text,
                  style: AppTheme.font(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// Spodní řádek: jestli je fráze v kartičkách, a tlačítko pro uložení nebo vrácení.
class _FlashcardBar extends StatelessWidget {
  final WordTranslationState state;
  final VoidCallback onSave, onUndo;

  const _FlashcardBar(this.state, {required this.onSave, required this.onUndo});

  @override
  Widget build(BuildContext context) {
    final card = state.card;
    final isSaved = card != null;
    final isSentence = state.phrase.isSentence;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: isSaved ? AppTheme.success.withValues(alpha: 0.16) : AppTheme.surfaceRaised,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isSaved ? AppTheme.success.withValues(alpha: 0.35) : AppTheme.hairline,
        ),
      ),
      child: Row(
        children: [
          Icon(
            isSaved ? Icons.check_circle_rounded : Icons.style_outlined,
            size: 16,
            color: isSaved ? AppTheme.successLight : AppTheme.textSecondary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              switch (card) {
                null when isSentence => 'Není v kartičkách (vyber slovo výše)',
                null => 'Není v kartičkách',
                (id: _, isNew: true) => 'Uloženo do Smart Flashcards! 🃏',
                _ => 'Tuhle kartičku už máš',
              },
              style: AppTheme.font(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: isSaved ? AppTheme.successLight : AppTheme.textPrimary,
              ),
            ),
          ),
          // Kartička, která existovala už dřív, se odsud nemaže (přišel by postup učení)
          if (state.translation != null && (card == null || card.isNew))
            InkWell(
              onTap: () {
                HapticFeedback.mediumImpact();
                isSaved ? onUndo() : onSave();
              },
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Text(
                  isSaved ? 'Vrátit ↩' : (isSentence ? '+ Uložit celou větu' : '+ Uložit'),
                  style: AppTheme.font(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: isSaved ? AppTheme.error : AppTheme.textPrimary,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
