import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/gemini_models.dart';
import 'gemini_live_client.dart';
import 'gemini_batch_client.dart';
import 'live_caption_client.dart';
import '../audio/audio_providers.dart';
import '../../core/config_providers.dart';

/// Poskytuje instanci [GeminiLiveClient] pro hlasovou komunikaci v reálném čase.
/// 
/// Provider automaticky reaguje na změnu API klíče nebo vybraného modelu.
/// Při zániku (dispose) provideru se spojení automaticky ukončí.
final geminiLiveClientProvider = Provider<GeminiLiveClient?>((ref) {
  final apiKey = ref.watch(apiKeyProvider);
  // Sledujeme změnu modelu – pokud se změní, provider se přetvoří (re-build)
  ref.watch(modelProvider); 
  final playbackService = ref.watch(audioPlaybackServiceProvider);
  
  if (apiKey == null || apiKey.isEmpty) return null;
  
  final client = GeminiLiveClient(apiKey, playbackService);
  
  // Zajištění úkladu při zavření obrazovky nebo změně nastavení
  ref.onDispose(() => client.disconnect());
  
  return client;
});

/// Průběžný přepis řeči studenta v hovoru, null bez API klíče.
final liveCaptionClientProvider = Provider<LiveCaptionClient?>((ref) {
  final apiKey = ref.watch(apiKeyProvider);
  if (apiKey == null || apiKey.isEmpty) return null;
  final client = LiveCaptionClient(apiKey);
  ref.onDispose(client.disconnect);
  return client;
});

/// Klient s řadou modelů [models], null bez API klíče.
GeminiBatchClient? _batchClient(Ref ref, {required List<String> models, required GeminiTask task}) {
  final apiKey = ref.watch(apiKeyProvider);
  if (apiKey == null || apiKey.isEmpty) return null;
  return GeminiBatchClient(apiKey, models: models, task: task);
}

/// Klient pro krátké úlohy, na kterých záleží: příprava tématu, scénáře, chat nad lekcí
/// a kartičky. Začíná modelem vybraným v nastavení.
final geminiBatchClientProvider = Provider<GeminiBatchClient?>((ref) => _batchClient(
      ref,
      models: {ref.watch(modelProvider), ...GeminiModels.quality}.toList(),
      task: GeminiTask.short,
    ));

/// Klient drilu. Model z nastavení se ho netýká, důvod je u [GeminiModels.interactive].
final geminiDrillClientProvider = Provider<GeminiBatchClient?>(
    (ref) => _batchClient(ref, models: GeminiModels.interactive, task: GeminiTask.interactive));

/// Klient pro rozbor dokončené lekce. Model z nastavení se ho netýká.
final geminiAnalysisClientProvider = Provider<GeminiBatchClient?>(
    (ref) => _batchClient(ref, models: GeminiModels.quality, task: GeminiTask.long));

/// Klient režiséra hovoru (Voice Director), volá se každé tři repliky studenta.
final geminiDirectorClientProvider = Provider<GeminiBatchClient?>(
    (ref) => _batchClient(ref, models: GeminiModels.background, task: GeminiTask.long));

/// Klient pro časté krátké úlohy na pozadí: záložní rozhodčí kartiček, zpětné zařazení lekcí
/// do témat a téma ze zpráv. Jen flash-lite, důvod je u [GeminiModels.background].
final geminiBackgroundClientProvider = Provider<GeminiBatchClient?>(
    (ref) => _batchClient(ref, models: GeminiModels.background, task: GeminiTask.short));
