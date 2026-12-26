import 'dart:math' as math;
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/app_theme.dart';
import 'phrase_selection.dart';
import 'tutor_text_selection_recognizer.dart';
import 'tutor_text_tokens.dart';
import 'word_translation_sheet.dart';

/// Pomocná třída reprezentující geometrii jednoho slova pro 2D hit-testing.
class _WordGeometry {
  final int index;
  final Rect rect;
  const _WordGeometry(this.index, this.rect);
}

/// Pomocná třída reprezentující jeden vizuální řádek slov.
class _TextLineGeometry {
  final List<_WordGeometry> words;
  _TextLineGeometry(this.words);

  double get top => words.map((w) => w.rect.top).reduce(math.min);
  double get bottom => words.map((w) => w.rect.bottom).reduce(math.max);
  double get centerDy => (top + bottom) / 2;

  void add(_WordGeometry g) => words.add(g);
}

/// Text zprávy v chatu, stejný pro tutora i studenta: v hovoru, v drilu i v historii lekcí.
///
/// Umožňuje:
/// 1. Klepnutí na anglické slovo pro okamžitý překlad do češtiny.
/// 2. Podržení slova a tažení přes další slova pro výběr celé fráze. Tah bez podržení scrolluje.
/// 3. Klepnutí na první a následně na poslední slovo pro přesný výběr fráze.
/// 4. Otevření [WordTranslationSheet], kde jde překlad uložit do kartiček.
///
/// Slova českých vět jsou obyčejný text (viz [tokenizeTutorText]).
class InteractiveTutorText extends StatefulWidget {
  final String text;

  /// Zprávu řekl student, takže v ní můžou být chyby (na kartičku se její věta neuloží).
  final bool byStudent;

  /// Blikání kurzoru za textem (0.0–1.0), dokud zpráva ještě vzniká. Hotová ho nemá.
  final Animation<double>? cursor;

  final bool autoOpenTranslationSheet;
  final void Function(String selectedText, String fullSentence)? onSelection;

  const InteractiveTutorText({
    super.key,
    required this.text,
    this.byStudent = false,
    this.cursor,
    this.autoOpenTranslationSheet = true,
    this.onSelection,
  });

  @override
  State<InteractiveTutorText> createState() => _InteractiveTutorTextState();
}

class _InteractiveTutorTextState extends State<InteractiveTutorText> {
  late List<TutorTextToken> _tokens;
  final Map<int, GlobalKey> _wordKeys = {};

  int? _selectedStartIndex;
  int? _selectedEndIndex;

  @override
  void initState() {
    super.initState();
    _parseTokens();
  }

  @override
  void didUpdateWidget(covariant InteractiveTutorText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text == widget.text) return;
    final selected = _selectedWords();
    _parseTokens();
    // Rozepsaná zpráva přibývá za označením, to zůstane. Změnil-li se text pod ním, zruší se.
    if (!listEquals(selected, _selectedWords())) _clearSelection();
  }

  void _clearSelection() {
    if (mounted) {
      setState(() {
        _selectedStartIndex = null;
        _selectedEndIndex = null;
      });
    }
  }

  void _parseTokens() {
    _tokens = tokenizeTutorText(widget.text);
    final words = {for (final t in _tokens) if (t.isSelectableWord) t.wordIndex};
    _wordKeys.removeWhere((index, _) => !words.contains(index));
    for (final index in words) {
      _wordKeys.putIfAbsent(index, GlobalKey.new);
    }
  }

  /// Rozsah označených slov (první a poslední pořadí); null, když nic označené není.
  (int, int)? get _selectedRange {
    final (start, end) = (_selectedStartIndex, _selectedEndIndex);
    return start == null || end == null ? null : (math.min(start, end), math.max(start, end));
  }

  /// Označená slova bez interpunkce.
  List<String> _selectedWords() {
    final range = _selectedRange;
    if (range == null) return const [];
    return [
      for (final token in _tokens)
        if (token.isSelectableWord && token.wordIndex >= range.$1 && token.wordIndex <= range.$2) token.cleanWord,
    ];
  }

  /// Obdélník slova [index] v globálních souřadnicích (null, pokud ještě není vykreslené).
  Rect? _wordRect(int index) {
    final renderBox = _wordKeys[index]?.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox == null || !renderBox.hasSize || !renderBox.attached) return null;
    return renderBox.localToGlobal(Offset.zero) & renderBox.size;
  }

  /// Zda dotyk míří přímo na některé označitelné slovo.
  bool _isOnWord(Offset globalPosition) {
    return _wordKeys.keys
        .any((index) => _wordRect(index)?.inflate(4).contains(globalPosition) ?? false);
  }

  int? _findWordIndexAtPosition(Offset globalPosition) {
    if (_wordKeys.isEmpty) return null;

    final geometries = <_WordGeometry>[];
    for (final index in _wordKeys.keys) {
      final rect = _wordRect(index);
      if (rect != null) geometries.add(_WordGeometry(index, rect));
    }

    if (geometries.isEmpty) return null;

    // 1. Přímý hit-test v mírně rozšířeném obdélníku každého slova
    for (final g in geometries) {
      if (g.rect.inflate(4).contains(globalPosition)) {
        return g.index;
      }
    }

    // 2. Seskupení slov do vizuálních řádků podle svislého středu
    geometries.sort((a, b) => a.rect.center.dy.compareTo(b.rect.center.dy));

    final lines = <_TextLineGeometry>[];
    for (final g in geometries) {
      if (lines.isEmpty) {
        lines.add(_TextLineGeometry([g]));
      } else {
        final lastLine = lines.last;
        if ((g.rect.center.dy - lastLine.centerDy).abs() < 10) {
          lastLine.add(g);
        } else {
          lines.add(_TextLineGeometry([g]));
        }
      }
    }

    // Seřadíme slova uvnitř každého řádku zleva doprava
    for (final line in lines) {
      line.words.sort((a, b) => a.rect.left.compareTo(b.rect.left));
    }

    // 3. Najdeme nejvhodnější řádek podle Y souřadnice
    _TextLineGeometry bestLine = lines.first;
    if (globalPosition.dy <= lines.first.bottom) {
      bestLine = lines.first;
    } else if (globalPosition.dy >= lines.last.top) {
      bestLine = lines.last;
    } else {
      double minDyDist = double.infinity;
      for (final line in lines) {
        double dist = 0;
        if (globalPosition.dy < line.top) {
          dist = line.top - globalPosition.dy;
        } else if (globalPosition.dy > line.bottom) {
          dist = globalPosition.dy - line.bottom;
        } else {
          dist = 0;
        }
        if (dist < minDyDist) {
          minDyDist = dist;
          bestLine = line;
        }
      }
    }

    // 4. Na zvoleném řádku najdeme slovo podle X souřadnice
    final words = bestLine.words;
    if (words.isEmpty) return null;

    if (globalPosition.dx <= words.first.rect.right) {
      return words.first.index;
    }
    if (globalPosition.dx >= words.last.rect.left) {
      return words.last.index;
    }

    _WordGeometry bestWord = words.first;
    double minDxDist = double.infinity;
    for (final w in words) {
      double dist = 0;
      if (globalPosition.dx < w.rect.left) {
        dist = w.rect.left - globalPosition.dx;
      } else if (globalPosition.dx > w.rect.right) {
        dist = globalPosition.dx - w.rect.right;
      } else {
        dist = 0;
      }
      if (dist < minDxDist) {
        minDxDist = dist;
        bestWord = w;
      }
    }

    return bestWord.index;
  }

  void _onWordTapped(int index) {
    HapticFeedback.selectionClick();

    if (_selectedStartIndex != null && _selectedStartIndex != index) {
      // Rozsahový výběr (klik na první, klik na druhé slovo)
      setState(() {
        _selectedEndIndex = index;
      });
      _finishSelection();
    } else {
      // Jedno slovo
      setState(() {
        _selectedStartIndex = index;
        _selectedEndIndex = index;
      });
      _finishSelection();
    }
  }

  void _finishSelection() {
    final range = _selectedRange;
    if (range == null) return;
    final start = range.$1;

    final selectedCleanWords = _selectedWords();
    if (selectedCleanWords.isEmpty) {
      _clearSelection();
      return;
    }

    final selectedPhrase = selectedCleanWords.join(' ');

    if (widget.onSelection != null) {
      widget.onSelection!(selectedPhrase, widget.text);
    }

    if (widget.autoOpenTranslationSheet) {
      WordTranslationSheet.show(
        context,
        englishText: selectedPhrase,
        contextSentence: widget.text,
        byStudent: widget.byStudent,
        wordPosition: _tokens
            .takeWhile((token) => token.wordIndex != start)
            .where((token) => PhraseSelection.isWord(token.rawText))
            .length,
        onDismissed: _clearSelection,
      );
    }
  }

  /// O kolik políčko slova přesahuje jeho text na každou stranu. Dvě sousední políčka tak
  /// mezi slovy nechají přesně běžnou mezeru a klepnout jde i do ní.
  static const double _wordInset = 2;

  @override
  Widget build(BuildContext context) {
    final baseStyle = AppTheme.font(fontSize: 16, color: AppTheme.textPrimary, height: 1.35);
    final strongStyle = baseStyle.copyWith(fontWeight: FontWeight.w700, color: AppTheme.primaryLight);
    final emStyle = baseStyle.copyWith(fontStyle: FontStyle.italic);
    TextStyle styleOf(TutorTextToken token) =>
        token.isBold ? strongStyle : (token.isItalic ? emStyle : baseStyle);

    return RawGestureDetector(
      gestures: {
        TutorTextSelectionGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<TutorTextSelectionGestureRecognizer>(
          () => TutorTextSelectionGestureRecognizer(),
          (TutorTextSelectionGestureRecognizer instance) {
            instance
              ..isOnWord = _isOnWord
              ..onDragStart = (pos) {
                final targetIndex = _findWordIndexAtPosition(pos);
                if (targetIndex != null) {
                  setState(() {
                    _selectedStartIndex = targetIndex;
                    _selectedEndIndex = targetIndex;
                  });
                  HapticFeedback.selectionClick();
                }
              }
              ..onDragUpdate = (pos) {
                final targetIndex = _findWordIndexAtPosition(pos);
                if (targetIndex != null) {
                  if (_selectedStartIndex == null) {
                    setState(() {
                      _selectedStartIndex = targetIndex;
                      _selectedEndIndex = targetIndex;
                    });
                    HapticFeedback.selectionClick();
                  } else if (_selectedEndIndex != targetIndex) {
                    setState(() {
                      _selectedEndIndex = targetIndex;
                    });
                    HapticFeedback.selectionClick();
                  }
                }
              }
              ..onDragEnd = () {
                _finishSelection();
              }
              ..onDragCancel = () {
                _clearSelection();
              };
          },
        ),
      },
      behavior: HitTestBehavior.translucent,
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final token in _tokens)
            if (token.rawText.contains('\n'))
              const SizedBox(width: double.infinity, height: 4)
            else if (token.rawText.trim().isNotEmpty)
              token.isSelectableWord ? _buildSelectableWord(token, styleOf(token)) : _buildPlainWord(token, styleOf(token)),
          if (widget.cursor case final cursor?) _buildCursor(cursor),
        ],
      ),
    );
  }

  Widget _buildPlainWord(TutorTextToken token, TextStyle style) => Padding(
        padding: const EdgeInsets.all(_wordInset),
        child: Text(token.rawText, style: style),
      );

  Widget _buildSelectableWord(TutorTextToken token, TextStyle style) {
    final range = _selectedRange;
    final index = token.wordIndex;
    final isSelected = range != null && index >= range.$1 && index <= range.$2;
    // Označená fráze je jeden souvislý pruh, zaoblený jen na krajích
    const corner = Radius.circular(6);
    final radius = BorderRadius.horizontal(
      left: isSelected && index > range.$1 ? Radius.zero : corner,
      right: isSelected && index < range.$2 ? Radius.zero : corner,
    );

    return Material(
      key: _wordKeys[index],
      color: isSelected ? AppTheme.primary.withValues(alpha: 0.45) : Colors.transparent,
      borderRadius: radius,
      child: InkWell(
        onTap: () => _onWordTapped(index),
        borderRadius: radius,
        splashColor: AppTheme.primary.withValues(alpha: 0.25),
        highlightColor: AppTheme.primary.withValues(alpha: 0.15),
        child: _buildPlainWord(token, style),
      ),
    );
  }

  /// Kurzor nezabírá žádnou šířku, aby kvůli němu nepřibyl řádek a na konci zprávy nic neposkočilo.
  Widget _buildCursor(Animation<double> cursor) => SizedBox(
        width: 0,
        height: 18,
        child: OverflowBox(
          maxWidth: 2,
          alignment: Alignment.centerLeft,
          child: AnimatedBuilder(
            animation: cursor,
            builder: (context, _) => ColoredBox(
              color: AppTheme.textPrimary.withValues(alpha: cursor.value),
              child: const SizedBox(width: 2, height: 18),
            ),
          ),
        ),
      );
}
