import 'package:flutter/material.dart';
import '../app_theme.dart';

/// Povrch karty: plná tmavá výplň se zaoblenými rohy, bez rozmazání a stínu.
///
/// Název zůstal z dřívějšího skleněného vzhledu, aby se nemusely měnit všechny obrazovky.
class GlassContainer extends StatelessWidget {
  /// Obsah karty.
  final Widget child;

  /// Vnitřní odsazení. Výchozí: `EdgeInsets.all(16)`.
  final EdgeInsets padding;

  /// Zaoblení rohů. Výchozí: 16.
  final BorderRadius borderRadius;

  /// Barva výplně. Výchozí je [AppTheme.surface].
  final Color? color;

  /// Volitelný okraj. Výchozí je bez okraje.
  final BoxBorder? border;

  const GlassContainer({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.borderRadius = const BorderRadius.all(Radius.circular(16)),
    this.color,
    this.border,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: color ?? AppTheme.surface,
        borderRadius: borderRadius,
        border: border,
      ),
      child: Material(
        color: Colors.transparent,
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}
