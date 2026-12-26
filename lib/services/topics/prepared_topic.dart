import 'dart:convert';

import '../../core/utils/calendar_days.dart';
import 'past_lesson.dart';
import 'topic_catalog.dart';

export 'past_lesson.dart';

/// Odkud téma pro hovor je. Před hovorem se nabízí jedno od každého druhu.
enum TopicKind {
  /// Návrat k tomu, co student řekl v některé z minulých lekcí.
  past('Z minulých lekcí'),

  /// Náhodné téma mimo historii i profil studenta.
  random('Náhodné'),

  /// Skutečná zpráva z posledních dvou dnů.
  news('Ze zpráv');

  const TopicKind(this.label);

  /// Krátký český popisek pro obrazovku.
  final String label;
}

/// Zpráva, ze které je téma [TopicKind.news]: jediná fakta, která o ní tutor smí tvrdit.
class TopicNews {
  final String headline;
  final String summary;

  /// Název média, např. „ČT24“.
  final String source;
  final String link;
  final DateTime publishedAt;

  /// Text článku. Null, když se nestáhl, a u témat uložených před 26. 12. 2026.
  final String? article;

  const TopicNews({
    required this.headline,
    required this.summary,
    required this.source,
    required this.link,
    required this.publishedAt,
    this.article,
  });

  Map<String, dynamic> toJson() => {
        'headline': headline,
        'summary': summary,
        'source': source,
        'link': link,
        'publishedAt': publishedAt.toIso8601String(),
        if (article != null) 'article': article,
      };

  /// Null, když záznamu chybí titulek nebo datum.
  static TopicNews? fromJson(Object? json) {
    if (json is! Map) return null;
    final headline = json['headline']?.toString() ?? '';
    final publishedAt = DateTime.tryParse(json['publishedAt']?.toString() ?? '');
    if (headline.isEmpty || publishedAt == null) return null;
    return TopicNews(
      headline: headline,
      summary: json['summary']?.toString() ?? '',
      source: json['source']?.toString() ?? '',
      link: json['link']?.toString() ?? '',
      publishedAt: publishedAt,
      article: json['article']?.toString(),
    );
  }

  /// Kdy zpráva vyšla: „dnes“, „včera“, jinak datum.
  String publishedLabel(DateTime now) {
    final local = publishedAt.toLocal();
    return switch (calendarDaysBetween(publishedAt, now)) {
      <= 0 => 'dnes',
      1 => 'včera',
      _ => '${local.day}. ${local.month}.',
    };
  }
}

/// Reprezentuje připravené téma pro hlasovou konverzaci.
class PreparedTopic {
  final TopicKind kind;
  final String title;
  final String openerEn;
  final String rationale;
  final DateTime preparedAt;
  final List<String> targetWordsCz;

  /// Oblast z katalogu témat, ze které téma je (null u starších témat a divoké karty bez oblasti).
  final String? areaId;

  /// Zpráva, o které téma je (jen u [TopicKind.news]).
  final TopicNews? news;

  /// Lekce, na kterou téma navazuje (jen u [TopicKind.past]). Null u témat uložených před
  /// 26. 12. 2026 a u studenta, který ještě žádnou lekci nemá.
  final PastLesson? lesson;

  const PreparedTopic({
    this.kind = TopicKind.past,
    required this.title,
    required this.openerEn,
    required this.rationale,
    required this.preparedAt,
    this.targetWordsCz = const [],
    this.areaId,
    this.news,
    this.lesson,
  });

  /// Popisek nad názvem: druh tématu a u minulých lekcí den lekce, u zpráv médium a den.
  String caption(DateTime now) {
    final news = this.news;
    final detail = switch (kind) {
      TopicKind.past => lesson?.day ?? TopicCatalog.byId(areaId ?? '')?.label,
      TopicKind.random => null,
      TopicKind.news => news == null ? null : '${news.source}, ${news.publishedLabel(now)}',
    };
    return detail == null ? kind.label : '${kind.label} · $detail';
  }

  Map<String, dynamic> toJson() => {
        'kind': kind.name,
        'title': title,
        'openerEn': openerEn,
        'rationale': rationale,
        'preparedAt': preparedAt.toIso8601String(),
        if (targetWordsCz.isNotEmpty) 'targetWordsCz': targetWordsCz,
        if (areaId != null) 'areaId': areaId,
        if (news != null) 'news': news!.toJson(),
        if (lesson != null) 'lesson': lesson!.toJson(),
      };

  factory PreparedTopic.fromJson(Map<String, dynamic> json) => PreparedTopic(
        // Témata uložená před 13. 12. 2026 mají místo druhu příznak isRandomTopic
        kind: TopicKind.values.asNameMap()[json['kind']] ??
            (json['isRandomTopic'] == true ? TopicKind.random : TopicKind.past),
        title: json['title'] ?? '',
        openerEn: json['openerEn'] ?? '',
        rationale: json['rationale'] ?? '',
        preparedAt: DateTime.tryParse(json['preparedAt']?.toString() ?? '') ?? DateTime.now(),
        targetWordsCz: (json['targetWordsCz'] as List?)
                ?.map((e) => e.toString())
                .where((s) => s.isNotEmpty)
                .toList() ??
            const [],
        areaId: TopicCatalog.byId(json['areaId']?.toString() ?? '')?.id,
        news: TopicNews.fromJson(json['news']),
        lesson: PastLesson.fromJson(json['lesson']),
      );
}

/// Témata nabídnutá před hovorem a to vybrané, jak se ukládají do profilu.
///
/// Vybrané téma leží v JSON nahoře a ostatní v poli `others`, takže záznam jednoho tématu
/// ze starší verze aplikace se čte stejně.
class TopicSelection {
  final Map<TopicKind, PreparedTopic> topics;

  /// Druh, který si student vybral, po hovoru zase z minulých lekcí. Jeho téma ještě nemusí
  /// být připravené.
  final TopicKind preferredKind;

  const TopicSelection({this.topics = const {}, this.preferredKind = TopicKind.past});

  /// Téma pro hovor: vybraný druh, a než se jeho téma připraví, první hotové.
  PreparedTopic? get selected {
    final preferred = topics[preferredKind];
    if (preferred != null) return preferred;
    for (final kind in TopicKind.values) {
      final topic = topics[kind];
      if (topic != null) return topic;
    }
    return null;
  }

  /// Null, když žádné téma není.
  String? encode() {
    final selected = this.selected;
    if (selected == null) return null;
    return jsonEncode({
      ...selected.toJson(),
      'preferredKind': preferredKind.name,
      'others': [
        for (final topic in topics.values)
          if (topic.kind != selected.kind) topic.toJson(),
      ],
    });
  }

  /// Prázdný výběr, když záznam chybí nebo se nedá přečíst.
  static TopicSelection decode(String? json) {
    if (json == null || json.isEmpty) return const TopicSelection();
    try {
      final data = jsonDecode(json) as Map<String, dynamic>;
      final selected = PreparedTopic.fromJson(data);
      final others = [
        for (final item in data['others'] as List? ?? const []) PreparedTopic.fromJson(item as Map<String, dynamic>),
      ];
      return TopicSelection(
        topics: {
          for (final topic in [...others, selected])
            if (topic.title.isNotEmpty) topic.kind: topic,
        },
        // Vybraný druh nemusí mít téma připravené, nahoře pak leží první hotové
        preferredKind: TopicKind.values.asNameMap()[data['preferredKind']] ?? selected.kind,
      );
    } catch (_) {
      return const TopicSelection();
    }
  }
}
