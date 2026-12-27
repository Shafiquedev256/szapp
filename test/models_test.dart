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

  test('pips to a zone, from either side and inside', () {
    final zone = {'symbol': 'EURUSD', 'bottom': 1.1000, 'top': 1.1020, 'digits': 5};
    expect(pipsToZone(zone, 1.1030), closeTo(10, 1e-6));
    expect(pipsToZone(zone, 1.0995), closeTo(5, 1e-6));
    expect(pipsToZone(zone, 1.1010), 0);
    expect(pipsToZone(zone, null), isNull);
    expect(pipSize('USDJPY', 3), closeTo(0.01, 1e-12));
    expect(quoteKey(['XAUUSD'], 'XAUUSDm'), 'XAUUSD');
  });

  test('demand and bullish are green', () {
    expect(isUp('demand'), isTrue);
    expect(isUp('bullish'), isTrue);
    expect(isUp('supply'), isFalse);
  });
}
