import 'dart:convert';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xml/xml.dart';

import '../../core/utils/logger.dart';
import 'news_item.dart';

export 'news_item.dart';

/// Zprávu pro téma teď není z čeho vybrat. [message] je hláška pro obrazovku.
class NewsUnavailableException implements Exception {
  final String message;
  const NewsUnavailableException(this.message);

  @override
  String toString() => 'NewsUnavailableException: $message';
}

/// Načítá čerstvé zprávy z veřejných kanálů RSS a k vybrané zprávě text článku z jejího webu.
///
/// Zprávy se neberou od modelu: ten o událostech po svém natrénování neví a vymyslel by si je.
/// Kanál dá skutečný titulek, shrnutí, odkaz a čas vydání, takže stáří i opakování hlídá kód.
/// Do požadavků se neposílá nic o studentovi.
class NewsFeedService {
  NewsFeedService({Dio? dio, DateTime Function()? clock})
      : _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 8),
              receiveTimeout: const Duration(seconds: 8),
              responseType: ResponseType.bytes,
            )),
        _clock = clock ?? DateTime.now;

  final Dio _dio;
  final DateTime Function() _clock;

  /// The Guardian a ČT24 mají shrnutí na několik vět, takže má tutor o čem mluvit, i když se
  /// článek nestáhne. BBC dává jednu větu, proto je tu jen rubrika, kterou ostatní plní málo.
  static const List<NewsFeed> feeds = [
    NewsFeed('The Guardian', 'svět', 'https://www.theguardian.com/world/rss'),
    NewsFeed('The Guardian', 'věda', 'https://www.theguardian.com/science/rss'),
    NewsFeed('The Guardian', 'technika', 'https://www.theguardian.com/technology/rss'),
    NewsFeed('The Guardian', 'životní styl', 'https://www.theguardian.com/lifeandstyle/rss'),
    NewsFeed('BBC News', 'věda a příroda', 'https://feeds.bbci.co.uk/news/science_and_environment/rss.xml'),
    NewsFeed('ČT24', 'hlavní zprávy', 'https://ct24.ceskatelevize.cz/rss/hlavni-zpravy'),
    NewsFeed('ČT24', 'věda', 'https://ct24.ceskatelevize.cz/rss/veda'),
    NewsFeed('ČT24', 'kultura', 'https://ct24.ceskatelevize.cz/rss/kultura'),
  ];

  /// Starší zprávy už nejsou novinky.
  static const Duration maxAge = Duration(hours: 48);

  /// Kratší shrnutí tutorovi nic neřekne (upoutávky, videa).
  static const int minSummaryLength = 60;

  /// Delší shrnutí se zkrátí, aby se nabídka vešla do krátkého dotazu.
  static const int maxSummaryLength = 1000;

  /// Kratší text na stránce není článek (popisek videa nebo galerie).
  static const int minArticleLength = 500;

  /// Běžná zpráva se vejde celá. Delší text by tutorovi ubral místo na hovor.
  static const int maxArticleLength = 5000;

  /// Zprávy ne starší než [maxAge], od nejnovější, každá jednou.
  ///
  /// Kanál, který neodpoví, se vynechá. [NewsUnavailableException] vyhodí, až když
  /// neodpoví žádný.
  Future<List<NewsItem>> loadRecent() async {
    final results = await Future.wait(feeds.map(_loadFeed));
    final loaded = results.nonNulls.toList();
    if (loaded.isEmpty) {
      throw const NewsUnavailableException('Zprávy se nenačetly, zkontroluj připojení k internetu.');
    }
    final now = _clock();
    final byLink = <String, NewsItem>{};
    for (final item in loaded.expand((items) => items)) {
      if (now.difference(item.publishedAt) > maxAge) continue;
      byLink.putIfAbsent(item.link, () => item);
    }
    final items = byLink.values.toList()..sort((a, b) => b.publishedAt.compareTo(a.publishedAt));
    L.i('📰 Zprávy: ${loaded.length} z ${feeds.length} kanálů, ${items.length} čerstvých zpráv.');
    return items;
  }

  Future<List<NewsItem>?> _loadFeed(NewsFeed feed) async {
    try {
      final response = await _dio.get<List<int>>(feed.url);
      return parse(feed, utf8.decode(response.data ?? const [], allowMalformed: true));
    } catch (e) {
      L.w('📰 Kanál ${feed.source} (${feed.section}) se nenačetl: $e');
      return null;
    }
  }

  /// Zprávy z textu kanálu [xml]. Položky bez data, odkazu nebo pořádného shrnutí se vynechají.
  static List<NewsItem> parse(NewsFeed feed, String xml) {
    final items = <NewsItem>[];
    for (final element in XmlDocument.parse(xml).findAllElements('item')) {
      String text(String name) => plainText(element.getElement(name)?.innerText ?? '');
      final publishedAt = parseRssDate(element.getElement('pubDate')?.innerText ?? '');
      final uri = Uri.tryParse(element.getElement('link')?.innerText.trim() ?? '');
      final headline = text('title');
      final summary = text('description').replaceFirst(RegExp(r'\s*Continue reading\.*$'), '');
      if (publishedAt == null || uri == null || uri.host.isEmpty) continue;
      if (headline.isEmpty || summary.length < minSummaryLength) continue;
      items.add(NewsItem(
        feed: feed,
        headline: headline,
        summary: summary.length <= maxSummaryLength ? summary : '${summary.substring(0, maxSummaryLength)}…',
        link: Uri(scheme: uri.scheme, host: uri.host, path: uri.path).toString(),
        publishedAt: publishedAt,
      ));
    }
    return items;
  }

  /// Text článku ke zprávě [item], nebo null, když se stránka nestáhne nebo na ní článek není.
  /// Kanál dává jen titulek a začátek, na podrobnosti by tutor neuměl odpovědět.
  Future<String?> loadArticle(NewsItem item) async {
    try {
      final response = await _dio.get<List<int>>(item.link);
      final text = articleText(utf8.decode(response.data ?? const [], allowMalformed: true));
      L.i(text == null
          ? '📰 Na stránce zprávy není článek, tutor dostane jen shrnutí: ${item.link}'
          : '📰 Článek ke zprávě má ${text.length} znaků: ${item.link}');
      return text;
    } catch (e) {
      L.w('📰 Článek se nestáhl, tutor dostane jen shrnutí: $e');
      return null;
    }
  }

  static final _articleTag = RegExp(r'<article\b[^>]*>(.*?)</article>', dotAll: true);
  static final _paragraphTag = RegExp(r'<p\b[^>]*>(.*?)</p>', dotAll: true);

  /// Co je v článku mezi odstavci: skripty, obrázky s popisky, postranní sloupce a odkazy na jiné
  /// články (ty mají celý odstavec uvnitř odkazu).
  static final _besideText = RegExp(
    r'<(script|style|noscript|figure|aside|table|form|footer)\b.*?</\1>|<a\b(?:(?!</a>).)*?<p\b.*?</a>',
    dotAll: true,
  );

  /// Text článku ze stránky [html], odstavec na řádek, nejvýš [maxArticleLength] znaků (končí celým
  /// odstavcem). Null, když na stránce článek není.
  static String? articleText(String html) {
    final article = _articleTag.firstMatch(html)?[1]?.replaceAll(_besideText, ' ') ?? '';
    var text = '';
    for (final match in _paragraphTag.allMatches(article)) {
      final paragraph = plainText(match[1]!);
      if (paragraph.isEmpty) continue;
      if (text.length + paragraph.length > maxArticleLength) break;
      text += '$paragraph\n';
    }
    return text.length < minArticleLength ? null : text.trimRight();
  }

  static const _entities = {
    'amp': '&', 'lt': '<', 'gt': '>', 'quot': '"', 'apos': "'", 'nbsp': ' ', 'ndash': '–', 'mdash': '—',
    'hellip': '…', 'lsquo': '‘', 'rsquo': '’', 'ldquo': '“', 'rdquo': '”', 'bdquo': '„', 'pound': '£', 'euro': '€',
  };

  /// Text bez značek HTML a s rozepsanými entitami (shrnutí v kanálech je HTML v CDATA).
  static String plainText(String html) => html
      .replaceAll(RegExp(r'<[^>]*>'), ' ')
      .replaceAllMapped(RegExp(r'&(#x[0-9a-fA-F]+|#[0-9]+|[a-zA-Z]+);'), (match) {
        final name = match[1]!;
        if (!name.startsWith('#')) return _entities[name] ?? match[0]!;
        final hex = name.startsWith('#x');
        final code = int.tryParse(name.substring(hex ? 2 : 1), radix: hex ? 16 : 10);
        return code == null || code > 0x10FFFF ? match[0]! : String.fromCharCode(code);
      })
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAllMapped(RegExp(r' ([,.!?;:])'), (match) => match[1]!)
      .trim();

  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  /// Datum z RSS, např. „Sun, 13 Dec 2026 10:38:08 GMT“ nebo „… 17:08:00 +0100“; null u jiného tvaru.
  static DateTime? parseRssDate(String text) {
    final match = RegExp(r'(\d{1,2}) ([A-Z][a-z]{2}) (\d{4}) (\d{2}):(\d{2})(?::(\d{2}))?\s*([+-]\d{4})?').firstMatch(text);
    if (match == null) return null;
    final month = _months.indexOf(match[2]!) + 1;
    if (month == 0) return null;
    final local = DateTime.utc(int.parse(match[3]!), month, int.parse(match[1]!), int.parse(match[4]!),
        int.parse(match[5]!), int.parse(match[6] ?? '0'));
    final zone = match[7];
    if (zone == null) return local;
    final offset = Duration(hours: int.parse(zone.substring(1, 3)), minutes: int.parse(zone.substring(3)));
    return zone.startsWith('-') ? local.add(offset) : local.subtract(offset);
  }

  /// Nabídka pro model: z každého kanálu [perFeed] nejnovějších, zamíchané, aby nerozhodovalo pořadí.
  static List<NewsItem> candidates(List<NewsItem> items, {int perFeed = 3, Random? random}) {
    final taken = <NewsFeed, int>{};
    return [
      for (final item in items)
        if ((taken[item.feed] = (taken[item.feed] ?? 0) + 1) <= perFeed) item,
    ]..shuffle(random);
  }
}

/// Pamatuje si nabídnuté zprávy, aby se žádná nenabídla podruhé a střídaly se okruhy.
class OfferedNews {
  OfferedNews(this._prefs, {DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  final SharedPreferences _prefs;
  final DateTime Function() _clock;

  static const String key = 'news_topics_offered';

  /// Po této době se záznam maže. Novinky jsou nejvýš dva dny staré, ale weby starší
  /// články někdy vydají znovu pod stejným odkazem.
  static const Duration keep = Duration(days: 60);

  /// Nabídnuté zprávy od nejnovější.
  List<OfferedNewsEntry> entries() {
    final limit = _clock().subtract(keep);
    final result = <OfferedNewsEntry>[];
    for (final row in _prefs.getStringList(key) ?? const <String>[]) {
      try {
        final entry = OfferedNewsEntry.fromJson(jsonDecode(row) as Map<String, dynamic>);
        if (entry.offeredAt.isAfter(limit)) result.add(entry);
      } catch (_) {
        // Poškozený záznam: zpráva se nanejvýš nabídne znovu
      }
    }
    return result;
  }

  /// Zprávy z [items], které se ještě nenabízely.
  List<NewsItem> notOffered(List<NewsItem> items) {
    final links = {for (final entry in entries()) entry.link};
    return [for (final item in items) if (!links.contains(item.link)) item];
  }

  Future<void> add(NewsItem item, {String? areaId}) {
    final entry = OfferedNewsEntry(link: item.link, headline: item.headline, areaId: areaId, offeredAt: _clock());
    return _prefs.setStringList(key, [for (final e in [entry, ...entries()]) jsonEncode(e.toJson())]);
  }
}

final newsFeedServiceProvider = Provider<NewsFeedService>((ref) => NewsFeedService());
