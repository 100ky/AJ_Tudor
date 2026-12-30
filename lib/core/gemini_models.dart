/// Názvy modelů Google Gemini a jejich řady podle úlohy.
///
/// Google modely mění každých pár týdnů, proto je tohle jediné místo v `lib/`, kde se píšou
/// jejich názvy (hlídá `test/architecture_test.dart`). Služby používají řady podle úlohy
/// ([quality], [background]…): nový model se přidá sem, vypnutý se odsud smaže.
///
/// Kde hledat změny: `aistudio.google.com/docs/changelog` (novinky), `/docs/deprecations`
/// (kdy se co vypíná) a `/docs/rate-limits` (limity). S příponou `.md` vrátí stránka čistý text.
/// Limity bezplatné úrovně, které v dokumentaci chybí, ukazuje AI Studio na stránce Rate Limit.
///
/// Stav k 23. 12. 2026. Chybí tu modely jen pro placený tarif, které bezplatnému klíči vždy
/// vrátí 429: gemini-4-carbon, gemini-4-neon a gemini-3.1-pro-preview (ověřeno 24. 11. 2026).
abstract final class GeminiModels {
  // ── Jednotlivé modely ─────────────────────────────────────────────────────

  /// Vydán 18. 12. 2026, nástupce gemini-4-hydrogen. Na bezplatném klíči ověřen 23. 12.:
  /// krátkou lekci rozebral za 20 s, s úrovní přemýšlení `medium` za 12 s.
  static const String helium = 'gemini-helium';

  /// Vydán 2. 9. 2026. Bezplatně jen 20 požadavků denně.
  static const String flash3_8 = 'gemini-3.8-flash';

  /// Vydán 21. 7. 2026. Bezplatně jen 20 požadavků denně.
  static const String flash3_6 = 'gemini-3.6-flash';

  /// Bezplatně 500 požadavků denně.
  static const String flashLite3_5 = 'gemini-3.5-flash-lite';

  /// Bezplatně 500 požadavků denně. Google ho vypne 7. 5. 2027.
  static const String flashLite3_1 = 'gemini-3.1-flash-lite';

  /// Model pro Decisions API: vybere jednu z možností a vrátí její pravděpodobnost, žádný
  /// text. Vydán 15. 12. 2026, bezplatně 10 000 požadavků denně a 200 za minutu.
  static const String decision = 'gemini-decision-2';

  /// Syntéza řeči. Text čte doslova, vrací WAV (24 kHz). Bezplatně 10 požadavků denně.
  static const String tts = 'gemini-3.8-flash-tts';

  /// Rychlejší a levnější syntéza řeči.
  static const String ttsLite = 'gemini-3.8-flash-lite-tts';

  /// Model hlasového tutora (Live API). Vydán 2. 12. 2026, bezplatně bez limitu počtu
  /// požadavků, 65 000 tokenů za minutu. Ve zkoušce 13. 12. začal odpovídat za 0,16–0,46 s,
  /// předchozí gemini-3.8-live za 0,83–0,99 s (5 pokusů).
  ///
  /// Google jako náhradu doporučuje gemini-live-1 (16. 12. 2026). Ten má ale na bezplatné
  /// úrovni jen 20 požadavků denně a 5 za minutu, takže by hovory brzy narazily na limit.
  static const String defaultLiveModel = 'gemini-4-live';

  /// Průběžný přepis řeči studenta, zatímco mluví (Live API). Hlasový model přepis studenta
  /// pošle až po konci jeho řeči (v logu 11 lekcí 351 z 351), tenhle ho posílá už během ní.
  /// Bezplatně bez limitu počtu požadavků, 50 000 tokenů za minutu (řeč jich spotřebuje 25 za
  /// sekundu), spojení vydrží nejdéle 10 minut.
  ///
  /// Ve zkoušce 26. 12. 2026 přišla první slova 0,7–1,3 s od začátku řeči a další po půl
  /// vteřině, i česká věta uprostřed anglické. Na šum, klepání a výdech neposlal nic.
  static const String liveCaption = 'gemini-transcribe-live-1';

  // ── Řady podle úlohy: první model je hlavní, další jsou záložní ───────────

  /// Úlohy, kterých je za den pár a záleží na jejich kvalitě: rozbor lekce, témata, scénáře,
  /// chat a kartičky. Od nejlepších modelů k flash-lite s vyšším denním limitem.
  static const List<String> quality = [flash3_8, helium, flash3_6, flashLite3_5, flashLite3_1];

  /// Časté úlohy na pozadí: režisér hovoru (každé tři repliky), záložní rozhodčí kartiček
  /// (každá replika), zařazení starších lekcí do témat a téma ze zpráv.
  ///
  /// Jen flash-lite. Ostatní modely mají 20 požadavků denně a ty zůstávají rozboru lekce
  /// a tématům: režisér by je vyčerpal v první lekci. Zařazení lekcí 24. 11. začalo na
  /// 3.6 Flash, který zrovna připravil téma, a na rozbor lekce 39 už večer nezbyl.
  static const List<String> background = [flashLite3_5, flashLite3_1];

  /// Krátké úlohy, na které student čeká: překlad slova, hodnocení výslovnosti a dril.
  ///
  /// V drilu je každá odpověď studenta jeden dotaz a 20 za den by vystačilo na pět kol. Ve
  /// zkoušce 30. 12. 2026 poznal flash-lite všechny chybné překlady a odpovídal většinou do
  /// 3 s, 3.8 Flash byl přetížený a neodpověděl ani jednou z 9 pokusů.
  static const List<String> interactive = [flashLite3_5, flashLite3_1, flash3_6, flash3_8];

  /// Opravný přepis repliky, modely s audio vstupem. Přepisuje se každá replika, proto je
  /// 3.6 Flash až poslední: dřív jeho denní limit spotřebovala první hodina hovoru a rozbor
  /// po lekci pak skončil na flash-lite (lekce 22).
  static const List<String> transcription = [flashLite3_5, flashLite3_1, flash3_6];

  /// Syntéza řeči.
  static const List<String> speech = [tts, ttsLite];

  // ── Nastavení ─────────────────────────────────────────────────────────────

  /// Modely, které jde v nastavení vybrat pro textový chat, a jejich popisky.
  static const Map<String, String> chatModels = {
    helium: 'Gemini Helium (Nejnovější)',
    flash3_8: 'Gemini 3.8 Flash (Výchozí)',
    flash3_6: 'Gemini 3.6 Flash (Stabilní)',
    flashLite3_5: 'Gemini 3.5 Flash-Lite (Úsporný)',
    flashLite3_1: 'Gemini 3.1 Flash-Lite (Záložní)',
  };

  /// Výchozí model pro textový chat.
  static const String defaultChatModel = flash3_8;

  /// Modely, které z nabídky zmizely, a jejich nástupci: uložená volba přejde na nástupce.
  static const Map<String, String> chatModelSuccessors = {'gemini-4-hydrogen': helium};

  /// Úroveň přemýšlení pro krátké úlohy u modelů, které by jinak přemýšlely déle.
  ///
  /// Helium má výchozí `high` a rozbor krátké lekce mu trval 20 s, což je celý limit krátké
  /// úlohy. Ostatní modely mají výchozí `medium` (3.8 a 3.6 Flash) nebo `minimal` (flash-lite).
  static const Map<String, String> shortTaskThinkingLevel = {helium: 'medium'};
}
