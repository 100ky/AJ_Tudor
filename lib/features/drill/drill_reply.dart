import 'dart:convert';

import '../../services/gemini/gemini_json.dart';

/// Odpověď modelu v drilu, tvar určuje `SystemPromptBuilder.getDrillReplySchema`.
class DrillReply {
  /// Text pro studenta, bez nových vět k překladu.
  final String text;

  /// Věty, které student poslední zprávou přeložil: číslo věty a zda dopadla správně.
  /// Překlep nebo chybějící člen větu nepokazí.
  final Map<int, bool> results;

  /// Nové české věty k překladu.
  final List<String> newSentences;

  /// Odpověď do konverzace pro model, bez anglických řešení nových vět. S nimi na očích
  /// označil za chybu i jiný správný překlad („The train departs“ místo „leaves“).
  final String forModel;

  const DrillReply({
    required this.text,
    required this.forModel,
    this.results = const {},
    this.newSentences = const [],
  });

  /// Číslo, které model k větě občas přidá („1. Včera…“). Věty čísluje aplikace.
  static final RegExp _leadingNumber = RegExp(r'^\d+[.)]\s*');

  /// Přečte odpověď modelu, [newRound] je odpověď na zadání kola. Když v ní není text ani
  /// věta, vyhodí [FormatException].
  factory DrillReply.parse(String raw, {bool newRound = false}) {
    final data = decodeModelJson(raw);
    if (data is! Map) throw const FormatException('Odpověď v drilu není objekt.');

    final results = {
      if (data['results'] case final List<dynamic> list)
        for (final result in list)
          if (result case {'sentence': final num number, 'verdict': final String verdict})
            number.toInt(): verdict != 'wrong',
    };
    final newSentences = [
      // Po překladu model občas přidá věty sám od sebe. Další kolo ale zadává aplikace, vrací
      // v něm nezvládnuté věty a předtím ukáže výsledek.
      if (newRound || results.isEmpty)
        if (data['newSentences'] case final List<dynamic> list)
          for (final sentence in list)
            if (sentence case {'czech': final String czech} when czech.trim().isNotEmpty)
              czech.trim().replaceFirst(_leadingNumber, ''),
    ];
    final reply = DrillReply(
      text: data['reply']?.toString().trim() ?? '',
      results: results,
      newSentences: newSentences,
      forModel: jsonEncode({
        ...data,
        'newSentences': [for (final czech in newSentences) {'czech': czech}],
      }),
    );
    if (reply.text.isEmpty && reply.newSentences.isEmpty) throw const FormatException('Odpověď v drilu je prázdná.');
    return reply;
  }
}
