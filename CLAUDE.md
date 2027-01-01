# AJ Tudor – poznámky pro Claude

Struktura projektu, pravidla, kontrola změn a otevřené body jsou v `docs/vyvoj.md`, testy v `test/README.md`. Zápisy o změnách a rozborech lekcí patří do `docs/historie.md` (nejnovější nahoře). `README.md` je krátké představení pro návštěvníky GitHubu (česky, nejvýš 80 řádků), podrobnosti do něj nepatří. Když se změní něco, co v něm stojí, oprav ho.

Repozitář je veřejný. Do dokumentace, komentářů, testů, promptů ani do zpráv commitů nepatří, o čem student v lekci mluvil (jména, práce, domov, záliby) ani jak dobře anglicky umí. Piš jen, co bylo v aplikaci špatně a jak se to opravilo, příklady si vymysli. Skutečné repliky smí být jen v `tool/prompt_eval/private/`, kterou git ignoruje.

## Rozbor nahlášené lekce z telefonu

Uživatel napíše třeba „chat z 9. 10. se pokazil, analyzuj ho“. Telefon je spárovaný přes bezdrátové ladění a aplikace běží jako debug build (`run-as` jinak nefunguje).

- adb: `$LOCALAPPDATA/Android/Sdk/platform-tools/adb.exe` (není v PATH), balíček `com.tudor.aj_tudor`.
- Data aplikace jsou v `app_flutter/` (`getApplicationDocumentsDirectory`):
  - `db.sqlite`: lekce `sessions`, přepis `transcripts`, chyby `error_logs` a problémy nahlášené v historii `session_issues` (`note`, nepovinně `transcript_id` repliky).
  - `logs/sessions/session_<id>.log`: log jedné lekce od startu hovoru do konce rozboru po lekci. Hlavička obsahuje datum, řádky jen čas. Bez hlučných řádků o audio chuncích. Drží se posledních 30.
  - `logs/latest.log` a `logs/previous.log`: úplný log posledních dvou spuštění aplikace (při každém spuštění se přepíše).

Stažení do scratchpadu (Git Bash):

```bash
ADB="$LOCALAPPDATA/Android/Sdk/platform-tools/adb.exe"
"$ADB" exec-out run-as com.tudor.aj_tudor cat app_flutter/db.sqlite > db.sqlite
"$ADB" shell run-as com.tudor.aj_tudor ls app_flutter/logs/sessions
"$ADB" exec-out run-as com.tudor.aj_tudor cat app_flutter/logs/sessions/session_7.log > session_7.log
```

Postup:
1. V `db.sqlite` najít lekce daného dne a jejich nahlášené problémy. Časy (`started_at`, `created_at`, `timestamp`) jsou unixové sekundy, převádět na místní čas. Python spouštět s `PYTHONIOENCODING=utf-8`, přepis obsahuje češtinu i nelatinková písmena z chybného STT.
2. Je-li u problému `transcript_id`, čas té repliky (`transcripts.timestamp`) ukazuje místo v logu lekce.
3. V logu sledovat stavy agenta, `[VAD]` (místní detekce řeči, `➡️ activityStart` a `➡️ activityEnd` ohlášené serveru), `Průběžný přepis` (text na obrazovce, když student mluví, a stav jeho vlastního spojení), `inputTranscription` (živý přepis), `✍️ Opravný přepis` (nahrazený text repliky), `turnComplete` a pauzy. Rozbor po lekci je na konci logu.

Rozbor po lekci volá Gemini a při přetížení zkouší další modely, každý pokus až 55 s. Nevyhodnocená lekce hned po konci hovoru tedy ještě nemusí znamenat chybu. Rozbor, kterému chyběla síť nebo ho přerušilo ukončení aplikace, se zopakuje po dalším spuštění (v logu „Opakuji rozbor lekce“).

Soubory logu se zapisují průběžně, takže `latest.log` i log lekce jdou stáhnout i během hovoru. Poslední řádky ale můžou chybět, dokud aplikace log nezavře.

Hotové skripty na čísla z logů nejsou v repu. Užitečné dotazy: skutečná reakční doba tutora je čas od `➡️ activityEnd` po první `Text z Gemini`; důvody obnovy spojení jsou řádky `WebSocket spojení UZAVŘENO. Code:`, `Spojení není ani po 10 s připravené`, `Model neodpověděl`, `Watchdog`, `GoAway` (ve verzích do 23. 12. 2026 i `Spotřeba tokenů`), spotřeba s rozpisem je v `UsageMetadata`; u zkušebního souvislého hovoru řádky začínající `Souvislý hovor:` a `SessionResumptionUpdate`.
