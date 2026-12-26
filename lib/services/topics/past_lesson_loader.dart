import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/data_providers.dart';
import 'past_lesson.dart';
import 'topic_planner.dart';

/// Nejvýš tolik znaků z replik studenta jde do podkladů k jedné lekci.
const int maxStudentChars = 3000;

/// Podklady k lekcím, ve kterých jste o oblastech z [plan] mluvili naposledy.
///
/// Bez nich znal model jen oblast a psal obecná témata („Domácí práce a úklid“), která se od
/// náhodných nedala poznat. Oblast, o které jste ještě nemluvili, podklady nemá.
Future<List<PastLessonNotes>> loadPastLessonNotes(Ref ref, TopicPlan plan) async {
  final repo = ref.read(sessionRepositoryProvider);
  final notes = <PastLessonNotes>[];
  for (final offer in plan.offers) {
    final sessionId = offer.lastSessionId;
    final session = sessionId == null ? null : await repo.getSession(sessionId);
    if (session == null) continue;
    final summary = session.topicSummary?.trim() ?? '';
    final transcripts = await repo.getTranscripts(session.id);
    notes.add(PastLessonNotes(
      areaId: offer.area.id,
      lesson: PastLesson(
        sessionId: session.id,
        startedAt: session.startedAt,
        topic: offer.lastTitles.join('; '),
        summary: summary == 'Bez popisu' ? '' : summary,
      ),
      studentLines: tellingLines([
        for (final line in transcripts)
          if (line.speaker == 'user') line.content.trim(),
      ]),
    ));
  }
  return notes;
}

/// Repliky, ze kterých se dá něco vyčíst: aspoň čtyři slova, každá jednou (student po tutorovi
/// opakuje opravené věty). Když jich je na [maxChars] moc, vypadnou nejkratší. Pořadí zůstává.
List<String> tellingLines(List<String> lines, {int maxChars = maxStudentChars}) {
  final seen = <String>{};
  final telling = [
    for (final line in lines)
      if (line.split(RegExp(r'\s+')).length >= 4 && seen.add(line.toLowerCase())) line,
  ];
  final byLength = [for (var i = 0; i < telling.length; i++) i]
    ..sort((a, b) => telling[b].length.compareTo(telling[a].length));
  final kept = <int>{};
  var chars = 0;
  for (final i in byLength) {
    if (chars + telling[i].length > maxChars) continue;
    chars += telling[i].length;
    kept.add(i);
  }
  return [
    for (final (i, line) in telling.indexed)
      if (kept.contains(i)) line,
  ];
}
