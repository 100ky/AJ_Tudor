import 'package:flutter_test/flutter_test.dart';
import 'package:aj_tudor/services/agents/topic_preparation_agent.dart';
import 'package:aj_tudor/services/prompt/system_prompt_builder.dart';
import 'package:aj_tudor/services/topics/news_feed_service.dart';

void main() {
  group('SystemPromptBuilder Tests for User Facts & Topic Preparation', () {
    test('buildTutorPrompt includes user facts and anti-repetition rules', () {
      const facts = '["Má psa jménem Rex", "Pracuje v IT"]';
      final prompt = SystemPromptBuilder.buildTutorPrompt(
        userFacts: facts,
        targetLevel: 'B1',
      );

      expect(prompt.contains('CO VÍŠ O STUDENTOVI ("O MNĚ" / OSOBNÍ FAKTA)'), true);
      expect(prompt.contains('Má psa jménem Rex'), true);
      expect(prompt.contains('PŘÍSNÝ ZÁKAZ OPAKOVANÝCH ZÁKLADNÍCH DOTAZŮ'), true);
      expect(prompt.contains('Do you have any pets?'), true);
    });

    test('buildAnalysisPrompt and schema contains newLearnedUserFacts', () {
      final prompt = SystemPromptBuilder.buildAnalysisPrompt();
      expect(prompt.contains('EXTRAKCE NOVÝCH OSOBNÍCH FAKTŮ O STUDENTOVI ("O MNĚ")'), true);

      final schema = SystemPromptBuilder.getAnalysisResponseSchema();
      final properties = schema['properties'] as Map<String, dynamic>;
      expect(properties.containsKey('newLearnedUserFacts'), true);
      expect((schema['required'] as List).contains('newLearnedUserFacts'), true);
    });

    test('buildTopicPreparationPrompt and schema is valid', () {
      final prompt = SystemPromptBuilder.buildTopicPreparationPrompt(
        targetLevel: 'B1',
        userFacts: '["Má psa"]',
        recentTopics: 'Filmy a kino',
        recentTranscriptsSnippet: 'Student: I watched Inception yesterday.\nTudor: Great movie!',
        memoryBriefing: 'Procvičit minulý čas',
      );

      expect(prompt.contains('PŘÍSNÝ ZÁKAZ OPAKOVANÝCH OTÁZEK NA ZNÁMÁ FAKTA'), true);
      expect(prompt.contains('ZÁKAZ BIZARNOSTÍ'), true);
      expect(prompt.contains('Má psa'), true);
      expect(prompt.contains('Filmy a kino'), true);
      expect(prompt.contains('Inception'), true);

      final schema = SystemPromptBuilder.getTopicPreparationResponseSchema();
      expect((schema['required'] as List).contains('topicTitle'), true);
      expect((schema['required'] as List).contains('openerEn'), true);
      expect((schema['required'] as List).contains('rationale'), true);
    });

    test('buildTopicPreparationPrompt correctly embeds avoidTopics block', () {
      final prompt = SystemPromptBuilder.buildTopicPreparationPrompt(
        targetLevel: 'B1',
        avoidTopics: ['Hudba z dětství', 'Oblíbené filmy'],
      );

      expect(prompt.contains('PŘÍSNĚ ZAKÁZANÁ TÉMATA'), true);
      expect(prompt.contains('Hudba z dětství'), true);
      expect(prompt.contains('Oblíbené filmy'), true);
    });

    test('buildFactExtractionFromHistoryPrompt and schema is valid', () {
      final prompt = SystemPromptBuilder.buildFactExtractionFromHistoryPrompt();
      expect(prompt.contains('Domácí mazlíčky'), true);
      expect(prompt.contains('Koníčky a záliby'), true);

      final schema = SystemPromptBuilder.getFactExtractionSchema();
      expect((schema['required'] as List).contains('facts'), true);
    });

    test('buildRandomTopicPreparationPrompt embeds wildcard instructions and avoidTopics', () {
      final prompt = SystemPromptBuilder.buildRandomTopicPreparationPrompt(
        targetLevel: 'B2',
        avoidTopics: ['Cestování vlakem'],
      );

      expect(prompt.contains('Divokou kartu / Wildcard'), true);
      expect(prompt.contains('ABSOLUTNÍ IGNOROVÁNÍ HISTORIE'), true);
      expect(prompt.contains('PŘÍSNĚ ZAKÁZANÁ TÉMATA'), true);
      expect(prompt.contains('Cestování vlakem'), true);
      expect(prompt.contains('B2'), true);
    });

    test('the news prompt lists the stories, what was offered and which areas to skip', () {
      final now = DateTime.utc(2026, 12, 13, 18);
      OfferedNewsEntry offered(String headline, String? areaId) =>
          OfferedNewsEntry(link: 'https://example.com/$headline', headline: headline, areaId: areaId, offeredAt: now);

      final prompt = SystemPromptBuilder.buildNewsTopicPreparationPrompt(
        targetLevel: 'B2',
        now: now,
        items: [
          NewsItem(
            feed: NewsFeedService.feeds[1],
            headline: 'World’s smallest Christmas tree',
            summary: 'Scientists made a tiny fir-shaped molecule.',
            link: 'https://example.com/tree',
            publishedAt: now.subtract(const Duration(hours: 5)),
          ),
        ],
        // Vynechají se oblasti posledních dvou zpráv, starší už ne
        offered: [offered('Tygr', 'zvirata'), offered('Roboti', 'technologie'), offered('Grilování', 'jidlo')],
      );

      expect(
        prompt,
        contains('1. [The Guardian, věda, před 5 h] World’s smallest Christmas tree | Scientists made a tiny'),
      );
      expect(prompt, contains('- Tygr\n- Roboti\n- Grilování'));
      final skipped = prompt.split('\n').singleWhere((line) => line.startsWith('ZAKÁZANÉ OKRUHY'));
      expect(skipped, allOf(contains('Zvířata a mazlíčci'), contains('Technologie a internet')));
      expect(skipped, isNot(contains('Jídlo a vaření')));
      expect(prompt, contains('Úroveň angličtiny: B2'));
      expect(SystemPromptBuilder.getNewsTopicResponseSchema()['required'], containsAll(['newsNumber', 'openerEn']));
    });

    test('the tutor gets the story of a news topic and must not add facts to it', () {
      final news = TopicNews(
        headline: 'Escaped tiger recaptured alive in India',
        summary: 'A tiger was on the loose for a week.',
        source: 'BBC News',
        link: 'https://example.com/tiger',
        publishedAt: DateTime(2026, 12, 12, 20),
      );

      final prompt = SystemPromptBuilder.buildTutorPrompt(targetLevel: 'B1', news: news);

      expect(prompt, contains('ZPRÁVA, KTEROU HOVOR ZAČÍNÁ (skutečná zpráva, BBC News, 12. 12. 2026)'));
      expect(prompt, contains('Co se ví: A tiger was on the loose for a week.'));
      expect(prompt, contains('O zprávě víš jen to, co je tady napsané.'));
      // Lekce 45: na otázku po zraněných odpověděl „Thankfully, no one was harmed“, ve zprávě to nebylo
      expect(prompt, contains('netvrď, jestli se někomu něco stalo'));
      expect(
        SystemPromptBuilder.buildTutorPrompt(targetLevel: 'B1'),
        isNot(contains('ZPRÁVA, KTEROU HOVOR ZAČÍNÁ')),
      );
    });
  });
}
