import 'dart:math' as math;

/// Pozná rádio, televizi nebo řeč z druhého konce místnosti podle hlasitosti a určí práh,
/// nad kterým už jde o studenta.
///
/// Hlas nerozpoznává. Vychází z toho, že student mluví blíž k telefonu než zdroj v pozadí:
/// pamatuje si, jak hlasitý student v hovoru bývá, a když po jeho domluvení zní dál něco
/// aspoň o [_separationDb] tiššího, bere to jako pozadí a zvedne práh těsně nad něj.
/// V tiché místnosti po domluvení nic nezní, takže se tam práh nemění. Tichá věta po chvíli
/// ticha je pořád student: pozadí zní bez přestávky už od jeho poslední řeči.
///
/// Na začátku hovoru, než student promluví, se srovnává s [_typicalStudentLevel]. Hovor
/// začíná tutor, takže než se pozná, jestli v místnosti něco zní, stačí brát jako studenta
/// jen zřetelný hlas. Dřív rádio otevřelo řeč studenta ještě před úvodem a tutor mlčel.
class BackgroundSoundGate {
  /// Tišší bloky se berou jako ticho (základní práh detektoru pro udržení řeči).
  final double audibleLevel;

  BackgroundSoundGate({required this.audibleLevel});

  /// Jak hlasitý student bývá, než se v hovoru poprvé ozve (v lekcích 39–43 začínaly repliky
  /// v mediánu na 0,21 až 0,31, tichá místnost měla kolem 0,03).
  static const double _typicalStudentLevel = 0.21;

  /// Jak dlouho se na začátku hovoru nejdéle zjišťuje, jestli v místnosti něco zní.
  static const int _openingMs = 4000;

  /// O kolik musí být pozadí tišší než student, aby se od něj dalo oddělit.
  static const double _separationDb = 10;

  /// Až zvuk takhle blízko obvyklé hlasitosti studenta je jeho řeč v plné síle. Tišší věta
  /// v tiché místnosti občas přeleze [_separationDb] a nesmí to vypadat, že po ní zní pozadí.
  static const double _fullVoiceDb = 5;

  /// O kolik nad pozadím začíná řeč studenta a kde ještě trvá.
  static const double _startMarginDb = 4;
  static const double _holdMarginDb = 2;

  /// Z kolika posledního slyšitelného zvuku se odhaduje hlasitost studenta. Když se po tu
  /// dobu nic hlasitějšího neozve (student odešel od telefonu), odhad klesne na to, co je slyšet.
  static const int _speechWindowMs = 30000;

  /// Student je aspoň tak hlasitý jako nejhlasitější vteřina zvuku. Kratší rána nebo
  /// zakašlání odhad nezvedne.
  static const int _speechEvidenceMs = 1000;

  /// Doznívání slova a pauzy mezi slovy se do pozadí nepočítají.
  static const int _wordTailMs = 500;

  /// Z kolika posledního zvuku mimo řeč studenta se pozadí odhaduje a kolik ho stačí.
  static const int _backgroundWindowMs = 4000;
  static const int _backgroundEvidenceMs = 1500;

  /// Po takhle dlouhém tichu je jisté, že v pozadí nic nezní.
  static const int _quietRoomMs = 1300;

  /// Po kolika zvuku z mikrofonu se hlasitosti zapíšou do logu.
  static const int _reportMs = 10000;

  final _recent = _LevelWindow(_reportMs);
  int _sinceReportMs = 0;

  /// Začíná vteřinou obvyklého hlasu, skutečný hlas studenta ji postupně nahradí.
  final _audible = _LevelWindow(_speechWindowMs)..add(_typicalStudentLevel, _speechEvidenceMs);
  final _rest = _LevelWindow(_backgroundWindowMs);
  int _openingLeftMs = _openingMs;
  int _sinceStudentMs = 0;
  int _silentMs = 0;

  /// Od poslední řeči studenta bylo v místnosti ticho.
  bool _roomIsQuiet = false;

  double _studentLevel = _typicalStudentLevel;
  double? _backgroundLevel;

  /// Jak hlasitý student bývá (na začátku hovoru [_typicalStudentLevel]).
  double get studentLevel => _studentLevel;

  /// Hlasitost zvuku v pozadí (null, když po domluvení studenta nic nezní).
  double? get backgroundLevel => _backgroundLevel;

  /// Práh pro začátek řeči studenta; 0 bez pozadí (mimo začátek hovoru).
  double get startThreshold => _threshold(_startMarginDb);

  /// Práh pro trvání řeči studenta; 0 bez pozadí (mimo začátek hovoru).
  double get holdThreshold => _threshold(_holdMarginDb);

  double _threshold(double marginDb) {
    final background = _backgroundLevel;
    final quietestStudent = _studentLevel * _ratio(-_separationDb);
    if (background == null) return _openingLeftMs > 0 ? quietestStudent : 0;
    return math.min(background * _ratio(marginDb), quietestStudent);
  }

  /// Započítá další blok zvuku z mikrofonu.
  void add(double volume, int durationMs) {
    _recent.add(volume, durationMs);
    _sinceReportMs += durationMs;
    if (volume >= audibleLevel) {
      _audible.add(volume, durationMs);
      _studentLevel = _audible.loudestFor(_speechEvidenceMs);
    }
    final student = _studentLevel;
    _openingLeftMs -= durationMs;

    if (volume >= student * _ratio(-_separationDb)) {
      _sinceStudentMs = 0;
      _silentMs = 0;
      if (volume >= student * _ratio(-_fullVoiceDb)) _roomIsQuiet = false;
      return;
    }
    _silentMs = volume < audibleLevel ? _silentMs + durationMs : 0;
    if (_backgroundLevel == null && _silentMs >= _quietRoomMs) {
      _roomIsQuiet = true;
      _openingLeftMs = 0;
      _rest.clear();
    }
    _sinceStudentMs += durationMs;
    if (_roomIsQuiet || _sinceStudentMs <= _wordTailMs) return;

    _rest.add(volume, durationMs);
    final audibleMs = _rest.msAtLeast(audibleLevel);
    final steady = _rest.totalMs >= _backgroundEvidenceMs && audibleMs * 2 >= _rest.totalMs;
    _backgroundLevel = steady ? _rest.loudestFor(_rest.totalMs ~/ 10) : null;
    if (steady) _openingLeftMs = 0;
  }

  /// Hlasitosti posledních deseti vteřin zvuku pro log, jednou za tu dobu; jinak null.
  ///
  /// Podle nich se pozná, o kolik je rádio v místnosti tišší než student, i když ho
  /// aplikace od jeho řeči neoddělila.
  String? takeReport() {
    if (_sinceReportMs < _reportMs) return null;
    _sinceReportMs = 0;
    String level(double? value) => value?.toStringAsFixed(3) ?? '–';
    final total = _recent.totalMs;
    return 'tichá desetina ${level(_recent.loudestFor(total * 9 ~/ 10))}, medián ${level(_recent.loudestFor(total ~/ 2))}, '
        'hlasitá desetina ${level(_recent.loudestFor(total ~/ 10))}; student ${level(_studentLevel)}, pozadí ${level(_backgroundLevel)}';
  }

  /// Výchozí stav pro novou lekci.
  void reset() {
    _recent.clear();
    _sinceReportMs = 0;
    _audible
      ..clear()
      ..add(_typicalStudentLevel, _speechEvidenceMs);
    _rest.clear();
    _openingLeftMs = _openingMs;
    _sinceStudentMs = 0;
    _silentMs = 0;
    _roomIsQuiet = false;
    _studentLevel = _typicalStudentLevel;
    _backgroundLevel = null;
  }

  /// Poměr hlasitostí z `pcm16Volume` pro rozdíl [db]. Hlasitost je odmocnina z RMS,
  /// proto 40 dB na desetinásobek místo 20.
  static double _ratio(double db) => math.pow(10, db / 40).toDouble();
}

/// Hlasitosti bloků za posledních [maxMs] zvuku.
class _LevelWindow {
  final int maxMs;
  final List<(double, int)> _blocks = [];
  int totalMs = 0;

  _LevelWindow(this.maxMs);

  void add(double volume, int durationMs) {
    _blocks.add((volume, durationMs));
    totalMs += durationMs;
    while (totalMs > maxMs && _blocks.length > 1) {
      totalMs -= _blocks.removeAt(0).$2;
    }
  }

  /// Kolik ms zvuku mělo aspoň hlasitost [level].
  int msAtLeast(double level) => _blocks.fold(0, (sum, b) => b.$1 >= level ? sum + b.$2 : sum);

  /// Hlasitost, kterou mělo nebo překročilo aspoň [ms] zvuku.
  double loudestFor(int ms) {
    final sorted = [..._blocks]..sort((a, b) => b.$1.compareTo(a.$1));
    var covered = 0;
    for (final (volume, durationMs) in sorted) {
      covered += durationMs;
      if (covered >= ms) return volume;
    }
    return sorted.last.$1;
  }

  void clear() {
    _blocks.clear();
    totalMs = 0;
  }
}
