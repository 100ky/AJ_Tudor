import 'package:aj_tudor/services/agents/voice_tutor/conversation_cards.dart';
import 'package:flutter_test/flutter_test.dart';

ConversationCard _card(int id, String english, [String czech = 'cz']) =>
    ConversationCard(id: id, czech: czech, english: english);

void main() {
  group('target patterns', () {
    bool said(String back, String text) => _card(1, back).matches(ConversationCards.normalize(text));

    test('a phrase matches as whole words in any case and with punctuation', () {
      expect(said('take a sick day', 'Tomorrow I will TAKE a sick day, I think.'), isTrue);
      expect(said('take a sick day', 'I will take a sick-day.'), isTrue);
      expect(said('take a sick day', 'I will take a day off.'), isFalse);
      expect(said('in front of people', 'I am shy in front of people.'), isTrue);
    });

    test('a word or a set phrase counts in any form, a piece of a sentence only as it is', () {
      expect(said('depend on', 'It depends on the weather.'), isTrue);
      expect(said('come up with', 'I came up with a new idea.'), isTrue);
      expect(said('look forward to', "I'm looking forward to it."), isTrue);
      expect(said('harvest', 'We harvested herbs.'), isTrue);
      expect(said("clear one's head", 'Running clears my head.'), isTrue);
      expect(said('depend on', 'He is independent on Mondays.'), isFalse);
      // U gramatiky jde právě o tvar
      expect(said("didn't go", "I didn't went there."), isFalse);
      expect(_card(1, 'transcribed', 'přepsal (minulý čas)').matches('he transcribes it'), isFalse);
    });

    test('contractions and their long forms are the same', () {
      expect(said("don't speak", 'In my head I do not speak English well.'), isTrue);
      expect(said('did not relax', "This weekend I didn't relax."), isTrue);
      expect(said("I'm cooking", 'Today I am cooking soup.'), isTrue);
      expect(said("can't run", 'I cannot run today.'), isTrue);
    });

    test('notes in brackets, variants, a leading "to" and placeholders', () {
      expect(said('have been working (for some time)', 'I have been working on it.'), isTrue);
      expect(said('unwind / chill out', 'I need to chill out.'), isTrue);
      expect(said('to recommend', 'Can you recommend a film?'), isTrue);
      expect(said("clear one's head", 'I go running to clear my head.'), isTrue);
      expect(said('be created for', 'The app was created for supervisors.'), isTrue);
    });

    test('whole sentences and short common words cannot be checked in a conversation', () {
      expect(ConversationCards.targetPatterns('To start things off what is your very first sentence'), isEmpty);
      for (final word in ['Go', 'has', 'been', 'least', 'fun', 'watch']) {
        expect(ConversationCards.targetPatterns(word), isEmpty, reason: word);
      }
      expect(ConversationCards.targetPatterns('winterized'), hasLength(1));
      expect(ConversationCards.targetPatterns('at least'), hasLength(1));
      expect(ConversationCards.targetPatterns('sth'), isEmpty);
    });
  });

  group('new cards and the lesson', () {
    test('a new card is a short expression, not a sentence or a piece of one', () {
      for (final good in ['depend on', "clear one's head", 'be good at', 'have a mental block', 'treadmill', 'fun']) {
        expect(ConversationCards.isCardTarget(good), isTrue, reason: good);
      }
      for (final bad in ["didn't go", 'is fixed', 'have been working on', 'was created for', "doesn't have", '', '  ']) {
        expect(ConversationCards.isCardTarget(bad), isFalse, reason: bad);
      }
      expect(ConversationCards.isCardTarget('to start things off'), isTrue);
      expect(ConversationCards.isCardTarget('to start things off now'), isFalse);
    });

    test('a short word fits a lesson, a whole sentence does not', () {
      final cards = ConversationCards([
        _card(1, 'fun'),
        _card(2, 'To start things off, what is your first sentence?'),
        _card(3, 'take place'),
      ]);
      expect(cards.lessonCards.map((c) => c.id), [1, 3]);
      // V pokecu by krátké slovo student řekl náhodou
      expect(cards.cards.map((c) => c.id), [3]);
      expect(cards.directorPool().map((c) => c.id), [3]);
      expect(cards.markCompleted(cards.lessonCards.first), isTrue);
      expect(cards.completed.map((c) => c.id), [1]);
    });
  });

  group('card kinds', () {
    test('sentence fragments are grammar, words and set phrases are vocabulary', () {
      CardKind kind(String czech, String english) => ConversationCards.kindOf(czech, english);
      expect(kind('neodpočíval / neodpočinul si', "didn't relax"), CardKind.grammar);
      expect(kind('nepřipravený', 'not prepared'), CardKind.grammar);
      expect(kind('být vytvořen pro', 'be created for'), CardKind.grammar);
      expect(kind('mít rušný týden', 'had a busy week'), CardKind.grammar);
      expect(kind('přepsal (minulý čas)', 'transcribed'), CardKind.grammar);
      // Typ chyby v databázi je u „winterized“ gramatika, ale je to slovíčko
      expect(kind('zazimoval', 'winterized'), CardKind.vocabulary);
      expect(kind('vzít si volno', 'take a sick day'), CardKind.vocabulary);
      expect(kind('mít mentální blok', 'have a mental block'), CardKind.vocabulary);
      expect(kind('osoba', 'person'), CardKind.vocabulary);
      expect(kind('nudle (množné číslo)', 'noodles'), CardKind.vocabulary);
    });
  });

  group('completing cards', () {
    test('a card is completed once, and only when the tutor did not say the phrase', () {
      final cards = ConversationCards([_card(1, 'take a sick day'), _card(2, 'winterized')]);

      expect(
        cards.completeBy('I will take a sick day.', recentTutorLines: ['Zkus to říct: I will take a sick day.']),
        isEmpty,
      );
      expect(cards.completeBy('Yesterday I winterized the boat.').map((c) => c.id), [2]);
      expect(cards.completeBy('I winterized it again.'), isEmpty);
      expect(cards.completed.map((c) => c.id), [2]);
    });

    test('a phrase the tutor said in another form is still a repetition', () {
      final cards = ConversationCards([_card(1, 'depend on')]);
      expect(cards.completeBy('It depends on my mood.', recentTutorLines: ['Does it depend on the day?']), isEmpty);
      expect(cards.completeBy('It depends on my mood.').map((c) => c.id), [1]);
    });

    test('the lesson judge can complete a card the words did not match, but only once', () {
      final sickDay = _card(1, 'take a sick day');
      final cards = ConversationCards([sickDay, _card(2, 'winterized')]);
      expect(cards.markCompleted(sickDay), isTrue);
      expect(cards.markCompleted(sickDay), isFalse);
      expect(cards.markCompleted(_card(9, 'not in this call')), isFalse);
      expect(cards.completed.map((c) => c.id), [1]);
    });

    test('cards that cannot be checked are left out', () {
      final cards = ConversationCards([_card(1, 'Go'), _card(2, 'take place')]);
      expect(cards.cards.map((c) => c.id), [2]);
      expect(cards.completeBy("Let's go!"), isEmpty);
    });

    test('single-word cards can be skipped in literal completion and returned for judge verification', () {
      final program = _card(1, 'to program', 'programovat');
      final winterize = _card(2, 'winterize', 'zazimovat');
      final phrase = _card(3, 'take a sick day', 'vzít si volno');
      expect(program.isSingleWord, isTrue);
      expect(winterize.isSingleWord, isTrue);
      expect(phrase.isSingleWord, isFalse);

      final cards = ConversationCards([program, winterize, phrase]);
      final done = cards.completeBy(
        'Some AI generate program before I take a sick day.',
        includeSingleWords: false,
      );
      expect(done.map((c) => c.id), [3]);
      expect(cards.completed.map((c) => c.id), [3]);

      final singleMatches = cards.matchingSingleWords(
        'Some AI generate program and we winterize the boat.',
        recentTutorLines: const ['Did you winterize the boat?'],
      );
      expect(singleMatches.map((c) => c.id), [1]);
    });
  });

  group('pool for the director', () {
    test('oldest first, at most fifteen, without completed and woven cards', () {
      var now = DateTime(2026, 11, 7, 10);
      final cards = ConversationCards(
        [for (var i = 1; i <= 20; i++) _card(i, 'phrase number $i')],
        clock: () => now,
      );
      expect(cards.directorPool().map((c) => c.id), [for (var i = 1; i <= 15; i++) i]);

      cards.completeBy('I said phrase number 1 myself.');
      cards.markWoven(cards.byId(2)!);
      // Další kartička nejdřív za dvě minuty, ať hovor nesklouzne do zkoušení
      expect(cards.directorPool(), isEmpty);

      now = now.add(ConversationCards.cardSpacing);
      final pool = cards.directorPool().map((c) => c.id).toList();
      expect(pool.first, 3);
      expect(pool, hasLength(15));
      expect(pool, isNot(contains(1)));
      expect(pool, isNot(contains(2)));
    });
  });
}
