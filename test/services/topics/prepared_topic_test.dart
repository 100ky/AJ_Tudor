import 'dart:convert';

import 'package:aj_tudor/services/topics/prepared_topic.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final preparedAt = DateTime(2026, 12, 13, 18);

  PreparedTopic topic(TopicKind kind, String title, {String? areaId, TopicNews? news, PastLesson? lesson}) =>
      PreparedTopic(
        kind: kind,
        title: title,
        openerEn: '$title?',
        rationale: 'Důvod',
        preparedAt: preparedAt,
        areaId: areaId,
        news: news,
        lesson: lesson,
      );
  final lesson = PastLesson(
    sessionId: 42,
    startedAt: DateTime(2026, 12, 4, 21, 51),
    topic: 'Králík Dobas a jeho zvyky',
    summary: 'Student mluvil o králíkovi.',
  );
  final news = TopicNews(
    headline: 'Escaped tiger recaptured alive in India',
    summary: 'A tiger was on the loose for a week.',
    source: 'BBC News',
    link: 'https://www.bbc.co.uk/tiger',
    publishedAt: DateTime(2026, 12, 12, 20),
    article: 'The tiger was found near a village.',
  );

  group('TopicSelection', () {
    test('keeps all offered topics and the chosen one through the database', () {
      final selection = TopicSelection(
        topics: {
          TopicKind.past: topic(TopicKind.past, 'Králík Dobas', areaId: 'zvirata', lesson: lesson),
          TopicKind.random: topic(TopicKind.random, 'Stroj času'),
          TopicKind.news: topic(TopicKind.news, 'Uprchlý tygr', news: news),
        },
        preferredKind: TopicKind.news,
      );

      final restored = TopicSelection.decode(selection.encode());

      expect(restored.topics.keys, unorderedEquals(TopicKind.values));
      expect(restored.selected?.title, 'Uprchlý tygr');
      expect(restored.selected?.news?.headline, news.headline);
      expect(restored.selected?.news?.publishedAt, news.publishedAt);
      expect(restored.selected?.news?.article, news.article);
      expect(restored.topics[TopicKind.past]?.areaId, 'zvirata');
      expect(restored.topics[TopicKind.past]?.lesson?.toJson(), lesson.toJson());
      expect(restored.topics[TopicKind.random]?.lesson, isNull);
    });

    test('remembers the chosen kind even before its topic is prepared', () {
      // Po hovoru je vybrané téma z minulých lekcí a připraví se až po rozboru. Aplikace
      // mezitím skončila a po startu zůstalo vybrané náhodné.
      final selection = TopicSelection(topics: {TopicKind.random: topic(TopicKind.random, 'Stroj času')});

      final restored = TopicSelection.decode(selection.encode());

      expect(restored.selected?.title, 'Stroj času');
      expect(restored.preferredKind, TopicKind.past);
    });

    test('reads a single topic saved by an older version of the app', () {
      final past = TopicSelection.decode('{"title":"Výlet","openerEn":"Where did you go?","areaId":"cestovani"}');
      expect(past.selected?.kind, TopicKind.past);
      expect(past.selected?.areaId, 'cestovani');

      final random = TopicSelection.decode(jsonEncode({'title': 'Mars', 'openerEn': 'Go?', 'isRandomTopic': true}));
      expect(random.selected?.kind, TopicKind.random);
    });

    test('missing or broken records mean no topic', () {
      expect(TopicSelection.decode(null).selected, isNull);
      expect(TopicSelection.decode('nesmysl').selected, isNull);
      expect(const TopicSelection().encode(), isNull);
    });

    test('until the chosen kind is ready the first finished topic is used', () {
      final selection = TopicSelection(
        topics: {TopicKind.random: topic(TopicKind.random, 'Stroj času')},
        preferredKind: TopicKind.news,
      );
      expect(selection.selected?.title, 'Stroj času');
    });
  });

  test('the caption says where the topic comes from', () {
    expect(topic(TopicKind.past, 'Dobas', areaId: 'zvirata', lesson: lesson).caption(preparedAt),
        'Z minulých lekcí · 4. 12.');
    // Téma uložené starší verzí aplikace lekci nezná
    expect(topic(TopicKind.past, 'Dobas', areaId: 'zvirata').caption(preparedAt),
        'Z minulých lekcí · Zvířata a mazlíčci');
    expect(topic(TopicKind.past, 'Dobas').caption(preparedAt), 'Z minulých lekcí');
    expect(topic(TopicKind.random, 'Stroj času').caption(preparedAt), 'Náhodné');
    expect(topic(TopicKind.news, 'Tygr', news: news).caption(preparedAt), 'Ze zpráv · BBC News, včera');
    expect(news.publishedLabel(DateTime(2026, 12, 12, 23)), 'dnes');
    expect(news.publishedLabel(DateTime(2026, 12, 15)), '12. 12.');
  });
}
