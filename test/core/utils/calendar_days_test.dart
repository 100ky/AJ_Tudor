import 'package:aj_tudor/core/utils/calendar_days.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('days are counted by the calendar, not by hours', () {
    final morning = DateTime(2026, 12, 26, 7);
    expect(calendarDaysBetween(DateTime(2026, 12, 26, 1), morning), 0);
    expect(calendarDaysBetween(DateTime(2026, 12, 25, 23, 50), morning), 1);
    expect(calendarDaysBetween(DateTime(2026, 12, 18, 6), morning), 8);
    // Přes změnu času v březnu má den 23 hodin
    expect(calendarDaysBetween(DateTime(2027, 3, 27, 12), DateTime(2027, 3, 28, 12)), 1);
  });
}
