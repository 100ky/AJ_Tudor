/// Třída reprezentující jednotlivou zprávu v historii chatu nebo hlasového sezení.
class ChatMessage {
  /// Samotný text zprávy.
  final String text;

  /// Příznak, zda zprávu poslal uživatel/student ([true]), nebo tutor ([false]).
  final bool isUser;

  /// Čas odeslání zprávy.
  final DateTime timestamp;

  /// Vytvoří instanci zprávy.
  ChatMessage(
    this.text, {
    required this.isUser,
    DateTime? timestamp,
  }) : timestamp = timestamp ?? DateTime.now();
}
