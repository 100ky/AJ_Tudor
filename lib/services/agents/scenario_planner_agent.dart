import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/data_providers.dart';
import '../gemini/gemini_providers.dart';
import '../../data/database/app_database.dart';
import '../../core/utils/logger.dart';
import '../prompt/system_prompt_builder.dart';
import '../prompt/task_prompts.dart';
import '../topics/topic_history_backfill.dart';
import '../topics/topic_plan_loader.dart';

/// Agent odpovědný za plánování a generování personalizovaných konverzačních scénářů.
/// 
/// Na základě profilu studenta (zájmy, opakující se gramatické chyby, aktuální slovní zásoba,
/// cílová úroveň angličtiny a briefing z minulých lekcí) generuje v dávkovém režimu
/// 3 nové konverzační scénáře (role-play), které uloží do databáze jako dostupné lekce pro uživatele.
class ScenarioPlannerAgent {
  /// Reference na Riverpod kontejner pro přístup ke službám a repozitářům.
  final Ref _ref;

  /// Inicializuje plánovače scénářů.
  ScenarioPlannerAgent(this._ref);

  /// Spustí proces plánování nových personalizovaných scénářů pro studenta.
  /// 
  /// Metoda načte aktuální data profilu studenta, sestaví specifický prompt pro Gemini,
  /// odešle dotaz na Gemini Batch Client s vynuceným JSON schématem a získané scénáře
  /// uloží do databáze (předchozí nevyužité scénáře jsou nahrazeny novými, vlastní zůstanou).
  Future<void> planScenarios() async {
    L.i('Zahajuji plánování scénářů...');
    
    final profileRepo = _ref.read(profileRepositoryProvider);
    final scenarioRepo = _ref.read(scenarioRepositoryProvider);
    final flashcardRepo = _ref.read(flashcardRepositoryProvider);
    final gemini = _ref.read(geminiBatchClientProvider);
    
    if (gemini == null) {
      L.e('Gemini Batch Client není k dispozici (chybí API klíč). Generování scénářů zrušeno.');
      return;
    }

    try {
      // 1. Načtení aktuálního profilu uživatele a problematických kartiček z databáze
      final profile = await profileRepo.getUserProfile();
      if (profile == null) {
        L.w('Uživatelský profil nebyl nalezen, plánování scénářů nelze spustit.');
        return;
      }

      final allCards = await flashcardRepo.getAllFlashcards();
      final strugglingTopics = allCards
          .where((c) => c.masteryScore < 0.6)
          .map((c) => '${c.frontText} (Správně: ${c.backText})')
          .take(5)
          .join(', ');

      String combinedErrors = profile.recurringErrors;
      if (strugglingTopics.isNotEmpty) {
        combinedErrors = combinedErrors.isNotEmpty && combinedErrors != '[]'
            ? '$combinedErrors, Problémy z kartiček: $strugglingTopics'
            : 'Problémy z kartiček: $strugglingTopics';
      }

      // Evidence témat ze starších lekcí (pokud ještě neproběhla)
      await _ref.read(topicHistoryBackfillProvider).ensure();

      // 2. Příprava promptu s parametry uživatele
      final prompt = SystemPromptBuilder.buildScenarioPlannerPrompt(
        userInterests: profile.topicPreferences,
        recentErrors: combinedErrors,
        currentVocabulary: profile.vocabulary,
        targetLevel: profile.targetLevel,
        memoryBriefing: profile.memoryBriefing,
        // Každý scénář z jiné oblasti, kterou plánovač témat nabízí (dřív vyšly tři IT scénáře)
        plan: await loadTopicPlan(_ref),
      );

      // 3. Odeslání dotazu a generování pomocí Structured Outputs (JSON Schema)
      final result = await gemini.sendMessage(
        'Vygeneruj 3 nové scénáře na základě mého profilu.',
        systemPrompt: prompt,
        responseSchema: SystemPromptBuilder.getScenarioResponseSchema(),
      );

      // Dekódování strukturovaného JSON výsledku
      final data = jsonDecode(result);

      // 4. Parsování a uložení nově vygenerovaných scénářů do databáze
      if (data['scenarios'] != null && data['scenarios'] is List) {
        final List<Scenario> newScenarios = [];
        for (var s in data['scenarios']) {
          newScenarios.add(Scenario(
            id: 0, // Drift databáze automaticky přiřadí auto-increment ID
            externalId: s['id'] ?? 'unknown',
            title: s['title'] ?? 'Bez názvu',
            description: s['description'] ?? '',
            tutorInstruction: s['tutorInstruction'] ?? '',
            difficulty: s['difficulty'] ?? 'medium',
            isUsed: false,
            createdAt: DateTime.now(),
          ));
        }
        
        // Přepsání starých nepoužitých scénářů v databázi novými, kromě vlastních scénářů studenta
        await scenarioRepo.replaceScenarios(newScenarios);
        
        // ─── STRUKTUROVANÝ VÝPIS SCÉNÁŘŮ ───
        final scenarioItems = newScenarios.map((s) => 
          '${s.title} [${s.difficulty}] — ${L.truncate(s.description, 80)}'
        ).toList();
        L.blockList('SCENARIO', 'Vygenerované scénáře (${newScenarios.length})', scenarioItems);
      }

    } catch (e, stack) {
      L.e('Chyba při plánování scénářů', e, stack);
    }
  }

  /// Vygeneruje jeden personalizovaný scénář na základě uživatelova popisu tématu.
  ///
  /// [userHint] je stručný popis tématu v češtině (např. "objednávka jídla v restauraci").
  /// AI ho doladí a vytvoří z něj kompletní role-play scénář a uloží ho do databáze.
  Future<Scenario?> planCustomScenario(String userHint) async {
    L.i('Generuji vlastní scénář z popisu: "$userHint"');
    
    final profileRepo = _ref.read(profileRepositoryProvider);
    final scenarioRepo = _ref.read(scenarioRepositoryProvider);
    final gemini = _ref.read(geminiBatchClientProvider);
    
    if (gemini == null) {
      L.e('Gemini Batch Client není k dispozici. Generování zrušeno.');
      return null;
    }

    try {
      final profile = await profileRepo.getUserProfile();

      final prompt = TaskPrompts.customScenarioSystem(
        userHint: userHint,
        targetLevel: profile?.targetLevel ?? 'B1',
        recurringErrors: profile?.recurringErrors,
      );

      final result = await gemini.sendMessage(
        TaskPrompts.customScenarioRequest,
        systemPrompt: prompt,
        responseSchema: SystemPromptBuilder.getScenarioResponseSchema(),
      );

      final data = jsonDecode(result);

      if (data['scenarios'] != null && data['scenarios'] is List && (data['scenarios'] as List).isNotEmpty) {
        final s = data['scenarios'][0];
        final title = (s['title'] ?? userHint).toString();
        final description = (s['description'] ?? '').toString();
        final tutorInstruction = (s['tutorInstruction'] ?? '').toString();
        final difficulty = (s['difficulty'] ?? 'medium').toString();

        final createdScenario = await scenarioRepo.insertScenario(
          title: title.isNotEmpty ? title : userHint,
          description: description,
          tutorInstruction: tutorInstruction,
          difficulty: difficulty,
        );
        
        L.i('Vlastní scénář úspěšně vytvořen: "${createdScenario.title}" (ID: ${createdScenario.id})');
        return createdScenario;
      }
      return null;
    } catch (e, stack) {
      L.e('Chyba při generování vlastního scénáře', e, stack);
      return null;
    }
  }

  /// Smaže vlastní scénář studenta z nabídky.
  Future<void> deleteCustomScenario(int id) => _ref.read(scenarioRepositoryProvider).deleteScenario(id);
}

/// Poskytuje globální instanci [ScenarioPlannerAgent] napříč aplikací.
final scenarioPlannerAgentProvider = Provider<ScenarioPlannerAgent>((ref) => ScenarioPlannerAgent(ref));
