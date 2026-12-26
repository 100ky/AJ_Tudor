import 'package:flutter/material.dart';
import '../../core/app_theme.dart';

/// Podklad zprávy, stejný v hovoru, v drilu i v historii lekcí. Student a tutor se liší jen
/// stranou, ke které bublina patří, a odstínem.
class MessageBubble extends StatelessWidget {
  final bool byStudent;
  final VoidCallback? onLongPress;

  /// Řádek pod textem ([MessageAction] a poznámky).
  final List<Widget> actions;
  final Widget child;

  const MessageBubble({
    super.key,
    required this.byStudent,
    this.onLongPress,
    this.actions = const [],
    required this.child,
  });

  /// Největší šířka zprávy na téhle obrazovce.
  static double maxWidth(BuildContext context) => MediaQuery.sizeOf(context).width * 0.85;

  @override
  Widget build(BuildContext context) {
    const round = Radius.circular(18);
    const tail = Radius.circular(6);

    return GestureDetector(
      onLongPress: onLongPress,
      child: Container(
        constraints: BoxConstraints(maxWidth: maxWidth(context)),
        decoration: BoxDecoration(
          color: byStudent ? AppTheme.surfaceHigh : AppTheme.surface,
          borderRadius: BorderRadius.only(
            topLeft: byStudent ? round : tail,
            topRight: byStudent ? tail : round,
            bottomLeft: round,
            bottomRight: round,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(14, 10, 14, actions.isEmpty ? 10 : 0),
              child: child,
            ),
            // Tlačítka mají vlastní okraj, ikona tak lícuje s textem
            if (actions.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 4, right: 14),
                child: Row(mainAxisSize: MainAxisSize.min, children: actions),
              ),
          ],
        ),
      ),
    );
  }
}

/// Malé tlačítko u zprávy (poslech, nahlášení problému).
class MessageAction extends StatelessWidget {
  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;

  /// Místo ikony se točí kolečko.
  final bool isBusy;

  const MessageAction({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.isBusy = false,
  });

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: tooltip,
        onPressed: isBusy ? null : onPressed,
        padding: const EdgeInsets.all(10),
        constraints: const BoxConstraints(),
        style: IconButton.styleFrom(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
        icon: SizedBox.square(
          dimension: 18,
          child: isBusy
              ? const Padding(
                  padding: EdgeInsets.all(2),
                  child: CircularProgressIndicator(strokeWidth: 1.8, color: AppTheme.textSecondary),
                )
              : Icon(icon, size: 18, color: AppTheme.textSecondary),
        ),
      );
}
