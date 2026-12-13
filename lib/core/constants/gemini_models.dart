/// Třída obsahující identifikátory a konfiguraci modelů Google Gemini.
/// 
/// Centralizuje názvy modelů pro různé účely (chat, audio, embedding) a poskytuje
/// lidsky čitelné popisky pro uživatelské rozhraní.
class GeminiModels {
  // Aktuální verze modelů Gemini (k 13. 12. 2026, aistudio.google.com/docs/latest-model, /models a /changelog).
  // gemini-3.7-flash a gemini-3.5-flash jsou zastaralé (API je přesměruje na 3.8 a 3.6 Flash),
  // gemini-2.5-flash a gemini-2.5-pro API od 1. 12. 2026 přesměruje na 3.5 Flash-Lite a 3.8 Flash.
  // Řada Gemini 4: Carbon (nejsilnější úvahy), Neon (vydán 18. 11. 2026, rychlé úvahy)
  // a Hydrogen (vydán 12. 11. 2026, dostupný i na bezplatné úrovni). Argon API od 15. 12. 2026
  // přesměruje na Carbon, proto už v nabídce není.
  // Ověřeno 24. 11. 2026 na Free Tier klíči:
  // - Placený tarif (429 limit: 0 na Free Tier): gemini-4-carbon, gemini-4-neon,
  //   gemini-omni-1.2-flash, gemini-3.1-pro-preview.
  // - Free Tier, ale často přetížené (503): gemini-4-hydrogen, gemma-4-31b-it, gemma-4-26b-a4b-it,
  //   gemini-3.8-flash, gemini-3.6-flash, gemini-3.1-flash-lite.
  // - Spolehlivě rychlé na Free Tier (200 OK): gemini-3.5-flash-lite (500 RPD), gemini-decision-1
  //   (vydán 11. 11. 2026, Decisions API: 10 000 RPD / 200 RPM, nulové výstupní tokeny) a gemini-3.8-live.
  // Ověřeno 13. 12. 2026: gemini-4-live na Free Tier odpovídá.
  static const String carbon4 = 'gemini-4-carbon';     // vydán 10. 11. 2026
  static const String neon4 = 'gemini-4-neon';         // vydán 18. 11. 2026
  static const String hydrogen4 = 'gemini-4-hydrogen'; // vydán 12. 11. 2026
  static const String decision1 = 'gemini-decision-1'; // vydán 11. 11. 2026 (Decisions API)
  static const String flash3_8 = 'gemini-3.8-flash';   // vydán 2. 9. 2026
  static const String flash3_6 = 'gemini-3.6-flash';   // vydán 21. 7. 2026
  static const String flashLite3_5 = 'gemini-3.5-flash-lite';
  static const String flashLite3_1 = 'gemini-3.1-flash-lite'; // vypíná se 7. 5. 2027
  static const String pro3_1 = 'gemini-3.1-pro-preview';

  /// Model pro přesný přepis audia (Speech-to-Text) s časovými značkami slov a detekcí jazyka.
  static const String transcribe = 'gemini-3.5-transcribe';

  /// Model pro živý přepis audia přes WebSockets v reálném čase.
  static const String transcribeLive = 'gemini-3.5-transcribe-live';

  /// Model pro syntézu přirozené řeči (Text-to-Speech). Text čte doslova, vrací WAV (24 kHz).
  static const String tts = 'gemini-3.8-flash-tts';
  /// Rychlejší a levnější záložní TTS (modely 2.5 TTS se vypínají 17. 11. 2026).
  static const String ttsLite = 'gemini-3.8-flash-lite-tts';

  // --- Model pro Multimodal Live API (WebSocket / Voice Tutor) ---
  /// Model optimalizovaný pro real-time dialog a voice-first AI aplikace.
  /// Nativní A2A (audio-to-audio) s nízkou latencí a vyšší kvalitou porozumění.
  /// gemini-4-live (vydán 2. 12. 2026) bere stejné nastavení jako gemini-3.8-live. Ve zkoušce
  /// 13. 12. začal odpovídat za 0,16–0,46 s, gemini-3.8-live za 0,83–0,99 s (5 pokusů).
  static const String liveVoiceModel = 'gemini-4-live';
  /// Předchozí model hlasového tutora, kdyby bylo potřeba se vrátit.
  static const String livePreviousVoiceModel = 'gemini-3.8-live';
  static const String liveExtendedVoiceModel = 'gemini-3.8-live-extended-thinking';
  
  /// Výchozí model používaný pro hlasového tutora.
  static const String defaultLiveModel = liveVoiceModel;

  /// Model pro generování multimodálních embeddingů (text, obraz, audio, video).
  static const String embedding = 'gemini-embedding-2';

  /// Výchozí model pro standardní textový chat.
  /// gemini-3.8-flash: vydán 2. 9. 2026, nejinteligentnější Flash model optimalizovaný pro
  /// software engineering a agentní workflows.
  static const String defaultModel = flash3_8;

  /// Seznam modelů, které si uživatel může vybrat v nastavení pro textový chat.
  static const List<String> allowedChatModels = [
    carbon4,
    neon4,
    hydrogen4,
    flash3_8,
    flash3_6,
    flashLite3_5,
    flashLite3_1,
    pro3_1,
  ];

  /// Vrátí přehledný český název modelu pro zobrazení v UI.
  static String getLabel(String model) {
    switch (model) {
      case carbon4:
        return 'Gemini 4 Carbon (Placený tarif 🧠)';
      case neon4:
        return 'Gemini 4 Neon (Placený tarif ⚡)';
      case hydrogen4:
        return 'Gemini 4 Hydrogen (Free Tier / Nový ✨)';
      case decision1:
        return 'Gemini Decision 1 (Rozhodčí ⚖️)';
      case flash3_8:
        return 'Gemini 3.8 Flash (Výchozí)';
      case flash3_6:
        return 'Gemini 3.6 Flash (Stabilní)';
      case flashLite3_5:
        return 'Gemini 3.5 Flash-Lite (Úsporný)';
      case flashLite3_1:
        return 'Gemini 3.1 Flash-Lite (Záložní)';
      case pro3_1:
        return 'Gemini 3.1 Pro (Placený tarif 🧠)';
      case liveVoiceModel:
        return 'Gemini 4 Live (Hlasový)';
      case livePreviousVoiceModel:
        return 'Gemini 3.8 Live (Hlasový, předchozí)';
      case liveExtendedVoiceModel:
        return 'Gemini 3.8 Live Extended (Hlasový s úvahami)';
      case transcribe:
        return 'Gemini 3.5 Transcribe (Přepis)';
      case tts:
        return 'Gemini 3.8 Flash TTS (Výslovnost)';
      case ttsLite:
        return 'Gemini 3.8 Flash-Lite TTS';
      default:
        return model;
    }
  }
}
