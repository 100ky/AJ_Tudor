import 'package:flutter/widgets.dart';

/// Drží posuvný obsah u konce, dokud student sám neposune nahoru. Jakmile se vrátí
/// ke konci, obsah se zase posouvá sám.
///
/// Rozhoduje tah prstem, ne vzdálenost od konce po přidání obsahu: s hranicí 140 px stačila
/// od 24. 11. jedna delší replika a chat se do konce hovoru přestal posouvat. Posun spouští
/// každá změna rozměrů, takže i delší opravný přepis nebo nápověda, která ubere místo.
class FollowEndScroll extends StatefulWidget {
  /// Sestaví posuvný obsah s předaným ovladačem.
  final Widget Function(BuildContext context, ScrollController controller) builder;

  const FollowEndScroll({super.key, required this.builder});

  @override
  State<FollowEndScroll> createState() => _FollowEndScrollState();
}

class _FollowEndScrollState extends State<FollowEndScroll> {
  final _controller = ScrollController();

  /// Jak blízko konce musí student skončit, aby se obsah zase posouval sám.
  static const double _endTolerance = 60;

  bool _following = true;

  /// Student právě táhne prstem nebo obsah po jeho tahu dojíždí.
  bool _userScrolling = false;

  /// Cíl běžícího posunu (null, když žádný neběží).
  double? _target;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    if (notification is ScrollStartNotification && notification.dragDetails != null) {
      _userScrolling = true;
    } else if (notification is ScrollEndNotification && _userScrolling) {
      _userScrolling = false;
      _following = notification.metrics.extentAfter <= _endTolerance;
      // Posun nejde spustit uprostřed ukončování předchozího, proto až po snímku
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToEnd());
    }
    return false;
  }

  bool _onMetricsChanged(ScrollMetricsNotification notification) {
    if (notification.depth == 0) _scrollToEnd();
    return false;
  }

  void _scrollToEnd() {
    if (!mounted || !_following || _userScrolling || !_controller.hasClients) return;
    final position = _controller.position;
    final end = position.maxScrollExtent;
    if (_target == end || position.pixels == end) return;
    _target = end;
    _controller
        .animateTo(end, duration: const Duration(milliseconds: 300), curve: Curves.easeOut)
        .whenComplete(() {
      if (_target == end) _target = null;
    });
  }

  @override
  Widget build(BuildContext context) => NotificationListener<ScrollMetricsNotification>(
        onNotification: _onMetricsChanged,
        child: NotificationListener<ScrollNotification>(
          onNotification: _onScroll,
          child: widget.builder(context, _controller),
        ),
      );
}
