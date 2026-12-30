import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/app_theme.dart';
import '../../core/widgets/grouped_section.dart';
import '../../data/data_providers.dart';
import 'grammar_drill_controller.dart';
import '../chat/chat_bubble.dart';
import 'widgets/drill_empty_state.dart';
import 'widgets/drill_input_bar.dart';
import 'widgets/drill_summary.dart';

/// Obrazovka pro interaktivní gramatický dril a textové cvičení s AI.
///
/// Zaměřuje se na překladová cvičení z češtiny do angličtiny
/// a odstraňování konkrétních opakujících se chyb studenta.
class DrillScreen extends ConsumerStatefulWidget {
  const DrillScreen({super.key});

  @override
  ConsumerState<DrillScreen> createState() => _DrillScreenState();
}

class _DrillScreenState extends ConsumerState<DrillScreen> {
  final _textController = TextEditingController();
  final _scrollController = ScrollController();

  GrammarDrillController get _drill => ref.read(grammarDrillControllerProvider.notifier);

  @override
  void dispose() {
    _textController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  bool _ensureApiKey() {
    if (_drill.hasApiKey) return true;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Chybí API klíč! Nastavte ho v Settings.')),
    );
    return false;
  }

  /// Spustí nový gramatický dril – AI vybere chybu, vysvětlí pravidlo a zadá věty k překladu.
  void _startDrill([String? topicHint]) {
    if (!_ensureApiKey()) return;
    HapticFeedback.mediumImpact();
    _drill.startDrill(topicHint);
  }

  /// Odešle zprávu / řešení překladu tutorovi.
  void _sendMessage() {
    final text = _textController.text.trim();
    // Než tutor odpoví, nic se neodesílá a rozepsaný text zůstane v poli
    if (text.isEmpty || ref.read(grammarDrillControllerProvider).isLoading) return;
    if (!_ensureApiKey()) return;

    HapticFeedback.lightImpact();
    _textController.clear();
    _drill.send(text);
  }

  /// Vyžádá si další věty ve stejném drilu.
  void _nextRound() {
    if (!_ensureApiKey()) return;
    HapticFeedback.mediumImpact();
    _drill.nextRound();
  }

  /// Pošle znovu dotaz, na který tutor neodpověděl.
  void _retry() {
    if (!_ensureApiKey()) return;
    HapticFeedback.lightImpact();
    _drill.retry();
  }

  /// Resetuje konverzaci drilu.
  void _resetDrill() {
    HapticFeedback.selectionClick();
    _drill.reset();
  }

  @override
  Widget build(BuildContext context) {
    final drill = ref.watch(grammarDrillControllerProvider);
    final profile = ref.watch(userProfileProvider).value;
    final level = profile?.targetLevel ?? 'B1';
    final focus = ref.watch(drillFocusProvider);
    final returning = ref.watch(dueDrillSentencesProvider).value?.length ?? 0;

    // Posun na konec po každé nové zprávě
    ref.listen(grammarDrillControllerProvider, (previous, next) {
      if (previous?.messages.length != next.messages.length) _scrollToBottom();
    });

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            ScreenTitle(
              'Gramatický dril',
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: AppTheme.surfaceRaised,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      level,
                      style: AppTheme.font(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ),
                  if (drill.messages.isNotEmpty)
                    IconButton(
                      onPressed: _resetDrill,
                      tooltip: 'Restartovat dril',
                      icon: const Icon(
                        Icons.refresh_rounded,
                        color: AppTheme.textSecondary,
                        size: 20,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            // ── Scrollable obsah (Prázdný stav nebo Zprávy + Loader) ───────────
            Expanded(
              child: (drill.messages.isEmpty && !drill.isLoading)
                  ? DrillEmptyState(
                      focus: focus,
                      returning: returning,
                      level: level,
                      isLoading: drill.isLoading,
                      onStart: () => _startDrill(),
                      onStartTopic: _startDrill,
                    )
                  : ListView(
                      controller: _scrollController,
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                      children: [
                        for (final message in drill.messages) ChatBubble(message: message),
                        if (drill.isLoading)
                          const DrillThinkingBubble()
                        else if (drill.canRetry)
                          Container(
                            alignment: Alignment.centerLeft,
                            padding: const EdgeInsets.fromLTRB(4, 4, 4, 14),
                            child: OutlinedButton(onPressed: _retry, child: const Text('Zkusit znovu')),
                          )
                        else if (drill.allAnswered)
                          DrillSummary(sentences: drill.sentences, onNext: _nextRound),
                      ],
                    ),
            ),

            // ── Vstupní pole ─────────────────────────────────────────────────
            DrillInputBar(
              controller: _textController,
              isLoading: drill.isLoading,
              onSend: _sendMessage,
            ),
          ],
        ),
      ),
    );
  }
}
