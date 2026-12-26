import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../core/app_theme.dart';
import '../../data/data_providers.dart';
import '../../data/database/app_database.dart';
import '../../data/models/chat_message.dart';
import '../../services/agents/scenario_planner_agent.dart';
import '../../services/agents/topic_preparation_agent.dart';
import '../../services/agents/voice_director_agent.dart';
import '../../services/agents/voice_tutor_agent.dart';
import '../../services/audio/audio_session_controller.dart';
import '../../services/agents/voice_tutor/due_conversation_cards.dart';
import '../chat/chat_bubble.dart';
import 'widgets/follow_end_scroll.dart';
import 'widgets/free_talk_tab.dart';
import 'widgets/lesson_tab.dart';
import 'widgets/scenarios_tab.dart';
import 'widgets/session_setup_view.dart';
import 'widgets/topic_offers_tab.dart';
import 'widgets/tutor_banners.dart';
import 'widgets/tutor_controls.dart';
import 'widgets/tutor_header.dart';

/// Hlasový tutor: výběr tématu, živý hovor s přepisem a ovládání.
class CallScreen extends ConsumerStatefulWidget {
  const CallScreen({super.key});

  @override
  ConsumerState<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends ConsumerState<CallScreen>
    with SingleTickerProviderStateMixin {
  /// Zvolená záložka v prázdném stavu (bez vybraného scénáře / volného režimu).
  TopicMode _selectedMode = TopicMode.prepared;

  /// Indikátor generování nových scénářů
  bool _isGeneratingScenarios = false;

  /// Kontrolér pro zadání vlastního příběhu / scénáře na přání
  final _customScenarioController = TextEditingController();
  bool _isCreatingCustomScenario = false;

  /// Animace pro blikající kurzor v live transkriptu
  late AnimationController _cursorController;

  VoiceTutorAgent get _tutor => ref.read(voiceTutorAgentProvider.notifier);

  @override
  void initState() {
    super.initState();
    _cursorController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _cursorController.dispose();
    _customScenarioController.dispose();
    super.dispose();
  }

  Future<void> _createCustomScenario() async {
    final text = _customScenarioController.text.trim();
    if (text.isEmpty) return;

    FocusScope.of(context).unfocus();
    setState(() => _isCreatingCustomScenario = true);
    HapticFeedback.mediumImpact();

    try {
      final scenario = await ref
          .read(scenarioPlannerAgentProvider)
          .planCustomScenario(text);

      if (!mounted) return;

      if (scenario != null) {
        _customScenarioController.clear();
        _tutor.selectScenario(scenario.id, scenario.tutorInstruction);
        HapticFeedback.heavyImpact();

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                const Icon(Icons.check_circle_rounded,
                    color: Colors.white, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Scénář "${scenario.title}" byl vytvořen a aktivován! 🎭',
                    style: GoogleFonts.hankenGrotesk(
                        fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
            backgroundColor: AppTheme.success,
            behavior: SnackBarBehavior.floating,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text(
                'Nepodařilo se vygenerovat scénář. Zkontrolujte připojení.'),
            backgroundColor: AppTheme.warning,
            behavior: SnackBarBehavior.floating,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Chyba při tvorbě scénáře: $e'),
            backgroundColor: AppTheme.error,
            behavior: SnackBarBehavior.floating,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isCreatingCustomScenario = false);
      }
    }
  }

  Future<void> _deleteScenario(Scenario scenario) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Smazat scénář?'),
        content: Text('Opravdu chceš trvale smazat „${scenario.title}“?'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Zrušit')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppTheme.danger, foregroundColor: Colors.white),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Smazat'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    HapticFeedback.mediumImpact();
    await ref.read(scenarioPlannerAgentProvider).deleteCustomScenario(scenario.id);
  }

  /// Vybraný scénář zmizel z nabídky (student ho smazal nebo ho nahradilo přeplánování).
  /// Zruší se i výběr, jinak by hovor začal scénářem, který na displeji už není.
  void _dropVanishedScenario(List<Scenario>? offered) {
    final tutor = ref.read(voiceTutorAgentProvider);
    final id = tutor.selectedScenarioId;
    final inCall = tutor.status != TutorState.idle && tutor.status != TutorState.error;
    if (offered == null || id == null || id <= 0 || inCall) return;
    if (!offered.any((s) => s.id == id)) _tutor.selectScenario(0, '');
  }

  Future<void> _generateScenarios() async {
    setState(() => _isGeneratingScenarios = true);
    try {
      await ref.read(scenarioPlannerAgentProvider).planScenarios();
    } finally {
      if (mounted) {
        setState(() => _isGeneratingScenarios = false);
      }
    }
  }

  void _onModeChanged(TopicMode mode, VoiceTutorState tutorState) {
    setState(() => _selectedMode = mode);
    switch (mode) {
      case TopicMode.prepared:
        _tutor.selectScenario(0, '');
      case TopicMode.scenarios:
        if (tutorState.scenarioContext == '__free_talk__') {
          _tutor.selectScenario(0, '');
        }
      case TopicMode.freeTalk:
        _tutor.selectScenario(-1, '__free_talk__');
      case TopicMode.lesson:
        _tutor.selectLesson();
    }
  }

  /// Aktivní režim: vybraný scénář nebo volný hovor mají přednost před zvolenou záložkou.
  TopicMode _activeMode(VoiceTutorState state) {
    if (state.lessonMode) return TopicMode.lesson;
    if (state.scenarioContext == '__free_talk__') return TopicMode.freeTalk;
    if (state.selectedScenarioId != null && state.selectedScenarioId! > 0) {
      return TopicMode.scenarios;
    }
    return _selectedMode;
  }

  void _interruptTutor() {
    HapticFeedback.lightImpact();
    _tutor.interruptPlayback();
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Tutor ztišen – můžeš mluvit'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  /// Ohlásí kartičku, kterou student splnil v hovoru, a po konci hovoru jejich počet.
  void _announceConversationCards(VoiceTutorState? previous, VoiceTutorState next) {
    final before = previous?.completedCards.length ?? 0;
    final messenger = ScaffoldMessenger.of(context);
    if (next.completedCards.length > before) {
      final targets = next.completedCards
          .sublist(before)
          .map((card) => '„${card.english}“')
          .join(', ');
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(
          content: Text('🃏 Kartička splněna v hovoru: $targets'),
          duration: const Duration(seconds: 3),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
    final callEnded = previous != null &&
        previous.status != TutorState.idle &&
        next.status == TutorState.idle;
    if (callEnded && (next.completedCards.isNotEmpty || next.lessonCards.isNotEmpty)) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            next.lessonCards.isNotEmpty
                ? '🎓 Lekce: splněno ${next.lessonCompleted} z ${next.lessonCards.length} výrazů. '
                    'Splněné kartičky už dnes opakovat nemusíš.'
                : '🃏 Kartičky splněné v hovoru: ${next.completedCards.length}. '
                    'Dnes už je v kartičkách opakovat nemusíš.',
          ),
          duration: const Duration(seconds: 6),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final tutorState = ref.watch(voiceTutorAgentProvider);
    final directorState = ref.watch(voiceDirectorAgentProvider);
    final audioController = ref.watch(audioSessionControllerProvider);
    final waveColor = AppTheme.orbColorForState(tutorState.status.orbKey);

    final isIdle = tutorState.status == TutorState.idle ||
        tutorState.status == TutorState.error;
    final isActive = !isIdle;

    ref.listen(voiceTutorAgentProvider, _announceConversationCards);
    ref.listen(availableScenariosProvider, (_, offered) => _dropVanishedScenario(offered.value));

    // Aktivní volume stream dle stavu
    final Stream<double>? activeVolumeStream =
        (tutorState.status == TutorState.listening)
            ? audioController.captureVolumeStream
            : (tutorState.status == TutorState.speaking)
                ? audioController.playbackVolumeStream
                : null;

    final hasMessages = tutorState.messages.isNotEmpty ||
        tutorState.currentTranscript.isNotEmpty ||
        tutorState.studentTranscript.isNotEmpty;
    final tip = directorState.currentTip;
    final repeatTarget = directorState.repeatTarget;
    final cardCue = directorState.activeCardCueCz;
    final combinedTip = [
      if (tip != null && tip.isNotEmpty) tip,
      if (cardCue != null && cardCue.isNotEmpty)
        tip != null && tip.isNotEmpty
            ? '🃏 Zkus zapojit: „$cardCue“'
            : '🃏 Zkus v odpovědi použít: „$cardCue“',
    ].join('\n');

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            // ── Adaptivní hlavička (plynulý přechod z velkého banneru do úzké lišty) ─
            TutorHeader(
              tutorState: tutorState,
              waveColor: waveColor,
              activeVolumeStream: activeVolumeStream,
              isIdle: isIdle,
              title: _callTitle(tutorState),
              onInterruptTutor: _interruptTutor,
            ),

            // ── Chybová zpráva ────────────────────────────────────────────────
            if (tutorState.errorMessage.isNotEmpty)
              TutorErrorBanner(tutorState.errorMessage),

            // ── Průběh lekce s kartičkami ─────────────────────────────────────
            if (isActive && tutorState.lessonCards.isNotEmpty)
              LessonProgressBanner(
                completed: tutorState.lessonCompleted,
                total: tutorState.lessonCards.length,
                finished: tutorState.lessonFinished,
              ),

            // ── Hlavní konverzační prostor (bubliny + live přepis) ────────────
            Expanded(
              child: !hasMessages && isIdle
                  ? _buildSessionSetup(tutorState)
                  : _buildConversation(tutorState, isActive),
            ),

            // ── Věta k zopakování po opravě chyby má přednost před běžnou nápovědí ───────────────
            if (isActive && repeatTarget != null && repeatTarget.isNotEmpty)
              RepeatTargetBanner(
                sentence: repeatTarget,
                onDismiss: () =>
                    ref.read(voiceDirectorAgentProvider.notifier).dismissTip(),
              )
            // ── Asistivní vizuální nápověda pro studenta (Voice Director) ─────────
            else if (isActive && combinedTip.isNotEmpty)
              DirectorTipBanner(
                tip: combinedTip,
                onDismiss: () =>
                    ref.read(voiceDirectorAgentProvider.notifier).dismissTip(),
              ),

            // ── Spodní ovládací panel ──────────────────────────────────────────
            TutorControls(
              status: tutorState.status,
              isActive: isActive,
              onTogglePause: () {
                if (tutorState.status == TutorState.paused) {
                  _tutor.resumeSession();
                } else {
                  _tutor.pauseSession();
                }
              },
              onMainPressed: () {
                if (isIdle) {
                  _tutor.startSession();
                } else {
                  _tutor.stopSession();
                }
              },
              onChangeTopic: () {
                _tutor.forceTopicChange();
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Měním téma konverzace...'),
                    duration: Duration(seconds: 2),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  /// Název probíhajícího hovoru v hlavičce: lekce, volný pokec, scénář nebo připravené téma.
  String _callTitle(VoiceTutorState state) {
    if (state.lessonMode) return 'Lekce s kartičkami';
    if (state.scenarioContext == '__free_talk__') return 'Volný pokec';
    final scenarioId = state.selectedScenarioId;
    if (scenarioId != null && scenarioId > 0) {
      final scenarios = ref.watch(availableScenariosProvider).value ?? const <Scenario>[];
      for (final s in scenarios) {
        if (s.id == scenarioId) return s.title;
      }
      return 'Scénář';
    }
    return ref.watch(topicPreparationAgentProvider).topic?.title ?? 'Připravené téma';
  }

  // ── Prázdný stav před zahájením konverzace (Výběr tématu a scénářů) ───────
  Widget _buildSessionSetup(VoiceTutorState tutorState) {
    final activeMode = _activeMode(tutorState);

    final Widget tabContent;
    switch (activeMode) {
      case TopicMode.prepared:
        tabContent = const TopicOffersTab();
      case TopicMode.scenarios:
        tabContent = ScenariosTab(
          key: const ValueKey('scenarios_view'),
          scenarios: ref.watch(availableScenariosProvider).value ?? const <Scenario>[],
          selectedScenarioId: tutorState.selectedScenarioId,
          isGeneratingScenarios: _isGeneratingScenarios,
          onGenerateScenarios: _generateScenarios,
          onToggleScenario: (scenario, wasSelected) {
            if (wasSelected) {
              _tutor.selectScenario(0, '');
            } else {
              _tutor.selectScenario(scenario.id, scenario.tutorInstruction);
            }
          },
          onDeleteScenario: _deleteScenario,
          customScenarioController: _customScenarioController,
          isCreatingCustomScenario: _isCreatingCustomScenario,
          onCreateCustomScenario: _createCustomScenario,
        );
      case TopicMode.freeTalk:
        tabContent = const FreeTalkTab(key: ValueKey('free_talk_card'));
      case TopicMode.lesson:
        tabContent = const LessonTab(key: ValueKey('lesson_card'));
    }

    final dueCards = ref.watch(dueFlashcardsProvider).value ?? const <Flashcard>[];
    final lessonCardsCount = conversationCardsFromDue(dueCards).cards.take(VoiceTutorAgent.lessonCardCount).length;

    return SessionSetupView(
      activeMode: activeMode,
      onModeChanged: (mode) => _onModeChanged(mode, tutorState),
      tabContent: tabContent,
      lessonCardsCount: lessonCardsCount,
    );
  }

  Widget _buildConversation(VoiceTutorState tutorState, bool isActive) {
    final messages = tutorState.messages;
    // Co právě vzniká: řeč tutora a řeč studenta (ta je za ní, když student tutorovi skočil do řeči)
    final live = [
      if (tutorState.currentTranscript.isNotEmpty) ChatMessage(tutorState.currentTranscript, isUser: false),
      if (tutorState.studentTranscript.isNotEmpty) ChatMessage(tutorState.studentTranscript, isUser: true),
    ];
    final isPaused = tutorState.status == TutorState.paused;

    return ShaderMask(
      shaderCallback: (Rect bounds) {
        return LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.transparent,
            Colors.white,
            Colors.white,
          ],
          stops: const [0.0, 0.08, 1.0],
        ).createShader(bounds);
      },
      blendMode: BlendMode.dstIn,
      child: FollowEndScroll(
        builder: (context, controller) => ListView.builder(
          controller: controller,
          padding: EdgeInsets.fromLTRB(16, isActive ? 12 : 24, 16, 16),
          itemCount: messages.length + live.length,
          itemBuilder: (context, index) {
            final isLive = index >= messages.length;

            // Dynamická opacity pro vizuální hloubku (při pauze plně čitelné)
            final distanceFromEnd = messages.length - index;
            final double opacity = isPaused || isLive
                ? 1.0
                : (1.0 - (distanceFromEnd * 0.06)).clamp(0.55, 1.0);

            // Vznikající i hotová zpráva mají na stejném místě stejnou bublinu, takže po
            // domluvení jen zmizí kurzor. Při pauze nebliká.
            return AnimatedOpacity(
              duration: const Duration(milliseconds: 400),
              opacity: opacity,
              child: ChatBubble(
                message: isLive ? live[index - messages.length] : messages[index],
                cursor: !isLive ? null : (isPaused ? kAlwaysCompleteAnimation : _cursorController),
              ),
            );
          },
        ),
      ),
    );
  }
}
