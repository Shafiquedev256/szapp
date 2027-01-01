import 'package:flutter_test/flutter_test.dart';
import 'package:sz_alarm/data/models.dart';
import 'package:sz_alarm/data/trades.dart';

void main() {
  double? none(String _) => null;
  Json trade(String symbol, String direction, double entry, double stop, double lots, [int positions = 1]) => {
        'symbol': symbol,
        'direction': direction,
        'entry': entry,
        'initialStop': stop,
        'lots': lots,
        'positions': positions,
        'contractSize': contractSizeFor(symbol),
      };

  test('dollars on a USD account', () {
    expect(money(trade('XAUUSDm', 'short', 2000, 2010, 0.1, 2), 2010, none), closeTo(-200, 1e-6));
    expect(money(trade('EURUSD', 'long', 1.1000, 1.0950, 1), 1.1100, none), closeTo(1000, 1e-6));
    expect(money(trade('USDJPY', 'long', 150, 149, 0.1), 149, none), closeTo(-67.114, 0.001));
    final cross = trade('EURGBP', 'long', 0.85, 0.84, 0.1);
    expect(money(cross, 0.84, none), isNull);
    expect(money(cross, 0.84, (s) => s == 'GBPUSD' ? 1.25 : null), closeTo(-125, 1e-6));
  });

  test('result and progress', () {
    final t = trade('XAUUSD', 'short', 2000, 2010, 0.1)..['target'] = 1980;
    expect(resultFor(t, 1980, 200), 'win');
    expect(resultFor(t, 2010, -100), 'loss');
    expect(resultFor(t, 2000.5, -5), 'breakeven');
    expect(progress(t, 1990), 0.5);
    expect(progress(t, 2010), -0.5);
  });

  test('rates leave breakeven out and pairs are ranked by money', () {
    Json done(String symbol, String result, num profit) =>
        {'status': 'closed', 'symbol': symbol, 'result': result, 'profit': profit};
    final (all, pairs) = statistics([
      done('XAUUSD', 'win', 300),
      done('XAUUSD', 'loss', -100),
      done('EURUSD', 'loss', -50),
      done('EURUSD', 'breakeven', 0),
      {'status': 'open', 'symbol': 'GBPUSD'},
    ]);
    expect((all.closed, all.wins, all.losses, all.breakeven), (4, 1, 2, 1));
    expect(all.winRate, closeTo(33.33, 0.01));
    expect(all.profit, 150);
    expect([for (final p in pairs) p.symbol], ['XAUUSD', 'EURUSD']);
  });
}
