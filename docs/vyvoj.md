# AJ Tudor – návod pro vývoj

Struktura a pravidla projektu, spuštění, cesta zvuku v hovoru, kontrola změn, ruční test na telefonu a otevřené body. Krátké představení aplikace je v [`README.md`](../README.md).

---

## 🌟 Klíčové vlastnosti

- 🎙️ **Real-time hlasová konverzace (A2A)**: Obousměrný WebSocket přenos surového PCM audia přímo do modelu Gemini Live (výchozí `gemini-4-live`, ve zkoušce začal odpovídat do půl sekundy).
- 🤖 **Multi-agentní systém**:
  - **Voice Tutor Agent**: Řídí živý hlasový dialog, místní detekci řeči (VAD), která serveru ohlašuje začátek a konec řeči studenta, průběžný a opravný přepis replik studenta a ochranu proti repetici.
  - **Memory Manager Agent**: Po skončení lekce asynchronně analyzuje transkript pomocí *Structured Outputs (JSON)*, sleduje chyby, slovní zásobu a aplikuje Ebbinghausovu křivku zapomínání.
- 📝 **Inteligentní telemetrie chyb & Memory Pruning**: Po skončení hovoru `MemoryManagerAgent` přes *Structured Outputs (JSON)* provede detailní rozbor chyb, extrahuje nová slovíčka, odnaučuje zvládnuté jevy a automaticky vytváří kartičky (Smart Flashcards) k procvičení.
- 🗂️ **Smart Flashcards s opakováním (SRS)**: Kartička se otočí až po pokusu o odpověď (hlasem s hodnocením výslovnosti, napsáním, nebo „Nevím“), takže ji nejde ohodnotit bez zkoušení. Na líci je české zadání a věta z hovoru s mezerou, na rubu se uzná i správná odpověď jinými slovy („computer“ místo „PC“).
- 📊 **Sledování pokroku & Statistika**: Přehledné grafy (`fl_chart`), vývoj plynulosti (fluency score), historie lekcí a kartotéka chyb.
- 💾 **Lokální offline persistence**: Lokální SQLite databáze přes `Drift`, bezpečné ukládání API klíče přes `flutter_secure_storage`.

---

## 🏗️ Architektura a technologie

| Složka | Co v ní je |
|---|---|
| `lib/` | Kód aplikace |
| `test/` | Testy ve stejných složkách jako kód: `lib/X/y.dart` ověřuje `test/X/y_test.dart`. Do aplikace se nedostanou |
| `android/` | Obal pro Android: oprávnění, ikona, sestavení |
| `assets/` | Obrázky přibalené do aplikace |
| `docs/` | Tento návod, historie úprav a plán výuky |
| `tool/` | Test promptu tutora, spouští se ručně |

Všechno ostatní (`build/`, `.dart_tool/`, `.idea/`…) vytváří sestavení a editory. Git to ignoruje a VS Code to podle `.vscode/settings.json` neukazuje. Místo po sestavení uvolní `flutter clean`, další sestavení pak trvá déle.

```
lib/
├── main.dart, app.dart    # Vstupní bod a kořenový widget
├── core/                  # Sdílené jádro – nezávisí na žádné jiné části aplikace
│   ├── app_theme.dart     # Tmavý vzhled: barvy, písmo (AppTheme.font) a ThemeData
│   ├── config_providers.dart  # Nastavení aplikace a API klíč (Riverpod providery nad SharedPreferences)
│   ├── failure.dart       # Typy chyb (Failure)
│   ├── gemini_models.dart # Názvy modelů Gemini a jejich řady podle úlohy (GeminiModels)
│   ├── utils/             # Logger, Result, české tvary podle počtu (czechPlural), dny v kalendáři, tvary anglických slov (wordFormsPattern)
│   └── widgets/           # Prvky vzhledu: povrch karty (GlassContainer), skupina řádků a nadpisy (GroupedSection), přepínač (PillTabs), malý graf (Sparkline)
├── data/                  # Datová vrstva (Drift ORM, SQLite)
│   ├── database/          # Schéma Drift (AppDatabase, tabulky)
│   ├── models/            # Datové modely, SRS plánovač opakování kartiček a věta s výrazem z kartičky (sentence_highlight.dart)
│   ├── repositories/      # Repozitáře: lekce, profil studenta, scénáře, kartičky, věty z Drilu, evidence témat
│   └── data_providers.dart  # Providery databáze, repozitářů a datových streamů
├── features/              # Složka pro každou záložku aplikace: obrazovka skládá layout, části jsou ve widgets/, akce v *_controller.dart
│   ├── call/              # Hovor: výběr druhu hovoru, živý přepis, hlasová vlna a ovládání
│   ├── drill/             # Dril: překlad vět na nejčastější chybu (GrammarDrillController), čtení odpovědi modelu (DrillReply)
│   ├── flashcards/        # Kartičky: FlashcardsController, průběh opakování (ReviewSession), výslovnost, odpověď studenta (CardAnswer)
│   ├── progress/          # Pokrok: statistiky, grafy, přehled chyb a slovíček
│   │   └── history/       # Historie lekcí a detail lekce (SessionDetailController)
│   ├── settings/          # Profil: nastavení (API klíč, hlas, modely, záloha) a ProfileSettingsController
│   ├── navigation/        # Hlavní obrazovka se spodní lištou (Hovor uprostřed) a provider aktivní záložky
│   └── chat/              # Společné pro Hovor, Dril a historii: bublina a text zprávy (stejné pro tutora i studenta) a překlad slov (WordTranslationController)
└── services/              # Aplikační logika – každá služba má svůj provider ve stejném souboru/složce
    ├── agents/            # VoiceTutor, VoiceDirector, MemoryManager, ScenarioPlanner, TopicPreparation
    │   └── voice_tutor/   # Části hlasového tutora: detekce řeči (VAD), časovače, metriky, analýza přepisu, kartičky v hovoru
    ├── audio/             # Nahrávání mikrofonu (record) a přehrávání (flutter_pcm_sound)
    ├── gemini/            # Gemini Live (hovor GeminiLiveClient, průběžný přepis studenta LiveCaptionClient, zprávy live_protocol.dart), společné REST jádro, střídání modelů (ModelWaterfall) a služby (batch, TTS, výslovnost, překlad, opravný přepis, tvorba kartiček a posudek odpovědí)
    ├── prompt/            # Všechny prompty: SystemPromptBuilder (agenti), LiveTutorPrompts (pokyny během hovoru), TaskPrompts (krátké úlohy)
    ├── system/            # Wakelock, záloha databáze, denní připomínky (místní notifikace)
    └── topics/            # Evidence témat: katalog oblastí (TopicCatalog), plánovač s odstupy (TopicPlanner), zpětné doplnění ze souhrnů; nabídka témat před hovorem (TopicSelection), minulá lekce, na kterou téma navazuje (PastLesson), a zprávy z RSS i s textem článku (NewsFeedService)
```

### Pravidla struktury
- Závislosti vedou jedním směrem: `features → services → data → core`. Nižší vrstva nikdy neimportuje vyšší.
- Aplikace má jen tmavý vzhled („Noční studio“). Barvy a písmo berte z `AppTheme` (`AppTheme.font`, `textPrimary`, `surface`…), sdílené prvky z `core/widgets/`. Obsah patří do skupin řádků (`GroupedSection`), ne do samostatných barevných karet. Barva jen pro význam: stav hlasové vlny a lepší/horší u čísel. Ikona ovládacího prvku má vždy popisek nebo `tooltip`.
- Widgety nevolají AI ani nezapisují do databáze přímo. Jde to přes controller ve složce obrazovky, přes službu nebo přes agenta. Data z databáze čtou přes `StreamProvider`y v `data/data_providers.dart`.
- Soubor obrazovky jen skládá layout. Větší části patří do `widgets/`, akce do `*_controller.dart`.
- Provider služby leží ve stejném souboru nebo složce jako služba. Providery databáze, repozitářů a datových streamů jsou v `data/data_providers.dart`.
- Texty promptů jsou jen v `services/prompt/`.
- Názvy modelů Gemini patří jen do `core/gemini_models.dart`. Služba si vezme řadu podle úlohy (`GeminiModels.quality`, `background`, `interactive`…): první model je hlavní, další jsou záložní.
- Volání Gemini REST API jdou přes `GeminiRestCore` (`services/gemini/gemini_rest_core.dart`), které třídí chyby. Modely střídá a přetížené dočasně vynechává `ModelWaterfall` (`services/gemini/model_waterfall.dart`), vlastní smyčku přes modely služba nemá. Vlastní `Dio` jinde nevytvářejte. Výjimkou je `NewsFeedService`: zprávy stahuje z cizích webů a společný klient by jim poslal API klíč. API klíč posílá v hlavičce `x-goog-api-key`, do adresy požadavku nepatří (adresa se dostává do textu výjimek a tím do logu).
- Bezplatná úroveň má u `gemini-3.8-flash` a `gemini-3.6-flash` jen 20 požadavků denně, u flash-lite modelů 500 a u `gemini-3.8-flash-tts` 10. Často volané úlohy (režisér, překlad slov, výslovnost, dril) proto začínají flash-lite modely a 3.8 Flash zůstává pro rozbor po lekci, přípravu témat a scénáře. Opravný přepis běží u každé repliky studenta, proto taky začíná flash-lite a 3.6 Flash je až poslední záloha (dřív začínal 3.6 Flash a jedna lekce spotřebovala celý jeho denní limit). Vyčerpaný denní limit (odpověď 429 s `PerDay`) vyřadí model ve všech službách až do obnovy kvóty (půlnoc pacifického času, u nás 9:00), minutový limit na minutu.
- Test leží ve stejné složce jako kód, který ověřuje: k `lib/X/y.dart` patří `test/X/y_test.dart`. Nový případ přidejte do existujícího souboru.
- Soubor v `lib/` by neměl mít víc než zhruba 600 řádků. Výjimkou je generovaný `app_database.g.dart` a `system_prompt_builder.dart`.

### Použité balíčky (Dependencies)
- **State Management**: `flutter_riverpod`
- **Database & Storage**: `drift`, `sqlite3`, `flutter_secure_storage`, `shared_preferences`
- **Audio Pipeline**: `record` (PCM 16-bit 16kHz mono), `flutter_pcm_sound` (PCM 16-bit 24kHz mono)
- **Networking & AI**: `web_socket_channel` (Gemini Live WebSocket), `dio` (REST API pro analýzy)
- **UI & Grafy**: `fl_chart`, `google_fonts` (Hanken Grotesk), `wakelock_plus`

---

## 🚀 Jak aplikaci spustit

### 1. Požadavky
- [Flutter SDK](https://docs.flutter.dev/get-started/install) 3.47 nebo novější s Dartem 3.13 (ověřeno na Flutteru 3.47.5 s Dartem 3.13.4)
- Android Studio / VS Code s Flutter rozšířením. V Android Studiu nastavte cestu k Flutter SDK (např. `C:\flutter`) v *Settings → Languages & Frameworks → Flutter*.
- Android zařízení (fyzické zařízení je doporučeno pro testování mikrofonu a zvuku)
- **Google Gemini API klíč** (z [Google AI Studio](https://aistudio.google.com/))
- Na Windows potřebují pluginy symbolické odkazy. Když Flutter ohlásí „Building with plugins requires symlink support“, zapněte Režim pro vývojáře (*Nastavení → Systém → Pro vývojáře*).

### 2. Instalace závislostí
```bash
flutter pub get
```

### 3. Generování kódu (Drift)
Pokud měníte databázové tabulky, zvyšte `schemaVersion` v `data/database/app_database.dart` a vygenerujte kód. Chybějící tabulky a sloupce se v telefonu doplní při prvním otevření samy, jiné změny přidejte do `_upgrade` a otestujte v `test/data/database/app_database_test.dart`.
```bash
dart run build_runner build --delete-conflicting-outputs
```

### 4. Spuštění aplikace
```bash
flutter run
```

### 5. Nastavení API klíče v aplikaci
Po prvním spuštění přejděte na záložku **Profil** (Nastavení) a vložte svůj **Gemini API klíč**. Následně můžete okamžitě zahájit hlasovou konverzaci.

### 6. Záloha dat
Lekce, kartičky a nastavení zálohuje Android na účet Google, když je v telefonu záloha zapnutá, a po nové instalaci je vrátí. API klíč v záloze není, po obnově ho vložte znovu. Obnova funguje jen u aplikace podepsané stejným klíčem, ladicí verze sestavená na jiném počítači má jiný. Ruční zálohu do souboru vytvoříte v **Profil → Zálohování a obnova dat**.

Co se zálohuje, určují v `android/app/src/main/res/xml/` soubory `backup_rules.xml` (Android 11 a starší) a `data_extraction_rules.xml` (novější). Shodu obou seznamů a jméno databáze hlídá `backup_service_test.dart`.

---

## 🎙️ Jak funguje Gemini Live Audio Pipeline

1. **Vstup (Mikrofon)**: Aplikace snímá mikrofon na 16 000 Hz, 16-bit PCM Mono.
2. **Streaming do AI**: Každý audio blok je zakódován do Base64 a odeslán přes WebSocket ve formátu:
   ```json
   {
     "realtimeInput": {
       "audio": {
         "mimeType": "audio/pcm;rate=16000",
         "data": "<base64>"
       }
     }
   }
   ```
3. **Výstup z AI**: Model v reálném čase vrací 24 000 Hz PCM audio chunky a STT textový přepis. Když student tutora ztiší klepnutím na vlnu, server o tom neví a odpověď posílá dál. Aplikace proto její zbytek zahodí (`silenceCurrentTurn`).
4. **Ruční detekce řeči**: Serverová detekce řeči je vypnutá (`automaticActivityDetection.disabled`). Začátek a konec řeči studenta určuje místní detekce (`SpeechActivityDetector`) a aplikace je serveru ohlašuje zprávami `activityStart` a `activityEnd`. Replika se začne nahrávat po 200 ms souvislého hlasu, krátký ruch (klepnutí, nádech, dozvuk reproduktoru) ji tedy ani nezačne. Serveru se pošle (`activityStart` a dosud nahraný zvuk) až od 0,7 s hlasu. Kratší replika („yes“, ale i zakašlání nebo „hm“) se během ticha po ní ověří opravným přepisem. Tudorovi se pošle, jen když v ní je řeč, jinak se zahodí, takže na ruch nereaguje. Zvuk se posílá jen mezi `activityStart` a `activityEnd`, zhruba půl sekundy úvodu před zjištěnou řečí doplní `PreRollBuffer`. Konec řeči nastane po tichu „trpělivost učitele + 0,5 s“ a model pak hned odpoví. Pauza rozpracovanou řeč neukončí, po obnovení může student větu dokončit. Server oba signály potvrzuje zprávou `voiceActivity`. Začátek další řeči i s jejím zvukem odejde až po potvrzení konce té předchozí, nejpozději po 3 s, protože dřív poslaný `activityStart` server zahodí a na řeč už neodpoví. Když server konec řeči do 3 s nepotvrdí, tah se ztratil a spojení se obnoví hned. Jinak se obnoví, když model do 11 s od první nezodpovězené repliky neodpoví, a tutor pak na poslední repliku hned odpoví. Další replika studenta („Haló?“) lhůtu nevynuluje, jen modelu dá na odpověď aspoň 5 s. Uprostřed řeči studenta se spojení neobnoví.
5. **Přepis řeči studenta**: Replika (`StudentUtterance`) má tři přepisy, které se postupně nahradí:
   - **Průběžný** přibývá, už když student mluví. Hlasový model přepis studenta pošle až po konci jeho řeči, proto má průběžný přepis vlastní spojení s modelem `gemini-transcribe-live-1` (`LiveCaptionClient`) a dostává stejný zvuk jako tutor. Text se ukáže od 0,7 s hlasu, kdy je jisté, že jde o řeč. Hovor na něm nezávisí: když spojení nejde navázat, text se ukáže až po konci řeči. Spojení vydrží nejdéle 10 minut, další se naváže samo.
   - **Živý** posílá hlasový model a občas ho zapíše jiným jazykem („¿Qué?“). Použije se, jen když průběžný chybí.
   - **Opravný** platí nejvíc a ukládá se do databáze. Zvuk celé repliky se po jejím konci přepíše znovu přes `SpeechTranscriptionService` s pokynem, že student mluví česky nebo anglicky. Na jeden model čeká nejvýš 9 s, aby se při zaseknutí stihl zkusit další, celý přepis má 20 s. Když selže, uloží se průběžný nebo živý. Konec lekce na rozpracované přepisy počká nejvýš 8 s.

   Text, který student jednou viděl, už nezmizí, ani při pauze uprostřed věty nebo po výpadku spojení. Krátký živý přepis (nejvýš dvě slova) se proto ukáže, až když ho opravný potvrdí: na ruch si ho hlasový model vymýšlí. Průběžný přepis na ruch neposílá nic.
6. **Skryté pokyny**: Rady režiséra (`VoiceDirectorAgent`) a další pokyny během hovoru jdou jako `clientContent`. Taková zpráva podle dokumentace Live API přeruší odpověď, kterou model právě generuje, proto pokyny čekají ve frontě a odešlou se až po `turnComplete` tutora. Hned se posílá jen „Změnit téma“, kde je přerušení záměr. Když otázka tutora přesáhne 15 slov, dostane stejnou cestou připomenutí, ať se ptá kratšími (`topic_question.dart`). Neplatí to v lekci s kartičkami a na úrovni B2.
7. **Souvislý hovor (výchozí stav zapnuto od 17. 11.)**: přepínač v Nastavení, platí od příští lekce. Logiku drží `LiveSessionContinuity` (`services/gemini/live_session_continuity.dart`).
   - Spojení pošle v `setup` pole `sessionResumption` a `contextWindowCompression`. Server pak posílá `sessionResumptionUpdate` s tokenem. Bere se jen token označený `resumable`, jinak platí předchozí.
   - Tokenem se navazuje po výpadku sítě, po zavření spojení pro nečinnost během pauzy, po `goAway`, po návratu z pozadí, po zásahu watchdogu a když spojení není do 10 s připravené (`setupTimeout`). Nové spojení pak shrnutí nedostane. Zůstala-li poslední replika studenta bez odpovědi, tutor dostane pokyn odpovědět na ni (`LiveTutorPrompts.answerAfterResume`).
   - Bez tokenu, se shrnutím jako dosud, začíná spojení obnovené proto, že model neodpovídá nebo že se zacyklil na řídicích tokenech. Na zaseknutý hovor nemá smysl navazovat. Podle spotřeby tokenů se spojení neobnovuje: kontext zkracuje server a z čísla v `usageMetadata` se jeho velikost poznat nedá.
   - Když server navázání odmítne, protože předchozí spojení ještě drží (kód 1008, „already connected to an existing client“, typicky po výpadku sítě), token se zahodí a nové spojení se shrnutím se naváže hned. Na uvolnění starého spojení se nečeká, v lekci 33 trvalo přes 18 s.
   - Když server spojení zavře s kódem dřív, než potvrdí nastavení, ubírá se postupně: nejdřív token, pak komprese, nakonec i žádost o token. Lekce pak běží jako bez souvislého hovoru a důvod je v logu („Souvislý hovor: server odmítl…“). Zavření bez kódu je síť a token zůstává.
8. **Odchod do jiné aplikace**: Hovor se pozastaví a pokračuje se klepnutím na Pokračovat. Android aplikaci na pozadí ztlumí mikrofon a asi po 5 s jí odřízne síť. Pokusy o spojení tam proto selžou, pozastavený hovor ale neukončí a po návratu se spojení naváže samo. Při odchodu se lekce předběžně uzavře a zapíše k rozboru. Když Android aplikaci mezitím ukončí, rozbor proběhne po dalším spuštění.

---

## 🧪 Kontrola změn

Před každým commitem spusťte:

```bash
dart analyze lib test tool   # statická analýza
flutter test                 # všechny testy, podrobnosti v test/README.md
```

Pravidla struktury (směr závislostí, umístění testů, délka souborů, názvy modelů na jednom místě, kde smí vzniknout `Dio`, API klíč mimo adresu požadavku) hlídá `test/architecture_test.dart`, takže běží s ostatními testy. Soubory, které limit délky překračují s vědomím, má test vyjmenované v `knownOversized`.

Stejné kontroly pouští při každém pushi GitHub Actions (`.github/workflows/ci.yml`). Testy nevolají Gemini, takže kvótu API nespotřebují.

Ručně jde směr závislostí ověřit v Git Bash. Žádný z příkazů nesmí nic vypsat:

```bash
grep -rnE "import '.*(services|data|features)/" lib/core   # core neimportuje nic z aplikace
grep -rnE "import '.*(services|features)/" lib/data        # data neimportuje services ani features
grep -rn "features/" lib/services                          # services neimportuje features
```

Největší soubory (hranice je zhruba 600 řádků):

```bash
find lib -name "*.dart" ! -name "*.g.dart" -exec wc -l {} + | sort -rn | head
```

### Aktualizace modelů a knihoven

**Modely Gemini** se mění každých pár týdnů:

1. Projděte [novinky](https://aistudio.google.com/docs/changelog), [data vypnutí](https://aistudio.google.com/docs/deprecations) a [limity bezplatné úrovně](https://aistudio.google.com/docs/rate-limits). Skutečné limity klíče ukazuje AI Studio na stránce *Rate Limit*.
2. Upravte řady v `core/gemini_models.dart` a datum kontroly v hlavičce souboru. Model, který zmizel z výběru pro chat, přidejte s nástupcem do `chatModelSuccessors`.
3. Nový hlavní model nejdřív porovnejte s dosavadním. Placený model vrátí na bezplatném klíči 429 s `limit: 0`.

**Knihovny:** `flutter pub outdated` ukáže, co je nové, `flutter pub upgrade --major-versions` to nainstaluje. Po nové verzi `drift` vygenerujte kód (viz výše). Nakonec spusťte obě kontroly a `flutter build apk --debug`, chyby v nativní části testy neodhalí.

### Test promptu tutora

Změny systémového promptu hlasového tutora se ověřují na skutečných replikách z lekcí přes `tool/prompt_eval/` (návod v `tool/prompt_eval/README.md`). Před změnou se uloží výchozí běh a po změně se porovná.

### Log z telefonu
Výpis z konzole je na sdílení obvykle moc dlouhý. Ladicí verze proto ukládá log i do souboru v úložišti aplikace. Stáhnete ho v Git Bash:

```bash
adb exec-out run-as com.tudor.aj_tudor cat app_flutter/logs/latest.log > latest.log
```

Každé spuštění aplikace začne nový `latest.log`, předchozí běh zůstane v `previous.log`.

Každá hlasová lekce má navíc vlastní log `logs/sessions/session_<id>.log`, který restarty aplikace přežije (drží se posledních 30 lekcí). Problém, který se v lekci projevil, jde popsat v detailu lekce tlačítkem „Nahlásit problém“, nebo vlajkou u repliky, u které se projevil (jde to i dlouhým stiskem mimo anglická slova). Popis se uloží do tabulky `session_issues`. Postup rozboru je v `CLAUDE.md`.

API klíč se do logu nedostane: logger v každém řádku nahradí hodnotu parametru `key=` i samotný klíč (`AIza…`) hvězdičkami.

### Ruční test na zařízení
Automatické testy nepokryjí mikrofon, přehrávání zvuku ani skutečné volání Gemini. Po větších změnách projděte na telefonu:

- [ ] Hlasová lekce: start, pauza a obnovení (i přes překlad slova), stop
- [ ] Hlasová lekce: tutor odpoví hned po domluvení, věta v češtině má v historii český přepis
- [ ] Text studenta v hovoru: přibývá, už když student mluví. Při pauze uprostřed věty zůstane a po obnovení pokračuje ve stejné bublině, delší odmlka ho nesmaže
- [ ] Hlasová lekce: klepnutí na vlnu hned na začátku delší odpovědi, tutor zůstane potichu a na další větu normálně odpoví
- [ ] Nahlášení problému v detailu lekce (tlačítkem i vlajkou u repliky)
- [ ] Hlasová lekce: věta se dvěma chybami (tutor je opraví postupně, vždy jednu), tutor se neutíná uprostřed věty
- [ ] První spuštění po aktualizaci na schéma 8 (předtím si udělejte zálohu): historie lekcí, kartičky i profil zůstaly
- [ ] Překlad slova (klepnutí) a fráze (podržení a tažení) v textu tutora i studenta, rozšíření fráze o sousední slovo, uložení do kartiček tlačítkem. Slovo z repliky studenta se uloží bez věty. U slova, které kartičku už má, je „Tuhle kartičku už máš“
- [ ] Hovor s puštěným rádiem v místnosti: tutor odpoví i bez úplného ticha a na rádio nereaguje, v logu lekce je řádek s 📻
- [ ] Připravené téma: před hovorem jsou v nabídce tři témata (z minulých lekcí s datem lekce, náhodné, ze zpráv), hovor začne vybraným a jeho název je v hlavičce. U tématu z minulé lekce tutor ví, co v ní student říkal. „Jiná zpráva“ dá jinou zprávu a po hovoru se za použité téma připraví nové
- [ ] Téma ze zpráv: na podrobnost z článku tutor odpoví krátce a článek nepřednáší. O události netvrdí nic, co v něm není, ale na obecnou otázku (kde to místo leží, co je to za zvíře) odpoví a nevymlouvá se na internet
- [ ] Scroll přes text zpráv v drilu i v hlasové lekci, česká slova nejdou označit
- [ ] Detail lekce: opravu jde uložit do kartiček
- [ ] Smazání lekce, ze které je kartička: lekce z historie zmizí, kartička zůstane
- [ ] Opakování kartiček: odpověď hlasem, napsáním i „Nevím“ (pak jde jen „Znovu“), přehrání nahlas
- [ ] Kartička s jinou správnou odpovědí (napsanou i řečenou): na rubu je „Taky správně“, na zaměněnou předložku „Skoro správně“, bez připojení „ověřit to nejde“
- [ ] Pokrok: „Co se zlepšuje“ (ukazatele s grafem posledních lekcí, u všech je víc líp) a „Na čem pracovat“ (chyby podle druhu, předtím → teď) se ukážou po první lekci s novým rozborem, detail lekce ukáže „Tvoje řeč: N % slov“
- [ ] Vzhled: spodní lišta s Hovorem uprostřed se během hovoru schová, výběr druhu hovoru rozbalí vybraný řádek, během hovoru je nahoře velká vlna a klepnutím na ni se mluvící Tudor ztiší
- [ ] Vlastní scénář: po další lekci je v nabídce pořád, během hovoru je v hlavičce jeho název a po hovoru z nabídky zmizí. Nepoužitý jde smazat
- [ ] Lekce: řádek „Lekce s kartičkami“ ukáže výrazy, tutor je projde jeden po druhém: řekne česky výraz a krátkou větu a student větu řekne anglicky. Na „nevím“ řekne výraz a zopakuje českou větu, na zážitky se neptá. Na obrazovce je „Lekce: N/10 výrazů“, po posledním výrazu nebo po 15 minutách tutor lekci uzavře a nabídne pokec
- [ ] Rozbor lekce: nové kartičky mají krátký výraz jako ve slovníku („depend on“, ne „it depends“), chyba jen v gramatice kartičku nedostane
- [ ] Kartičky v hovoru: výraz z dnešní kartičky řečený sám od sebe, i v jiném tvaru („it depends on“ u „depend on“), ukáže „Kartička splněna v hovoru“, po konci hovoru přijde souhrn a kartička zmizí z dnešního opakování; zopakování po tutorovi kartičku nesplní
- [ ] Chat nad lekcí (detail lekce v záložce Pokrok)
- [ ] Dril: „Spustit gramatický dril“ vysvětlí pravidlo na jedné z chyb z hovorů a zadá na něj věty. Tutor opraví tu větu, kterou student překládal, a uzná i jiný správný překlad. Po otázce zůstane na řadě stejná věta. Po poslední je výsledek a „Další věty“, nezvládnutá věta se vrátí za dva dny
- [ ] Připomínky: zapnutí se zeptá na povolení, notifikace přijde v nastavený čas (může se o pár minut opozdit) i po restartu telefonu
- [ ] Nastavení: přepínače, úroveň angličtiny, přidání a smazání faktu „O mně“
- [ ] Záloha a import: po obnově jsou data vidět hned bez restartu aplikace, poškozený nebo cizí soubor se odmítne a data zůstanou
- [ ] Automatická záloha (v telefonu musí být zapnutá): `adb shell bmgr backupnow com.tudor.aj_tudor` skončí `Success`. Obnovu ověří až nová instalace, předtím si udělejte ruční zálohu
- [ ] Hlasová lekce na pomalé síti (mobilní data): tutor pozdraví, i když se spojení připraví později než za vteřinu
- [ ] Hovor na Wi-Fi bez internetu a s vypnutými mobilními daty: nejpozději asi po minutě a půl skončí chybou, nezůstane na „Obnovování spojení...“
- [ ] Hovor bez oprávnění k mikrofonu: ukáže se chyba mikrofonu a displej smí zhasnout
- [ ] Rozbor lekce bez sítě (letadlový režim hned po hovoru), pak aplikaci ukončit a spustit znovu se sítí: rozbor se dokončí sám
- [ ] Aplikaci ukončit hned po konci hovoru (rozbor ještě běží) a spustit znovu: v logu je „Opakuji rozbor lekce“ a lekce rozbor dostane
- [ ] Souhrn lekce v logu: „user:“ odpovídá počtu replik studenta a `ai_response_latency` vychází na stovky až tisíce ms
- [ ] Souvislý hovor (přepínač v Nastavení): lekce začne normálně a v logu je „Souvislý hovor: žádám server o token“ a `SessionResumptionUpdate … token přišel`. Po dvouminutové pauze: v logu „navazuji tokenem“ a „spojení navázalo na stejný hovor“, tutor pokračuje bez nového pozdravu. Po vypnutí a zapnutí Wi-Fi uprostřed hovoru: server token odmítne (1008), hned potom „Zkusím to bez něj“ a do vteřiny „Spojení obnoveno“, tutor naváže podle shrnutí
- [ ] Odchod z aplikace během hovoru (jiná aplikace, tlačítko Domů nebo zhasnutí displeje) aspoň na minutu: po návratu je hovor pozastavený, spojení se naváže samo a pokračuje se klepnutím na Pokračovat. Stažení lišty oznámení hovor nepozastaví
- [ ] Odchod z hovoru a zavření aplikace v přehledu aplikací: po spuštění je lekce v historii a rozbor se dokončí sám
- [ ] Ukončení lekce: po klepnutí na Ukončit je vidět „Ukončuji lekci…“, další klepnutí nic nespustí a po konci lekce nesvítí ukazatel mikrofonu
- [ ] Souvislý hovor v lekci delší než 15 minut: spojení se samo neobnovuje (`Reconnecty: 0` v souhrnu na konci logu lekce) a tutor ví, co zaznělo na začátku
- [ ] Reset paměti, jen pokud vám nevadí přijít o to, co si Tudor pamatuje

---

## 📋 Otevřené body

Historie úprav včetně hotových bodů a podrobností z rozborů lekcí je v [`historie.md`](historie.md), plán výuky v [`plan-vyuky.md`](plan-vyuky.md).

**Kód**
1. **Rozdělit `voice_tutor_agent.dart` (přes 2300 řádků).** Hovor řídí tucet příznaků (`_activityOpen`, `_awaitingResponse`, `_reconnectPending`, `_openerDue`…) vedle stavu na displeji a velká část oprav jsou souběhy mezi nimi. Vytáhnout řízení tahů do stavového automatu v čistém Dartu (události dovnitř, akce ven, bez Riverpodu a bez hodin) a do `services/agents/voice_tutor/` vyčlenit spuštění a ukončení lekce a zpracování zvuku z mikrofonu. Log lekce obsahuje čas i všechny události, takže by šel převést na vstup automatu a nahlášená lekce by se stala regresním testem. Dělat až po úspěšném ručním testu.
2. **Přechod na Flutter 3.50** (Dart 3.14). Material je v něm samostatný balíček `material_ui` a `package:flutter/material.dart`, který importuje asi 80 souborů, je zastaralý. Přepsat importy najednou s novým SDK, pak půjde `xml` 7.2 a zmizí `AppTheme._withAppFont`. Verzi Flutteru změnit i v CI.
3. **Release build pro denní používání.** Log do souboru a řádky `[VAD]` a `[DEBUG]` jsou vázané na `kDebugMode`, proto na telefonu běží pomalejší ladicí verze. Log by šel zapínat nastavením a sdílet z detailu lekce.
4. **CI** (`.github/workflows/ci.yml`): na GitHubu prošla na větvi `refactor/structure` (ověřeno 1. 1. 2027). Po sloučení ověřit běh na `main`, podle něj svítí odznak v `README.md`.
5. **Drobnosti:** cooldown modelů nepřežije restart aplikace. Adresa spojení s Gemini Live má klíč v parametru `key=` (v logu je maskovaný), dokumentace neříká, jestli server přijme hlavičku.

**Modely**

6. **Gemini Helium jako hlavní model rozboru:** porovnat s 3.8 Flash na několika starších lekcích (kvalita, doba, denní limit). Zatím je první záložní.
7. **`gemini-3.1-flash-lite` se vypne 7. 5. 2027.** Do té doby najít další záložní flash-lite model, jinak zbude pro časté úlohy jediný.

**Hovor a prompty**

8. **Zvuk v pozadí:** vyzkoušet hovor s puštěným rádiem a z logu zjistit, o kolik je tišší než student. Mikrofon má zapnuté automatické zesílení (`autoGain`), které může rádio v pauzách zesílit; pak ho zkusit vypnout a znovu ověřit prahy. V lekci 46 se rozpoznání rádia pětkrát spustilo v tiché místnosti, když student mluvil potichu. Práh zvedlo nejvýš na 5 s a větu neuřízlo.
9. **Prompty po lekci 45 nejsou ověřené testem promptů.** Platí to i pro jiná jména v příkladech od 1. 1. 2027. Lekce s kartičkami, zpráva a téma z minulé lekce prošly 26. 12. se skutečným modelem (`private/lesson_cases_v5.json`, jeden běh bez rozhodčího). Zpráva s celým článkem (pole `news.article`) s modelem ještě neběžela. Ostatní porovnat na `private/lekce45_cases.json`, `private/lekce45_director_cases.json` a na běžné sadě (výchozí běh je potřeba nový, starý je z `gemini-3.8-live`). Testem neprošel ani pokyn `LiveTutorPrompts.answerAfterResume`. Pravidlo o otázkách nejvýš asi o 12 slovech tutor v lekci 46 nedodržel (v průměru 14 slov), proto po dlouhé otázce dostává skryté připomenutí. Jeho účinek změřit na `private/dlouhe_otazky.json` s `--no-question-reminder` a bez něj a v příští lekci podle řádku `tutor_question_words` v souhrnu.
10. **Opravný přepis si z krátkých útržků vymýšlí věty** (lekce 36, 38 a 42). Pojistka `fitsVoicedTime` zahodí delší výmysly, kratší projdou. Na nahrávkách porovnat upravený prompt a model `gemini-transcribe-1`, který je jen na přepis (bezplatně 300 požadavků denně).
11. **Útržek zvuku před pauzou zůstává rozpracovanou replikou** (lekce 38). Zvážit, jestli při pauze nezahodit repliku kratší než 700 ms, kterou server ještě nedostal.
12. **Zaseknutí modelu na serveru:** model po replice přestane odpovídat, aplikace spojení obnoví. Příčina je nejspíš v Gemini Live (lekce 17 a 18). V lekci 46 se tutor navíc třikrát odmlčel uprostřed věty na 3 až 8 s.
13. **Tutor občas pochválí špatně zopakovanou opravu** („I will call.“ místo „I will code.“ → „Exactly!“). Nejspíš studenta špatně slyší.
14. **Detekce krátkých odpovědí** je od 17. 11. opravená, chování v hovoru zbývá ověřit.
15. **Hledání na internetu v hovoru.** Tutor na internet nemá přístup. O zprávě ví to, co je v článku, který aplikace stáhla při přípravě tématu, jinak má jen obecné znalosti modelu. Google hledání na bezplatném klíči nepovolí (zkouška 26. 12. 2026): spojení `gemini-4-live` s `tools: googleSearch` server hned zavře s chybou kvóty 1011, i když ho dokumentace uvádí zdarma, a `gemini-3.5-flash-lite` odpoví 429.

**Kartičky**

16. **Kartičky smazané chybnou deduplikací (do října 2026) se samy nevrátí.** Jejich chyby mají dál příznak `in_flashcard`. Vynulování by vrátilo i chyby vyřazené záměrně, proto zatím neproběhlo.
17. **Posudek odpovědí na kartičky** (`CardAnswerJudge`) ještě neběžel se skutečným modelem. Vyzkoušet ho na několika desítkách odpovědí: synonymum, překlep, jiná předložka, jiný čas a úplně špatná odpověď.

**Dril**

18. **Dril někdy odmítne správný překlad.** Když věta zní jinak než právě vysvětlené pravidlo, oba flash-lite modely ji označí za chybu a za dva dny se zbytečně vrátí: „Petr is in a meeting.“ po výkladu „at a meeting“, „We go swimming often.“ po výkladu o příslovci před slovesem (`docs/historie.md`). Vyzkoušet posouzení zvláštním dotazem, který výklad nevidí.
19. **Dril na telefonu ještě neběžel.** Projít celý dril a sledovat, jestli nové věty procvičují vysvětlené pravidlo a jestli zní česky („Jsi dobrý v mluvení anglicky?“). U časů může být zadání dvojznačné: „Ztratil klíče od auta.“ jde přeložit minulým i předpřítomným časem a tutor má uznat obojí.
