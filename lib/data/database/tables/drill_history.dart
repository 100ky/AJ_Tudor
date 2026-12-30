import 'package:drift/drift.dart';

/// Evidence vět, které student v Drilu překládal.
///
/// Nezvládnuté mu Dril po pár dnech vrací, zvládnuté tu zůstávají, aby je model nezadal znovu.
@DataClassName('DrilledSentence')
class DrillHistory extends Table {
  /// České zadání. Stejná věta je tu jen jednou.
  TextColumn get czech => text()();

  /// Co věta procvičuje: druh chyby (`ErrorCategory.id`), nebo téma, které si student vybral.
  TextColumn get focus => text()();

  /// Kdy ji student naposledy překládal.
  DateTimeColumn get practisedAt => dateTime()();

  /// Den, od kterého se má vrátit; null, když ji student zvládl.
  DateTimeColumn get nextReviewAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {czech};
}
