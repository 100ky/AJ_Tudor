/// Reprezentuje chybu v aplikaci, kterou můžeme zobrazit uživateli.
abstract class Failure {
  final String message;
  final String? code;

  const Failure(this.message, {this.code});

  @override
  String toString() => 'Failure(message: $message, code: $code)';
}

/// Chyba v databázi.
class DatabaseFailure extends Failure {
  const DatabaseFailure(super.message, {super.code});
}

/// Gemini neodpovědělo: chybí klíč nebo síť, modely jsou přetížené.
class GeminiFailure extends Failure {
  const GeminiFailure(super.message, {super.code});
}
