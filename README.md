# AJ Tudor

[![Kontrola změn](https://github.com/100ky/AJ_Tudor/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/100ky/AJ_Tudor/actions/workflows/ci.yml)

Aplikace pro Android, ve které si anglicky povídáte s hlasovým tutorem: opravuje vám chyby a připraví z nich kartičky k procvičení.

**In English:** AJ Tudor is an Android app that helps Czech speakers practise spoken English. You talk to an AI voice tutor, and it explains your mistakes in Czech and turns them into flashcards. It is built with Flutter and the Gemini Live API and runs with your own API key.

| Hovor | Kartičky | Pokrok |
|:---:|:---:|:---:|
| <img src="docs/screenshots/hovor.png" width="240" alt="Hovor s tutorem"> | <img src="docs/screenshots/karticky.png" width="240" alt="Opakování kartiček"> | <img src="docs/screenshots/pokrok.png" width="240" alt="Přehled pokroku"> |

Hovor i data na snímcích jsou ukázkové.

## Co umí

- **Hovor s opravami chyb.** Tutor mluví anglicky, chybu vysvětlí česky a nechá vás větu říct znovu. Vaše slova se na obrazovce objevují, už když mluvíte.
- **Výběr, o čem mluvit.** Téma z minulých lekcí, náhodné nebo ze zpráv z posledních dvou dnů, scénář (třeba reklamace v obchodě), lekce s kartičkami, nebo volný pokec.
- **Rozbor po hovoru.** V historii lekcí je celý přepis, u chyb oprava a vysvětlení. Pod přepisem jde s tutorem pokračovat v textovém chatu.
- **Kartičky.** Vznikají z chyb a z výrazů, na které jste se v hovoru zeptali. Odpovídáte hlasem, nebo písemně, a co vám nejde, vrací se častěji.
- **Dril a pokrok.** Dril zadává věty k překladu podle vaší nejčastější chyby v gramatice a nezvládnuté vrátí za dva dny. Pokrok ukazuje, co se zlepšuje a na čem pracovat.

## Co bylo nejtěžší

1. **Poznat, kdy student domluvil.** Detekce řeči na serveru je vypnutá. Začátek a konec řeči hlídá aplikace podle hlasitosti a přizpůsobuje se šumu v místnosti. Hlas kratší než 0,7 s nejdřív ověří přepisem, aby tutor neodpovídal na zakašlání. ([kód](lib/services/agents/voice_tutor/speech_activity_detector.dart))
2. **Udržet hovor při výpadku spojení.** Server posílá token, se kterým nové spojení naváže tam, kde staré skončilo. Když ho odmítne, tutor dostane shrnutí hovoru a pokračuje podle něj. ([kód](lib/services/gemini/live_session_continuity.dart))
3. **Přetížené modely a denní limity.** Rozbor, překlad i přepis mají každý svou řadu modelů Gemini. Když jeden neodpoví, zkusí se další. Model s vyčerpaným denním limitem se vynechá, dokud se limit neobnoví. ([kód](lib/services/gemini/model_waterfall.dart))

## Jak jde hlas do Gemini a zpět

```mermaid
%%{init: {"layout": "dagre", "flowchart": {"nodeSpacing": 20, "rankSpacing": 30, "diagramPadding": 8}}}%%
flowchart TB
    %% Delší šipka k reproduktoru drží vpravo dole volné místo, GitHub tam kreslí svoje tlačítka.
    mic["Mikrofon<br>16 kHz"] --> vad["Detekce řeči<br>v telefonu"]
    vad -->|řeč studenta| tutor["Gemini Live<br>hlasový tutor"]
    vad -->|stejný zvuk| caption["Gemini Live<br>průběžný přepis"]
    tutor ----->|hlas, 24 kHz| speaker["Reproduktor"]
    tutor -->|text tutora| screen["Obrazovka"]
    caption -->|text studenta| screen
```

## Technologie

| Oblast | Čím je řešená |
|---|---|
| Aplikace | Flutter, Dart, stav drží Riverpod |
| Hlasový hovor | Gemini Live API přes WebSocket |
| Rozbor, témata, překlady | Gemini REST API přes `dio` |
| Zvuk | `record` (mikrofon), `flutter_pcm_sound` (přehrávání) |
| Data v telefonu | SQLite přes Drift, API klíč ve `flutter_secure_storage` |
| Testy | `flutter_test`, `mocktail`, GitHub Actions |

## Jak aplikaci spustit

Potřebujete Flutter 3.47, telefon s Androidem a vlastní [klíč ke Gemini API](https://aistudio.google.com/). Stačí bezplatný, má ale denní limity.

```bash
git clone https://github.com/100ky/AJ_Tudor.git
cd AJ_Tudor
flutter pub get
flutter run
```

Klíč vložte v aplikaci na záložce **Profil**. Ukládá se do šifrovaného úložiště telefonu.

## Testy a vývoj

Při vývoji používám AI nástroje a změny hlídají testy. Je jich přes 900 a Gemini nevolají, takže běží i bez klíče. Stejnou kontrolu pouští GitHub Actions při každém pushi.

```bash
dart analyze lib test tool   # statická analýza
flutter test                 # všechny testy
```

Mikrofon, přehrávání a skutečný hovor testy nepokryjí, ty zkouším ručně na telefonu.

Struktura projektu, pravidla, podrobný popis zvuku a otevřené body jsou v [docs/vyvoj.md](docs/vyvoj.md), deník změn v [docs/historie.md](docs/historie.md).
