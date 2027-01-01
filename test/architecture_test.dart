import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Pravidla struktury z docs/vyvoj.md (oddíl „Pravidla struktury“) jako test, aby je nebylo
/// potřeba před každým commitem pouštět ručně.
void main() {
  /// Vrstvy od nejnižší po nejvyšší. Soubor smí importovat jen svou vrstvu a nižší.
  const layers = ['core', 'data', 'services', 'features'];

  /// Nejvyšší délka souboru v `lib/` (řádky).
  const maxLines = 600;

  /// Soubory, které limit překračují s vědomím (docs/vyvoj.md, „Otevřené body“). Nový soubor
  /// sem nepatří: rozdělte ho. Když se některý z nich zkrátí pod limit, ze seznamu ho smažte.
  const knownOversized = {
    'services/prompt/system_prompt_builder.dart': 'výjimka z pravidla: texty promptů',
    'services/agents/voice_tutor_agent.dart': 'čeká na vyčlenění řízení tahů (bod 1)',
  };

  final importPattern = RegExp(r'''^\s*(?:import|export)\s+['"]([^'"]+)['"]''', multiLine: true);

  /// Cesta souboru od `lib/` s lomítky.
  String libPath(File file) => file.path.replaceAll('\\', '/').replaceFirst(RegExp(r'^.*?lib/'), '');

  final sources = Directory('lib')
      .listSync(recursive: true)
      .whereType<File>()
      .where((file) => file.path.endsWith('.dart') && !file.path.endsWith('.g.dart'))
      .toList()
    ..sort((a, b) => a.path.compareTo(b.path));

  /// Vrstva souboru podle první složky; soubory přímo v `lib/` (main, app) jsou nad všemi.
  int layerOf(String path) {
    final index = layers.indexOf(path.split('/').first);
    return index == -1 ? layers.length : index;
  }

  /// Cíl importu [uri] ze souboru [from] jako cesta od `lib/`; null pro cizí balíčky a SDK.
  String? resolveImport(String from, String uri) {
    if (uri.startsWith('package:aj_tudor/')) return uri.substring('package:aj_tudor/'.length);
    if (uri.startsWith('dart:') || uri.startsWith('package:')) return null;
    final segments = from.split('/')..removeLast();
    for (final part in uri.split('/')) {
      if (part == '..') {
        if (segments.isNotEmpty) segments.removeLast();
      } else if (part != '.') {
        segments.add(part);
      }
    }
    return segments.join('/');
  }

  test('the project sources were found', () {
    expect(sources.length, greaterThan(100), reason: 'test se musí pouštět z kořene projektu');
  });

  test('dependencies go one way: features → services → data → core', () {
    final violations = <String>[];
    for (final file in sources) {
      final from = libPath(file);
      for (final match in importPattern.allMatches(file.readAsStringSync())) {
        final target = resolveImport(from, match.group(1)!);
        if (target != null && layerOf(target) > layerOf(from)) {
          violations.add('$from importuje $target');
        }
      }
    }
    expect(violations, isEmpty, reason: 'nižší vrstva nesmí importovat vyšší');
  });

  test('every test lies on the same path as the code it tests', () {
    // test/X/y_test.dart ověřuje lib/X/y.dart, testy v test/tool/ soubory v tool/
    final misplaced = <String>[];
    for (final file in Directory('test').listSync(recursive: true).whereType<File>()) {
      final path = file.path.replaceAll('\\', '/').replaceFirst(RegExp(r'^.*?test/'), '');
      if (!path.endsWith('_test.dart') || path == 'architecture_test.dart') continue;
      final tested = path.replaceFirst(RegExp(r'_test\.dart$'), '.dart');
      final source = tested.startsWith('tool/') ? tested : 'lib/$tested';
      if (!File(source).existsSync()) misplaced.add('test/$path (chybí $source)');
    }
    expect(misplaced, isEmpty, reason: 'přesuňte test ke stejné cestě, jakou má jeho kód, nebo ho přidejte k existujícímu');
  });

  test('no file in lib/ is longer than $maxLines lines, except the known ones', () {
    final tooLong = <String>[];
    for (final file in sources) {
      final path = libPath(file);
      final lines = file.readAsLinesSync().length;
      if (lines > maxLines && !knownOversized.containsKey(path)) tooLong.add('$path ($lines řádků)');
    }
    expect(tooLong, isEmpty, reason: 'soubor rozdělte (části obrazovky do widgets/, logiku do controlleru nebo služby)');
  });

  test('the list of known oversized files is up to date', () {
    final paths = {for (final file in sources) libPath(file): file};
    final stale = <String>[];
    for (final path in knownOversized.keys) {
      final file = paths[path];
      if (file == null) {
        stale.add('$path už neexistuje');
      } else if (file.readAsLinesSync().length <= maxLines) {
        stale.add('$path už se pod limit vejde');
      }
    }
    expect(stale, isEmpty, reason: 'smažte je ze seznamu knownOversized');
  });

  test('the prompts do not depend on Flutter, so the prompt evaluation can run them', () {
    // tool/prompt_eval běží přes `dart run`, kde Flutter není. 13. 12. ho sem zatáhl import
    // načítání zpráv a test promptů nešel spustit, aniž by si toho kdo všiml.
    final byPath = {for (final file in sources) libPath(file): file};
    final flutterImport = RegExp(r'^package:(flutter|shared_preferences|drift_flutter|path_provider)');
    final seen = <String>{};
    final found = <String>[];
    final queue = [
      'services/prompt/system_prompt_builder.dart',
      'services/prompt/live_tutor_prompts.dart',
      'services/gemini/live_protocol.dart',
      'core/gemini_models.dart',
    ];
    while (queue.isNotEmpty) {
      final path = queue.removeLast();
      final file = byPath[path];
      if (file == null || !seen.add(path)) continue;
      for (final match in importPattern.allMatches(file.readAsStringSync())) {
        final uri = match.group(1)!;
        if (flutterImport.hasMatch(uri)) found.add('$path importuje $uri');
        final target = resolveImport(path, uri);
        if (target != null) queue.add(target);
      }
    }
    expect(seen.length, greaterThan(5));
    expect(found, isEmpty);
  });

  test('model names are written only in GeminiModels, the services use the lists by task', () {
    // Google modely mění každých pár týdnů: změna má stačit na jednom místě
    const modelsFile = 'core/gemini_models.dart';
    final singleModels = RegExp(r"static const String (\w+) = 'gemini-")
        .allMatches(File('lib/$modelsFile').readAsStringSync())
        .map((match) => match.group(1)!)
        .toSet()
      // Na tyhle úlohy je jediný model a jeho konstanta se jmenuje podle úlohy
      ..removeAll({'decision', 'defaultLiveModel', 'liveCaption'});
    expect(singleModels, hasLength(greaterThan(5)));

    final modelName = RegExp('gemini-[a-z0-9]|GeminiModels\\.(?:${singleModels.join('|')})\\b');
    final violations = [
      for (final file in sources)
        if (libPath(file) != modelsFile)
          for (final match in modelName.allMatches(file.readAsStringSync()))
            '${libPath(file)}: ${match.group(0)}',
    ];
    expect(violations, isEmpty, reason: 'model patří do řady podle úlohy v GeminiModels');
  });

  test('only GeminiRestCore and the news feeds create a Dio client', () {
    // Na Gemini se volá jen přes GeminiRestCore. Kanály zpráv mají vlastního klienta
    // schválně: společný by cizím webům poslal v hlavičce API klíč.
    final creators = [
      for (final file in sources)
        if (RegExp(r'\bDio\(').hasMatch(file.readAsStringSync())) libPath(file),
    ];
    expect(creators, ['services/gemini/gemini_rest_core.dart', 'services/topics/news_feed_service.dart']);
  });

  test('the API key is never put into a request URL, except the Live WebSocket', () {
    // Adresu požadavku Dart vypisuje do textu výjimek a ty končí v logu. REST posílá klíč
    // v hlavičce x-goog-api-key; adresa spojení s Gemini Live ho obsahovat musí.
    final withKeyInUrl = [
      for (final file in sources)
        if (RegExp(r'[?&]key=\$').hasMatch(file.readAsStringSync())) libPath(file),
    ];
    expect(withKeyInUrl, ['services/gemini/live_protocol.dart']);
  });
}
