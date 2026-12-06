import 'package:flutter_test/flutter_test.dart';
import 'package:gastos/features/home/home_screen.dart';

void main() {
  final now = DateTime(2026, 10, 31, 12);

  test('without movements only the current month is shown', () {
    expect(homeMonths(now, null), [DateTime(2026, 10)]);
  });

  test('months go from the first movement to this month', () {
    final months = homeMonths(now, (DateTime(2026, 7, 3), DateTime(2026, 10)));
    expect(months, [
      DateTime(2026, 7),
      DateTime(2026, 8),
      DateTime(2026, 9),
      DateTime(2026, 10),
    ]);
  });

  test('a future-dated movement adds its month and crosses years', () {
    final months = homeMonths(now, (DateTime(2026, 11, 2), DateTime(2027, 1)));
    expect(months.first, DateTime(2026, 10));
    expect(months.last, DateTime(2027, 1));
    expect(months, hasLength(4));
  });
}
