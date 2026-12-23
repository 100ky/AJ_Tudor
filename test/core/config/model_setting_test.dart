import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:aj_tudor/core/config/config_providers.dart';
import 'package:aj_tudor/core/constants/gemini_models.dart';

void main() {
  /// Model pro chat po spuštění aplikace, když je v telefonu uložený [saved].
  Future<String> modelFor(String? saved) async {
    SharedPreferences.setMockInitialValues({'gemini_model': ?saved});
    final container = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance())],
    );
    addTearDown(container.dispose);
    return container.read(modelProvider);
  }

  group('model pro chat v nastavení', () {
    test('the saved choice stays', () async {
      for (final model in GeminiModels.chatModels.keys) {
        expect(await modelFor(model), model);
      }
    });

    test('a model that left the menu is replaced by its successor', () async {
      expect(await modelFor('gemini-4-hydrogen'), GeminiModels.helium);
    });

    test('nothing saved or an unknown model means the default one', () async {
      expect(await modelFor(null), GeminiModels.defaultChatModel);
      expect(await modelFor('gemini-1.5-pro'), GeminiModels.defaultChatModel);
    });
  });

  test('the model lists fit together', () {
    const chains = {
      'quality': GeminiModels.quality,
      'background': GeminiModels.background,
      'interactive': GeminiModels.interactive,
      'transcription': GeminiModels.transcription,
      'speech': GeminiModels.speech,
    };
    chains.forEach((name, models) {
      expect(models.length, greaterThan(1), reason: '$name nemá záložní model');
      expect(models.toSet().length, models.length, reason: '$name zkouší některý model dvakrát');
    });

    expect(GeminiModels.chatModels, contains(GeminiModels.defaultChatModel));
    for (final MapEntry(key: old, value: successor) in GeminiModels.chatModelSuccessors.entries) {
      expect(GeminiModels.chatModels, contains(successor));
      expect(GeminiModels.chatModels, isNot(contains(old)));
    }
  });
}
