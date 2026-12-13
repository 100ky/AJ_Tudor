// Zprávy jako čistá data bez závislosti na Flutteru: používá je i sestavení promptů,
// které spouští test promptů mimo aplikaci (tool/prompt_eval).

/// Veřejný kanál RSS zpravodajského webu.
class NewsFeed {
  /// Název média pro obrazovku i prompt.
  final String source;

  /// Rubrika, podle které příprava tématu střídá okruhy.
  final String section;
  final String url;

  const NewsFeed(this.source, this.section, this.url);
}

/// Jedna zpráva z kanálu RSS.
class NewsItem {
  final NewsFeed feed;
  final String headline;

  /// Shrnutí z kanálu jako prostý text.
  final String summary;

  /// Odkaz bez parametrů a kotvy: podle něj se pozná stejná zpráva.
  final String link;
  final DateTime publishedAt;

  const NewsItem({
    required this.feed,
    required this.headline,
    required this.summary,
    required this.link,
    required this.publishedAt,
  });
}

/// Zpráva, kterou už student v nabídce viděl.
class OfferedNewsEntry {
  final String link;
  final String headline;

  /// Oblast z katalogu témat, kam zprávu zařadil model (null, když ji neurčil).
  final String? areaId;
  final DateTime offeredAt;

  const OfferedNewsEntry({required this.link, required this.headline, required this.areaId, required this.offeredAt});

  Map<String, dynamic> toJson() => {
        'link': link,
        'headline': headline,
        'areaId': areaId,
        'offeredAt': offeredAt.toIso8601String(),
      };

  factory OfferedNewsEntry.fromJson(Map<String, dynamic> json) => OfferedNewsEntry(
        link: json['link'] as String,
        headline: json['headline'] as String,
        areaId: json['areaId'] as String?,
        offeredAt: DateTime.parse(json['offeredAt'] as String),
      );
}
