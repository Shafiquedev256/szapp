import 'package:flutter_test/flutter_test.dart';
import 'package:sz_alarm/data/models.dart';

void main() {
  test('prices use the pair digits and tolerate missing values', () {
    expect(price(1.2, 5), '1.20000');
    expect(price(150, 3), '150.000');
    expect(price(null, 5), '—');
  });

  test('times tolerate bad input', () {
    expect(when('nonsense'), '—');
    expect(when('2026-12-25T10:00:00Z'), contains('Dec'));
  });

  test('demand and bullish are green', () {
    expect(isUp('demand'), isTrue);
    expect(isUp('bullish'), isTrue);
    expect(isUp('supply'), isFalse);
  });
}
