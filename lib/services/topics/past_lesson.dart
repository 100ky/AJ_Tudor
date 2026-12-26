/// Minulá lekce, na kterou navazuje téma z minulých lekcí. Tutor o ní ví jen to, co je tady.
class PastLesson {
  final int sessionId;
  final DateTime startedAt;

  /// O čem jste mluvili (názvy z evidence témat), např. „Domácí cvičení a lukostřelba“.
  final String topic;

  /// Souhrn celé lekce z rozboru.
  final String summary;

  const PastLesson({
    required this.sessionId,
    required this.startedAt,
    required this.topic,
    required this.summary,
  });

  /// Den lekce, např. „18. 12.“.
  String get day {
    final local = startedAt.toLocal();
    return '${local.day}. ${local.month}.';
  }

  Map<String, dynamic> toJson() => {
        'sessionId': sessionId,
        'startedAt': startedAt.toIso8601String(),
        'topic': topic,
        'summary': summary,
      };

  /// Null, když záznamu chybí lekce nebo datum.
  static PastLesson? fromJson(Object? json) {
    if (json is! Map) return null;
    final sessionId = json['sessionId'];
    final startedAt = DateTime.tryParse(json['startedAt']?.toString() ?? '');
    if (sessionId is! int || startedAt == null) return null;
    return PastLesson(
      sessionId: sessionId,
      startedAt: startedAt,
      topic: json['topic']?.toString() ?? '',
      summary: json['summary']?.toString() ?? '',
    );
  }
}

/// Podklad pro téma z minulých lekcí: lekce, oblast z katalogu a co v ní student řekl.
class PastLessonNotes {
  final PastLesson lesson;
  final String areaId;
  final List<String> studentLines;

  const PastLessonNotes({required this.lesson, required this.areaId, required this.studentLines});
}
