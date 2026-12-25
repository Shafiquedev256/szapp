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

bool isUp(Object? direction) => direction == 'bullish' || direction == 'demand';

const alertTypes = ['BOS', 'MSS', 'NEW_ZONE', 'ZONE_TOUCH', 'CONFIRMATION'];
const timeframes = ['D1', 'H4', 'H1', 'M30', 'M15', 'M5'];
