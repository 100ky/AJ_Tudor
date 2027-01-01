# 🧪 Testovací sada AJ Tudor

Tato složka obsahuje komplexní sadu automatizovaných unit, widget a integračních testů pro aplikaci **AJ Tudor**.

---

## 📂 Struktura testů

Složka kopíruje `lib/`: soubor `lib/X/y.dart` ověřuje `test/X/y_test.dart`. V Dartu je to běžná zvyklost a test ke kódu se podle ní najde bez hledání. Umístění hlídá `architecture_test.dart`. Do nainstalované aplikace se testy nedostanou.

```
test/
├── core/                                                 # Jádro aplikace
│   ├── utils/
│   │   ├── calendar_days_test.dart                       # Kolik dní je mezi dvěma dny v kalendáři, i přes změnu času
│   │   ├── english_word_forms_test.dart                  # Tvary anglických slov (koncovky, nepravidelná slovesa a množná čísla)
│   │   ├── logger_test.dart                              # Log lekce (bez šumu, přežije restart), mazání starých logů, API klíč se do logu nedostane
│   │   └── result_test.dart                              # Typ Result<T> a zpracování chyb
│   ├── widgets/
│   │   └── glass_container_test.dart                     # Povrch karty (plná výplň bez rozmazání, rozměry, okraj, gradient)
│   └── config_providers_test.dart                        # Model pro chat: uložená volba, nástupce modelu, který z nabídky zmizel, řady modelů k sobě sedí
├── data/                                                 # Databáze, modely a repozitáře
│   ├── database/
│   │   └── app_database_test.dart                        # Převod databáze ze starších verzí: schéma z července 2026, databáze z telefonu (schéma 5 a 6), přerušený převod, jednorázová oprava kartiček
│   ├── models/
│   │   ├── progress_trends_test.dart                     # Co se zlepšuje: chyby podle druhu (průměr i počty), podíl řeči, gramatický cíl lekce
│   │   ├── sentence_highlight_test.dart                  # Výraz z kartičky ve větě i v jiném tvaru: podtržení na rubu, věta s mezerou na líc, věta pro lekci
│   │   ├── skill_profile_test.dart                       # Profil dovedností: chyby na 100 slov, slova na chybu, historie pro graf, lepší/stejně/horší
│   │   └── srs_scheduler_test.dart                       # SRS plánovač (intervaly, mastery, meze)
│   └── repositories/
│       ├── drill_repository_test.dart                    # Věty z Drilu: kdy se nezvládnutá vrátí, pořadí, jen k vybranému tématu, poslední procvičené
│       ├── flashcard_repository_test.dart                # Kartičky: duplicity (i při současném uložení), SRS hodnocení, návrat naučených kartiček, statistiky, heuristiky
│       ├── profile_repository_test.dart                  # Paměť, slovní zásoba, chyby, fakta „O mně“, připravené téma
│       ├── scenario_repository_test.dart                 # Scénáře (náhrada naplánovaných, vlastní scénář zůstává, použití, smazání)
│       ├── session_repository_test.dart                  # Lekce, transkripty, chyby, nahlášené problémy, smazání lekce (kartičky z ní zůstanou)
│       └── topic_history_repository_test.dart            # Evidence témat: uložení, náhrada při opakovaném rozboru, smazání
├── features/                                             # Obrazovky podle záložek
│   ├── call/                                             # Hovor
│   │   ├── widgets/
│   │   │   └── fluid_voice_wave_test.dart                # Vykreslování audio křivky (waveform, plynulé animace)
│   │   └── call_screen_test.dart                         # Hlasový tutor (výběr druhu hovoru včetně Lekce, nabídka témat, smazání vlastního scénáře, průběh lekce, transkript, rostoucí text studenta, posouvání chatu, volání, audio)
│   ├── chat/                                             # Bubliny a překlad slov
│   │   ├── chat_bubble_test.dart                         # Bublina v hovoru a drilu: stejný text obou stran, na konci řeči nic neposkočí, zkopírování, přehrání zprávy tutora
│   │   ├── interactive_tutor_text_test.dart              # Klepnutí, výběr fráze podržením, scroll přes text, čeština, stejné mezery, označení v rostoucím textu
│   │   ├── phrase_selection_test.dart                    # Fráze v okně překladu: celá slova, klepnutý výskyt, rozšíření do stran
│   │   ├── tutor_text_tokens_test.dart                   # Dělení textu na slova, tučný text, které slovo je česky
│   │   ├── word_translation_controller_test.dart         # Okno překladu: chyba a opakování, uložení (slovo studenta bez věty), přesun a vrácení kartičky
│   │   └── word_translation_sheet_test.dart              # Okno překladu: zobrazení, rozšíření fráze, uložení, pozastavení a obnovení hovoru
│   ├── drill/                                            # Dril
│   │   ├── widgets/
│   │   │   └── drill_input_bar_test.dart                 # Bublina „tutor přemýšlí“ nepřeteče na úzkém displeji
│   │   ├── drill_reply_test.dart                         # Čtení odpovědi modelu v drilu: výsledky vět, nové věty jen v novém kole nebo na prosbu, řešení skrytá před modelem, rozbitá odpověď
│   │   ├── drill_screen_test.dart                        # Gramatická cvičebna: co se procvičuje a co se vrací, výsledek a další věty, nový pokus po chybě
│   │   └── grammar_drill_controller_test.dart            # Controller drilu: výběr druhu chyby, každé kolo z jiné chyby, celá konverzace pro model, výsledky a pořadí vět, věty z minula, dotaz bez odpovědi, restart
│   ├── flashcards/                                       # Kartičky
│   │   ├── widgets/
│   │   │   └── srs_rating_bar_test.dart                  # Termíny na tlačítkách hodnocení odpovídají plánovači
│   │   ├── answer_recorder_test.dart                     # Mluvená odpověď na kartičku: příliš krátká nahrávka, nahrávka bez řeči
│   │   ├── card_answer_test.dart                         # Odpověď na kartičku: shoda s rubem, výsledek a doporučené hodnocení podle posudku i bez něj
│   │   ├── card_explanation_resolver_test.dart           # Vysvětlení výrazu na rubu (zástupné texty, příprava, selhání)
│   │   ├── card_front_resolver_test.dart                 # Česká zadání karet a překlad starých zadání
│   │   ├── flashcards_controller_test.dart               # Mluvená odpověď jinými slovy (správná se uzná, jinak platí výslovnost)
│   │   ├── flashcards_screen_test.dart                   # Cvičebna kartiček, otočení až po odpovědi, „Nevím“, SRS hodnocení, TTS, věta s mezerou na líci, posudek synonyma, rub s vysvětlením
│   │   └── review_session_test.dart                      # Průběh opakování (pořadí, počítadla, kartička vrácená „Znovu“, odebrání karty)
│   ├── navigation/                                       # Spodní lišta
│   │   └── main_screen_test.dart                         # Hlavní obrazovka se spodní lištou (5 záložek, Hovor uprostřed), API klíč warning, téma až po načtení klíče
│   ├── progress/                                         # Pokrok
│   │   ├── history/                                      # Historie lekcí
│   │   │   ├── lesson_history_tab_test.dart              # Historie lekcí v Pokroku po dnech, detail lekce, mazání podržením i z detailu
│   │   │   ├── session_detail_controller_test.dart       # Chat nad lekcí (kontext posledních 10 replik), nahlášení problému, mazání lekce
│   │   │   └── transcript_bubble_test.dart               # Replika v historii: stejný text obou stran, nahlášení problému vlajkou i podržením
│   │   └── progress_screen_test.dart                     # Přehled pokroku, co se zlepšuje (víc je líp), na čem pracovat, rozbalovací podrobnosti, souhrn
│   └── settings/                                         # Profil
│       ├── profile_settings_controller_test.dart         # Reset paměti: co smaže a co zůstane
│       └── settings_screen_test.dart                     # Nastavení API klíče, připomínky a povolení notifikací (vzhled je jen tmavý), čitelné popisky na úzkém displeji
├── helpers/                                              # Pomůcky pro ostatní testy
│   └── fake_gemini.dart                                  # Falešné REST jádro, API klíč, odpovědi a chyby Gemini pro ostatní testy
├── services/                                             # Služby a agenti
│   ├── agents/
│   │   ├── voice_tutor/
│   │   │   ├── background_sound_gate_test.dart           # Rádio v pozadí: zvednutí prahu nad tišší zvuk, tichá místnost beze změny, začátek hovoru s rádiem, pauzy, rána, log hlasitosti
│   │   │   ├── conversation_cards_test.dart              # Kartičky v hovoru: porovnání výrazu i v jiném tvaru, jednoslovné cíle pro rozhodčího, zopakování po tutorovi, zásoba pro režiséra, druh kartičky, krátká slova v lekci, co je výraz na novou kartičku
│   │   │   ├── due_conversation_cards_test.dart          # Dnešní kartičky pro hovor: věta s výrazem, ze které tutor v lekci zadává
│   │   │   ├── lesson_card_judge_test.dart               # Rozhodčí kartiček v lekci (odpověď modelu, chyby, bez klíče)
│   │   │   ├── pre_roll_buffer_test.dart                 # Úvod řeči před activityStart (limit bajtů, vyprázdnění)
│   │   │   ├── session_metrics_test.dart                 # Metriky lekce: reakční doba tutora od konce řeči, počet replik studenta, délka otázek tutora
│   │   │   ├── speech_activity_detector_test.dart        # Detekce řeči (prahy, hystereze, adaptace na šum, délka hlasu)
│   │   │   ├── student_utterance_test.dart               # Replika studenta (průběžný, živý a opravný přepis, co se smí ukázat, znovuotevření, limit zvuku)
│   │   │   ├── topic_question_test.dart                  # Délka otázek tutora k tématu: co je otázka, kdy přijde připomenutí, úroveň B2 bez omezení
│   │   │   ├── tutor_text_analysis_test.dart             # Čištění přepisu, počet slov, opakování tutora (až od 2 shod), věta k zopakování po opravě
│   │   │   └── tutor_timers_test.dart                    # Časovače tutora (spuštění, zrušení, cancelAll)
│   │   ├── memory_manager_agent_test.dart                # Analýza session, Structured Outputs, zvládnuté chyby podle čísel, fakta, přepis v cizím jazyce, zkrácení paměti, nejvýš 6 kartiček z lekce a jen krátké výrazy, druh chyby, ustálená úroveň, počty slov, zápis rozboru v jedné transakci, nedokončený rozbor (bez sítě, při přetížení všech modelů nebo přerušený ukončením aplikace) přežije restart
│   │   ├── scenario_planner_agent_test.dart              # Plánování scénářů, integrace slabých kartiček, vlastní scénáře (přežijí další plánování)
│   │   ├── topic_preparation_agent_test.dart             # Nabídka tří témat (z konkrétní minulé lekce, náhodné, ze zpráv): náhrada za použité, čerstvost, výměna a výběr, zpráva se nenabídne dvakrát, střídání oblastí, jedna příprava naráz, fakta z historie
│   │   ├── voice_director_agent_test.dart                # Režisér konverzace (cooldown, tipy, briefing pro reconnect, vpletená kartička)
│   │   └── voice_tutor_agent_test.dart                   # Stavový automat tutora, ruční detekce řeči (activityStart/End), průběžný text studenta (pauza, odmlka, výpadek, konec hovoru), opravný přepis, reconnect a lhůta na odpověď, fronta pokynů, start/stop, nepovedený start (klíč, databáze, mikrofon), kdy se spotřebuje scénář, úvodní replika na pomalé síti, metriky lekce (reakční doba, repliky studenta), souvislý hovor, ztišení tutora klepnutím, klepnutí během ukončování lekce, pauza, odchod do jiné aplikace (ztráta sítě, návrat, lekce zapsaná k rozboru), detekce opakování a krátkých odpovědí, kartičky splněné v hovoru (včetně jednoslovných přes rozhodčího), lekce s kartičkami
│   ├── gemini/
│   │   ├── card_answer_judge_test.dart                   # Posudek odpovědi na kartičku (tvar dotazu, chyby, bez klíče)
│   │   ├── flashcard_generation_service_test.dart        # Kartičky z chyb, migrace starých zadání, překlad
│   │   ├── gemini_batch_client_test.dart                 # Tvar dotazu i s konverzací, záložní modely, druhy úloh, bez sítě, zaseknuté spojení, klienti podle úlohy
│   │   ├── gemini_live_client_test.dart                  # Zprávy pro server i ze serveru, ztišený tah tutora, vynucený reconnect, spojení, které se do 10 s nepřipraví, další řeč až po potvrzení konce předchozí, souvislý hovor (token a komprese v nastavení spojení, navázání po výpadku, server ještě drží staré spojení, odmítnutí serverem, přetížený server)
│   │   ├── gemini_rest_core_test.dart                    # Třídění chyb, dekódování JSON, API klíč v hlavičce místo adresy
│   │   ├── gemini_tts_service_test.dart                  # Gemini TTS, audio cache, zvuk z WAV odpovědi (bez hlavičky a C2PA)
│   │   ├── live_caption_client_test.dart                 # Průběžný přepis řeči studenta: úseky, text před připojením, výpadek uprostřed řeči, nezdary za sebou, hezitační zvuky
│   │   ├── live_protocol_test.dart                       # Čtení zpráv Gemini Live (pořadí událostí, chyby, neznámá pole), nastavení spojení
│   │   ├── model_waterfall_test.dart                     # Střídání modelů: další model po chybě, bez sítě, odmítnutý klíč, rostoucí cooldown, denní a minutový limit
│   │   ├── pronunciation_service_test.dart               # Analýza výslovnosti, záložní modely (po přetížení všech se zkusí znovu všechny)
│   │   ├── speech_transcription_service_test.dart        # Opravný přepis (WAV, kontext tutora, ticho, záložní modely)
│   │   └── translation_service_test.dart                 # Překladový servis a disková cache
│   ├── prompt/
│   │   ├── live_tutor_prompts_test.dart                  # Pokyny během hovoru (úvodní zpráva, skryté instrukce, průběh lekce)
│   │   ├── system_prompt_builder_test.dart               # Sestavování promptů (tutor, režim Lekce, CEFR, drill, schémata, fakta, rozbor neradí méně opravovat, student nerozumí otázce, příprava témat a zprávy)
│   │   └── task_prompts_test.dart                        # Krátké úlohové prompty (překlad, výslovnost, dril)
│   ├── system/
│   │   ├── backup_service_test.dart                      # Validace SQLite hlavičky, export zálohy přes SQLite Backup API i při otevřeném spojení, obnova ze zálohy (ověření souboru, původní data v .bak, otevřené spojení čte nová data), pravidla zálohy Androidu
│   │   └── notification_service_test.dart                # Čas připomínky v místním pásmu a při změně času, přijímače v manifestu
│   └── topics/
│       ├── lesson_topics_test.dart                       # Parsování témat z rozboru lekce (limit, neznámé oblasti, duplicity)
│       ├── news_feed_service_test.dart                   # Zprávy z RSS: text, odkaz a čas, nejvýš dva dny staré, každá jednou, text článku ze stránky, výběr z kanálů, paměť nabídnutých (bez sítě)
│       ├── past_lesson_loader_test.dart                  # Co student říkal v minulých lekcích k oblastem z plánu (bez krátkých a opakovaných vět, limit délky)
│       ├── prepared_topic_test.dart                      # Uložení nabídky témat a výběru, čtení záznamu ze starší verze, popisky
│       ├── topic_history_backfill_test.dart              # Jednorázové zpětné zařazení starších lekcí do oblastí témat, i do neúplné evidence
│       ├── topic_plan_loader_test.dart                   # Načtení plánu témat (ochrana před prázdnou evidencí před backfillem)
│       └── topic_planner_test.dart                       # Plánovač témat s rostoucími odstupy (2, 4, 7 dní) a nabídkou oblastí, téma z minulých lekcí přednostně z posledních 30 dní
├── tool/                                                 # Nástroje mimo aplikaci
│   └── prompt_eval/
│       ├── checks_test.dart                              # Automatické kontroly testu promptu tutora (otázky, opravy, odbočení, opakování, zadání kartičky česky)
│       └── common_test.dart                              # Limit požadavků testu promptu, modely rozhodčího a vyčerpaný denní limit
├── architecture_test.dart                                # Pravidla struktury z docs/vyvoj.md: směr závislostí, umístění testů, délka souborů, názvy modelů na jednom místě, jediná místa s Dio, klíč mimo adresu, prompty bez Flutteru
└── README.md                                             # Tento průvodce testováním
```

---

## 🚀 Jak spouštět testy

### 1. Spuštění všech testů
```bash
flutter test
```

### 2. Spuštění konkrétní skupiny testů
```bash
# Pouze testy jedné záložky, třeba Hovoru
flutter test test/features/call/

# Pouze bubliny a překlad slov
flutter test test/features/chat/

# Pouze testy obrazovek a funkcí (features)
flutter test test/features/

# Pouze testy datové vrstvy a repozitáře
flutter test test/data/

# Pouze testy služeb a agentů
flutter test test/services/

# Pouze testy jádra (core)
flutter test test/core/
```

### 3. Spuštění konkrétního testovacího souboru
```bash
# Obrazovky
flutter test test/features/call/call_screen_test.dart
flutter test test/features/progress/history/lesson_history_tab_test.dart
flutter test test/features/progress/progress_screen_test.dart
flutter test test/features/flashcards/flashcards_screen_test.dart
flutter test test/features/settings/settings_screen_test.dart

# Repozitáře a backend logika
flutter test test/data/repositories/session_repository_test.dart
flutter test test/services/agents/memory_manager_agent_test.dart
flutter test test/services/agents/scenario_planner_agent_test.dart
flutter test test/services/agents/topic_preparation_agent_test.dart
flutter test test/services/prompt/system_prompt_builder_test.dart
flutter test test/services/system/backup_service_test.dart
```

### 4. Spuštění testů s generováním coverage reportu
```bash
flutter test --coverage
```
Report se vygeneruje do `coverage/lcov.info`. Pro vizualizaci v HTML lze použít nástroj `genhtml`:
```bash
genhtml coverage/lcov.info -o coverage/html
```

---

## 🛠️ Použité testovací knihovny a postupy

- **`flutter_test`**: Oficiální testovací framework Flutteru pro unit a widget testy.
- **`mocktail`**: Typově bezpečný mocking framework bez nutnosti generování kódu (`build_runner`).
- **`flutter_riverpod`**: Pro testování providerů s `ProviderScope` overrides.
- **`drift/native.dart`**: In-memory SQLite (`NativeDatabase.memory()`) pro reálné a deterministické testy databáze bez mockování dotazů.
- **Nekonečné animace (Repeating Tickers)**:
  - Komponenty jako `FluidVoiceWave` nebo obrazovky s blikajícím kurzorem mají opakující se tickery (`.repeat()`).
  - V těchto testech se **nepoužívá** `tester.pumpAndSettle()`, nýbrž časově omezené pumpování `await tester.pump(const Duration(milliseconds: 300))`.
- **Vyprázdnění Drift časovačů (`drainTimers`)**:
  - Drift plánuje makro-timer při uzavření streamů. Na konci testů je strom odpojen a vyprázdněn pomocí `drainTimers(tester)`.

---

## ✍️ Šablona pro psaní nových testů

Při psaní nového widget testu s Riverpodem a Driftem postupujte podle tohoto vzoru:

```dart
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:aj_tudor/core/app_theme.dart';
import 'package:aj_tudor/data/database/app_database.dart';
import 'package:aj_tudor/data/repositories/session_repository.dart';
import 'package:aj_tudor/core/config_providers.dart';
import 'package:aj_tudor/data/data_providers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late SessionRepository repo;
  late SharedPreferences prefs;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repo = SessionRepository(db);
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  tearDown(() async {
    await db.close();
  });

  Future<void> drainTimers(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  }

  void configureViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Widget buildTestWidget({required Widget child}) {
    return ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        databaseProvider.overrideWithValue(db),
        sessionRepositoryProvider.overrideWithValue(repo),
      ],
      child: MaterialApp(
        theme: AppTheme.darkTheme,
        home: child,
      ),
    );
  }

  testWidgets('renders component successfully', (WidgetTester tester) async {
    configureViewport(tester);
    await tester.pumpWidget(buildTestWidget(child: const MyWidget()));
    await tester.pumpAndSettle();

    expect(find.byType(MyWidget), findsOneWidget);

    await drainTimers(tester);
  });
}
```
