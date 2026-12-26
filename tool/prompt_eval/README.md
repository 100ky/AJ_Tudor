# Test promptu hlasového tutora

Ověřuje systémový prompt tutora na skutečných replikách z lekcí. Každý případ pošle hlasovému modelu aplikace (`GeminiModels.defaultLiveModel`) historii lekce až do jedné repliky studenta a vyhodnotí odpověď tutora:

- automatickými kontrolami (`checks.dart`): nejvýš jedna otázka, oprava končí výzvou k zopakování, odpověď neodbočí k jídlu a koníčkům, neopakuje dřívější otázku atd.,
- rozhodčím modelem (`gemini-3.8-flash`) podle očekávaného chování, které je u každého případu popsané.

Prompt se sestaví stejně jako v aplikaci (`SystemPromptBuilder.buildTutorPrompt`), takže test měří přesně to, co je v kódu. Text místo zvuku: přepis řeči, detekci konce řeči ani ticho test neověří.

## Spuštění

Potřebuje proměnnou prostředí `GEMINI_API_KEY`. Ve Windows ji z uživatelských proměnných načte PowerShell:

```powershell
$env:GEMINI_API_KEY = [Environment]::GetEnvironmentVariable('GEMINI_API_KEY', 'User')
dart run tool/prompt_eval/run.dart --label baseline --runs 3
```

- `--only 19-668,2-40` spustí jen vybrané případy,
- `--no-judge` vynechá rozhodčí model,
- `--no-question-reminder` neposílá skryté připomenutí po dlouhé otázce tutora (aplikace ho posílá), takže jde porovnat hovor s ním a bez něj,
- `--cases tool/prompt_eval/private/cases_novy_profil.json` načte případy z jiného souboru (např. se současným profilem studenta),
- `director.dart --cases tool/prompt_eval/private/director_cases_karticky.json` pustí test režiséra s dnešními kartičkami: soubor má navíc pole `dueCards` (kartičky na opakování od nejstarší) a režisér z nich dostane zásobu stejně jako v aplikaci. Kontroly hlídají, že vplete jen nabídnutou kartičku, po opravě a při loučení žádnou a že nápověda na displeji výraz neprozradí; rozhodčí posoudí, jestli kartička k hovoru sedí,
- `--compare baseline candidate` porovná dva uložené běhy podle druhu případu i po jednotlivých případech,
- `--recheck` (s `--judge-only`) přepočítá automatické kontroly uložených odpovědí podle aktuálních pravidel bez volání API; odpovědi, které nově projdou, ohodnotí rozhodčí.

Rozhodčí kartiček v lekci (`LessonCardJudge`) má vlastní test `lesson_judge.dart`: u replik studenta v `private/lesson_judge_cases.json`, u kterých je jasné, jestli kartičku splňují, porovná rozhodnutí flash-lite s očekáváním (`--dry-run`, `--max-requests`).

Celý běh (63 případů × 3) trvá zhruba 30–45 minut. Před změnou promptu se uloží výchozí běh, po změně se pustí znovu pod jiným názvem a oba se porovnají. Změna má smysl, jen když není horší v žádném druhu případů.

## Případy a výsledky

Případy (`private/cases.json`) i výsledky (`private/results/`) obsahují repliky z lekcí, proto je git ignoruje. Případy vznikly z databáze aplikace (`db.sqlite` z telefonu, viz `CLAUDE.md`). Každý obsahuje historii lekce, repliku studenta, druh situace a popis očekávaného chování.

Nepovinná pole případu: `news` (zpráva, kterou hovor začal: `headline`, `summary`, `source`, `publishedAt`, nepovinně `article` s textem článku), `pastLesson` (lekce, na kterou hovor navazuje: `sessionId`, `startedAt`, `topic`, `summary`), `offers` (klíče oblastí z `TopicCatalog` nabídnuté pro změnu tématu) a u režiséra `recentWhispers` (jeho předchozí rady). Situace z lekce 45 (student nerozumí otázce, zpráva neříká, co se ptá, moc složité otázky) jsou v `private/lekce45_cases.json` a `private/lekce45_director_cases.json`. Místa, kde tutor těsně předtím položil otázku delší než 15 slov (lekce 40, 42, 45 a 46), jsou v `private/dlouhe_otazky.json`.

Druhy případů: `correct` (oprava chyby), `no_correction` (drobnost nebo správně), `translate` (česká věta, „jak se řekne“), `wait` (váhání), `continue` (po zopakování), `second_error` (návrat k druhé chybě z téže promluvy), `stay_on_topic` (neodbočit k jídlu a koníčkům), `encourage`, `clarify`, `answer`.

Případy lekce (`private/lesson_cases_v5.json`, pouštějí se přes `--cases`) mají navíc `lessonCards` (výrazy lekce v pořadí i s anglickou větou v `sentence`, prompt se pak sestaví s režimem Lekce a úvodem lekce) a `lessonTarget` (pořadí kartičky, kterou má tutor zadat nebo napovědět), nepovinně `grammarGoal` (gramatický cíl lekce, `ErrorCategory.id`). Druhy: `lesson_start` (pozdrav, jak to probíhá, a první kartička), `lesson_next` (pochvala a další kartička), `lesson_hint` (anglický výraz a znovu česká věta), `lesson_reveal` (celá anglická věta k zopakování), `lesson_end` (uzavřít lekci a nabídnout pokec). U `lesson_start` a `lesson_next` kontrola hlídá, že tutor kartičku zadal česky, ne otázkou na studenta, a že anglický výraz neřekl první. Starší soubory `lesson_cases*.json` popisují lekci před 26. 12. 2026, kdy tutor kladl otázky.
