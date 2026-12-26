import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:aj_tudor/services/topics/news_feed_service.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _summary = 'Scientists used carbon and hydrogen atoms to make a tiny fir-shaped molecule.';

String _item({
  String title = 'Tiny tree',
  String link = 'https://www.theguardian.com/science/tiny-tree',
  String description = _summary,
  String pubDate = 'Sat, 12 Dec 2026 12:00:37 GMT',
}) =>
    '<item><title>$title</title><link>$link</link>'
    '<description><![CDATA[$description]]></description><pubDate>$pubDate</pubDate></item>';

String _rss(List<String> items) => '<?xml version="1.0" encoding="UTF-8"?><rss version="2.0"><channel>'
    '<title>Kanál</title>${items.join()}</channel></rss>';

/// Místo sítě vrátí pro každou adresu připravený kanál; ostatní adresy selžou.
class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.responses);
  final Map<String, String> responses;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final body = responses[options.uri.toString()];
    if (body == null) throw DioException.connectionError(requestOptions: options, reason: 'bez sítě');
    return ResponseBody.fromBytes(utf8.encode(body), 200);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  final now = DateTime.utc(2026, 12, 13, 18);
  final science = NewsFeedService.feeds[1];
  final czech = NewsFeedService.feeds.firstWhere((f) => f.source == 'ČT24');

  NewsFeedService service(Map<String, String> responses) => NewsFeedService(
        dio: Dio(BaseOptions(responseType: ResponseType.bytes))..httpClientAdapter = _FakeAdapter(responses),
        clock: () => now,
      );

  group('parse', () {
    test('reads plain text, the link without tracking and the publication time', () {
      final items = NewsFeedService.parse(science, _rss([
        _item(
          link: 'https://www.bbc.co.uk/news/articles/abc?at_medium=RSS&amp;at_campaign=rss#0',
          description: '<p>Vědci v&nbsp;Brně postavili <a href="x">stromek</a>, '
              'který je menší než lidský vlas &amp; svítí.</p> <a href="y">Continue reading...</a>',
          pubDate: 'Sun, 13 Dec 2026 17:08:00 +0100',
        ),
      ]));

      expect(items.single.summary, 'Vědci v Brně postavili stromek, který je menší než lidský vlas & svítí.');
      expect(items.single.link, 'https://www.bbc.co.uk/news/articles/abc');
      expect(items.single.publishedAt, DateTime.utc(2026, 12, 13, 16, 8));
    });

    test('leaves out items without a date, a link or a real summary', () {
      final items = NewsFeedService.parse(science, _rss([
        _item(pubDate: ''),
        _item(link: ''),
        _item(description: 'Weather'),
        _item(title: 'Zůstane'),
      ]));

      expect(items.map((i) => i.headline), ['Zůstane']);
    });

    test('parseRssDate understands time zones and rejects other formats', () {
      expect(NewsFeedService.parseRssDate('Sun, 13 Dec 2026 07:45:12 -0500'), DateTime.utc(2026, 12, 13, 12, 45, 12));
      expect(NewsFeedService.parseRssDate('2026-12-13'), isNull);
    });
  });

  group('loadRecent', () {
    test('keeps only news from the last two days, each once and newest first', () async {
      final items = await service({
        science.url: _rss([
          _item(title: 'Včerejší'),
          _item(
            title: 'Stará',
            link: 'https://www.theguardian.com/stara',
            pubDate: 'Thu, 10 Dec 2026 12:00:00 GMT',
          ),
        ]),
        czech.url: _rss([
          _item(title: 'Tatáž z jiného kanálu'),
          _item(
            title: 'Dnešní',
            link: 'https://ct24.ceskatelevize.cz/dnesni',
            pubDate: 'Sun, 13 Dec 2026 08:00:00 GMT',
          ),
        ]),
      }).loadRecent();

      expect(items.map((i) => i.headline), ['Dnešní', 'Včerejší']);
    });

    test('fails only when no feed answers', () async {
      await expectLater(service(const {}).loadRecent(), throwsA(isA<NewsUnavailableException>()));
      expect(await service({czech.url: _rss(const [])}).loadRecent(), isEmpty);
    });
  });

  group('loadArticle', () {
    final story = NewsFeedService.parse(science, _rss([_item()])).single;
    final intro = 'Researchers put the tree together atom by atom. ' * 12;

    test('takes the text of the article without captions, other stories and the rest of the page', () async {
      // Zvláštnosti všech tří webů: popisky obrázků, odkazy na další články s vnořeným seznamem
      // (BBC), hláška u videa, prázdný odstavec a upoutávky mimo článek (ČT24)
      final article = await service({
        story.link: '''
<html><head><script>var page = "<p>Skript</p>";</script></head><body><main>
<p>Promo above the article</p>
<article class="story"><h1>Tiny tree</h1>
<div><p class="lead">$intro</p></div>
<figure><img src="a.jpg"><figcaption><p>Photo caption</p></figcaption></figure>
<ul><li><a href="/1"><span><p>Other story</p></span></a><div><ul><li>Published</li></ul></div></li>
<li><a href="/2"><span><p>Another story</p></span></a></li></ul>
<noscript><p>This video can not be played</p></noscript>
<aside><p>Newsletter</p></aside><p></p>
<p>It is <a href="/3">smaller</a> than a hair &amp; it glows.</p>
</article><p>Promo below the article</p></main></body></html>''',
      }).loadArticle(story);

      expect(article, '${intro.trim()}\nIt is smaller than a hair & it glows.');
    });

    test('a long article ends with a whole paragraph', () async {
      final paragraphs = [for (var i = 1; i <= 12; i++) '$i ${'word ' * 120}'.trim()];
      final article = await service({
        story.link: '<article>${paragraphs.map((p) => '<p>$p</p>').join()}</article>',
      }).loadArticle(story);

      expect(article!.length, lessThanOrEqualTo(NewsFeedService.maxArticleLength));
      expect(article.split('\n'), paragraphs.take(8));
    });

    test('is null when the page fails or holds only a video', () async {
      expect(await service({}).loadArticle(story), isNull);
      expect(await service({story.link: '<main><p>$intro</p></main>'}).loadArticle(story), isNull);
      expect(
        await service({story.link: '<article><p>More on this story..</p></article>'}).loadArticle(story),
        isNull,
      );
    });
  });

  test('candidates take a few newest items from every feed', () {
    NewsItem item(NewsFeed feed, int number) => NewsItem(
          feed: feed,
          headline: '${feed.source} $number',
          summary: _summary,
          link: 'https://example.com/${feed.section}/$number',
          publishedAt: now.subtract(Duration(hours: number)),
        );
    final items = [for (var i = 0; i < 10; i++) item(science, i), item(czech, 20)];

    final picked = NewsFeedService.candidates(items, perFeed: 3, random: Random(1));

    expect(
      picked.map((i) => i.headline),
      unorderedEquals(['The Guardian 0', 'The Guardian 1', 'The Guardian 2', 'ČT24 20']),
    );
  });

  group('OfferedNews', () {
    late SharedPreferences prefs;
    late DateTime clock;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      clock = now;
    });

    OfferedNews offered() => OfferedNews(prefs, clock: () => clock);
    final tree = NewsFeedService.parse(science, _rss([_item()])).single;
    final tiger = NewsFeedService.parse(
      science,
      _rss([_item(title: 'Tiger', link: 'https://www.bbc.co.uk/tiger')]),
    ).single;

    test('an offered story is never offered again, even after a restart', () async {
      await offered().add(tree, areaId: 'veda');
      await offered().add(tiger);

      expect(offered().notOffered([tree, tiger]), isEmpty);
      expect(offered().entries().map((e) => (e.headline, e.areaId)), [('Tiger', null), ('Tiny tree', 'veda')]);
    });

    test('old and broken records are dropped', () async {
      await offered().add(tree);
      await prefs.setStringList(OfferedNews.key, [...prefs.getStringList(OfferedNews.key)!, 'nesmysl']);
      expect(offered().entries(), hasLength(1));

      clock = now.add(OfferedNews.keep + const Duration(days: 1));
      expect(offered().entries(), isEmpty);
    });
  });
}
