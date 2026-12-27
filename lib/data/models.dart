typedef Json = Map<String, dynamic>;

List<Json> jsonList(Object? v) =>
    v is List ? v.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList() : <Json>[];

String text(Object? v) => v?.toString() ?? '';

/// Formats a price with the pair's digits; a dash when the server sent none.
String price(Object? v, Object? digits) {
  if (v is! num) return '—';
  final d = digits is num ? digits.toInt().clamp(0, 10) : 5;
  return v.toStringAsFixed(d);
}

/// Server times are UTC ISO strings; shown in phone local time.
String when(Object? iso) {
  final t = DateTime.tryParse(text(iso))?.toLocal();
  if (t == null) return '—';
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  String two(int n) => n.toString().padLeft(2, '0');
  return '${t.day} ${months[t.month - 1]} ${two(t.hour)}:${two(t.minute)}';
}

/// The feed's name for a symbol; EA symbols can carry broker suffixes such as XAUUSDm.
String? quoteKey(Iterable<String> keys, String symbol) {
  final name = symbol.toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');
  if (keys.contains(name)) return name;
  for (final k in keys) {
    if (name.startsWith(k) && name.length - k.length <= 3) return k;
  }
  return null;
}

/// Gold 0.1, silver 0.01; otherwise the last even decimal place (5 digits → 0.0001, 3 → 0.01).
double pipSize(String symbol, int digits) {
  final s = symbol.toUpperCase();
  if (s.startsWith('XAU') || s.startsWith('GOLD')) return 0.1;
  if (s.startsWith('XAG')) return 0.01;
  var size = 1.0;
  for (var i = 0; i < digits - digits % 2; i++) {
    size /= 10;
  }
  return size;
}

/// Pips until the price enters the zone; 0 when inside, null without a price or zone edges.
double? pipsToZone(Json zone, Object? bid) {
  final a = zone['bottom'], b = zone['top'], d = zone['digits'];
  if (bid is! num || bid <= 0 || a is! num || b is! num) return null;
  final low = a < b ? a : b, high = a < b ? b : a;
  final gap = bid > high ? bid - high : (bid < low ? low - bid : 0);
  return gap / pipSize(text(zone['symbol']), d is num ? d.toInt() : 5);
}

bool isUp(Object? direction) => direction == 'bullish' || direction == 'demand';

const alertTypes = ['BOS', 'MSS', 'NEW_ZONE', 'ZONE_TOUCH', 'CONFIRMATION'];
const timeframes = ['D1', 'H4', 'H1', 'M30', 'M15', 'M5'];
