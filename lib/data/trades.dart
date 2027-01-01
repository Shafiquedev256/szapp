import 'models.dart';

/// Money and statistics for trades on a USD account. No Flutter imports.

const _currencies = {
  'USD', 'EUR', 'GBP', 'JPY', 'CHF', 'AUD', 'NZD', 'CAD', 'SEK', 'NOK', 'DKK', 'PLN', 'HUF', 'CZK', 'TRY', 'ZAR',
  'MXN', 'SGD', 'HKD', 'CNH', 'THB',
};

String _letters(String symbol) => symbol.toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');

/// Units in one lot on an Exness standard account. Other symbols start at 1 and can be typed over.
double contractSizeFor(String symbol) {
  final s = _letters(symbol);
  if (s.startsWith('XAU') || s.startsWith('GOLD')) return 100;
  if (s.startsWith('XAG')) return 5000;
  if (s.startsWith('USOIL') || s.startsWith('UKOIL')) return 1000;
  final forex = s.length >= 6 && _currencies.contains(s.substring(0, 3)) && _currencies.contains(s.substring(3, 6));
  return forex ? 100000 : 1;
}

/// Dollars for one unit of the pair's quote currency; null when no rate is available.
double? usdPerQuote(String symbol, double price, double? Function(String symbol) bidOf) {
  final s = _letters(symbol);
  if (s.length < 6) return 1;
  final base = s.substring(0, 3), quote = s.substring(3, 6);
  if (quote == 'USD' || !_currencies.contains(quote)) return 1;
  if (base == 'USD') return price > 0 ? 1 / price : null;
  final direct = bidOf('${quote}USD');
  if (direct != null && direct > 0) return direct;
  final inverse = bidOf('USD$quote');
  return inverse != null && inverse > 0 ? 1 / inverse : null;
}

double _number(Object? v) => v is num ? v.toDouble() : 0;

int sideOf(Json trade) => trade['direction'] == 'short' ? -1 : 1;

/// Profit in dollars if all positions closed at [exit]; negative is a loss. Null without a conversion rate.
double? money(Json trade, double exit, double? Function(String symbol) bidOf) {
  final rate = usdPerQuote(text(trade['symbol']), exit, bidOf);
  if (rate == null) return null;
  final units = _number(trade['lots']) * _number(trade['positions']) * _number(trade['contractSize']);
  return (exit - _number(trade['entry'])) * sideOf(trade) * units * rate;
}

/// An exit within a tenth of the original stop distance from the entry is breakeven.
String resultFor(Json trade, double exit, double profit) {
  final entry = _number(trade['entry']);
  if ((exit - entry).abs() <= (entry - _number(trade['initialStop'])).abs() * 0.1 || profit == 0) return 'breakeven';
  return profit > 0 ? 'win' : 'loss';
}

/// 1 is at the target, 0 at the entry, below 0 on the losing side.
double progress(Json trade, double price) {
  final distance = _number(trade['target']) - _number(trade['entry']);
  return distance == 0 ? 0 : (price - _number(trade['entry'])) / distance;
}

class Totals {
  Totals(this.symbol, List<Json> trades)
      : closed = trades.length,
        wins = trades.where((t) => t['result'] == 'win').length,
        losses = trades.where((t) => t['result'] == 'loss').length,
        profit = trades.fold(0.0, (sum, t) => sum + _number(t['profit']));

  final String symbol;
  final int closed, wins, losses;
  final double profit;

  int get breakeven => closed - wins - losses;

  /// Breakeven trades count in neither rate.
  double get winRate => wins + losses == 0 ? 0 : wins / (wins + losses) * 100;
  double get lossRate => wins + losses == 0 ? 0 : losses / (wins + losses) * 100;
}

/// Totals for all closed trades, and per pair from the most to the least money.
(Totals, List<Totals>) statistics(List<Json> trades) {
  final closed = trades.where((t) => t['status'] == 'closed').toList();
  final bySymbol = <String, List<Json>>{};
  for (final t in closed) {
    bySymbol.putIfAbsent(text(t['symbol']), () => []).add(t);
  }
  final pairs = [for (final e in bySymbol.entries) Totals(e.key, e.value)]
    ..sort((a, b) => b.profit.compareTo(a.profit));
  return (Totals('', closed), pairs);
}
