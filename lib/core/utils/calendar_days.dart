/// Kolik dní v kalendáři je mezi [from] a [to]: včerejší večer je před jedním dnem, i když od
/// něj uteklo jen pár hodin.
int calendarDaysBetween(DateTime from, DateTime to) {
  final start = from.toLocal(), end = to.toLocal();
  return DateTime.utc(end.year, end.month, end.day)
      .difference(DateTime.utc(start.year, start.month, start.day))
      .inDays;
}
