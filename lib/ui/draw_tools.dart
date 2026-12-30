import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';

import '../data/models.dart';
import 'chart_painter.dart';

enum ShapeKind {
  trend('Trend line', Icons.show_chart),
  ray('Ray', Icons.trending_flat),
  horizontal('Horizontal line', Icons.horizontal_rule),
  vertical('Vertical line', Icons.more_vert),
  rectangle('Rectangle', Icons.rectangle_outlined),
  ellipse('Ellipse', Icons.circle_outlined),
  fibonacci('Fibonacci retracement', Icons.stacked_line_chart),
  longPosition('Long position', Icons.north_east),
  shortPosition('Short position', Icons.south_east),
  volumeRange('Fixed range volume profile', Icons.align_horizontal_left);

  const ShapeKind(this.title, this.icon);
  final String title;
  final IconData icon;
  bool get single => this == horizontal || this == vertical;
  bool get position => this == longPosition || this == shortPosition;
}

/// A point saved by time (UTC seconds) and price, so it stays put across timeframes.
class Anchor {
  const Anchor(this.time, this.price);
  final int time;
  final double price;
}

/// The painter's current scale, used to turn screen points into anchors and back.
class ChartView {
  List<Candle> candles = [];
  double first = 0, step = 1, top = 1, bottom = 0;
  Size size = Size.zero;
  int period = 3600;

  double _index(int time) {
    // Outside the loaded candles the position is estimated from the candle length.
    if (time < candles.first.time) return (time - candles.first.time) / period;
    if (time > candles.last.time) return candles.length - 1 + (time - candles.last.time) / period;
    var low = 0, high = candles.length - 1;
    while (low < high) {
      final mid = (low + high + 1) ~/ 2;
      candles[mid].time <= time ? low = mid : high = mid - 1;
    }
    return low.toDouble();
  }

  Offset offsetOf(Anchor a) =>
      Offset((_index(a.time) - first + 0.5) * step, (top - a.price) / (top - bottom) * size.height);

  Anchor anchor(Offset at, int period) {
    final i = (first + at.dx / step - 0.5).round();
    final time = i < 0
        ? candles.first.time + i * period
        : i >= candles.length
            ? candles.last.time + (i - candles.length + 1) * period
            : candles[i].time;
    return Anchor(time, top - at.dy / size.height * (top - bottom));
  }
}

class Shape {
  Shape(this.kind, this.a, this.b, [this.color = 0, this.span = 0]);

  static const colors = [Color(0xFF2962FF), Color(0xFFFF9800), Color(0xFFE91E63), Color(0xFF9C27B0)];
  static const levels = [0.0, 0.236, 0.382, 0.5, 0.618, 0.786, 1.0];

  final ShapeKind kind;
  Anchor a, b;
  int color;

  /// Volume ranges only: length in seconds of the last candle, so it stays whole on finer timeframes.
  int span;

  /// Positions only: the stop price. [a] is the entry, [b] the target price and the right edge.
  double stop = 0;

  /// 1 when the target is above the entry, -1 when below.
  int get side => kind == ShapeKind.shortPosition ? -1 : 1;

  /// Reward for one unit of risk.
  double get rewardRisk {
    final risk = (a.price - stop).abs();
    return risk == 0 ? 0 : (b.price - a.price).abs() / risk;
  }

  /// A new position from a tap: stop [risk] away, target twice that, 20 candles wide.
  void defaults(int period, double risk) {
    b = Anchor(a.time + 20 * period, a.price + side * 2 * risk);
    stop = a.price - side * risk;
  }

  /// While a new position is dragged out: the finger sets the target, the stop is half as far.
  void dragNew(Anchor to, int period, double gap) {
    final reward = (to.price - a.price) * side;
    final kept = reward > gap ? reward : 0.0;
    b = Anchor(max(to.time, a.time + 5 * period), a.price + side * kept);
    stop = a.price - side * kept / 2;
  }

  /// 0 entry, 1 target, 2 stop, 3 right edge. Stop and target stay on their own side of the entry.
  void dragPosition(int handle, Anchor to, int period, double gap) {
    double beyond(double value, double limit, int direction) =>
        (value - limit) * direction < gap ? limit + direction * gap : value;
    if (handle == 0) {
      final low = min(stop, b.price) + gap, high = max(stop, b.price) - gap;
      if (low <= high) a = Anchor(min(to.time, b.time - period), to.price.clamp(low, high));
    } else if (handle == 1) {
      b = Anchor(b.time, beyond(to.price, a.price, side));
    } else if (handle == 2) {
      stop = beyond(to.price, a.price, -side);
    } else if (handle == 3) {
      b = Anchor(max(to.time, a.time + period), b.price);
    }
  }

  /// Drags the whole shape.
  void move(ChartView view, Offset by, int period) {
    final entry = a.price;
    a = view.anchor(view.offsetOf(a) + by, period);
    b = view.anchor(view.offsetOf(b) + by, period);
    if (kind.position) stop += a.price - entry;
  }

  /// The time covered by a volume range, end exclusive.
  ({int start, int end}) get range => (start: min(a.time, b.time), end: max(a.time, b.time) + max(span, 1));

  /// The screen area of a volume range: its times, and the highs and lows of the candles inside.
  Rect rangeBox(ChartView view) {
    final (:start, :end) = range;
    final left = view.offsetOf(Anchor(min(a.time, b.time), 0)).dx - view.step / 2;
    var last = max(a.time, b.time);
    double? high, low;
    for (final c in view.candles) {
      if (c.time < start || c.time >= end) continue;
      // On a finer timeframe several candles fit inside the end candle it was drawn on.
      last = max(last, c.time);
      high = high == null ? c.high : max(high, c.high);
      low = low == null ? c.low : min(low, c.low);
    }
    final right = view.offsetOf(Anchor(last, 0)).dx + view.step / 2;
    return Rect.fromLTRB(
      left,
      view.offsetOf(Anchor(a.time, high ?? max(a.price, b.price))).dy,
      right,
      view.offsetOf(Anchor(a.time, low ?? min(a.price, b.price))).dy,
    );
  }

  Color get paintColor => colors[color % colors.length];

  static String encode(List<Shape> shapes) => jsonEncode([
        for (final s in shapes) [s.kind.name, s.a.time, s.a.price, s.b.time, s.b.price, s.color, s.span, s.stop]
      ]);

  static List<Shape> decode(String? raw) => [
        for (final v in jsonDecode(raw ?? '[]') as List)
          Shape(
            ShapeKind.values.byName(v[0] as String),
            Anchor(v[1] as int, (v[2] as num).toDouble()),
            Anchor(v[3] as int, (v[4] as num).toDouble()),
            v[5] as int,
            v.length > 6 ? v[6] as int : 0,
          )..stop = v.length > 7 ? (v[7] as num).toDouble() : 0
      ];

  /// 0 or 1 for an end, -1 for the body, null when [p] is not on the shape.
  /// Positions use the handles of [dragPosition].
  int? hit(ChartView view, Offset p) {
    final from = view.offsetOf(a), to = view.offsetOf(b);
    const reach = 18.0;
    if (kind.position) {
      final low = view.offsetOf(Anchor(a.time, stop)).dy;
      final handles = [from, to, Offset(to.dx, low), Offset(to.dx, from.dy)];
      int? best;
      var nearest = reach;
      for (var i = 0; i < handles.length; i++) {
        final distance = (p - handles[i]).distance;
        if (distance < nearest) {
          best = i;
          nearest = distance;
        }
      }
      if (best != null) return best;
      final box = Rect.fromLTRB(from.dx, min(low, to.dy), to.dx, max(low, to.dy));
      return box.contains(p) ? -1 : null;
    }
    if (kind == ShapeKind.horizontal) return (p.dy - from.dy).abs() < reach ? -1 : null;
    if (kind == ShapeKind.vertical) return (p.dx - from.dx).abs() < reach ? -1 : null;
    if (kind == ShapeKind.volumeRange) {
      final box = rangeBox(view), aFirst = a.time <= b.time;
      if ((p - box.centerLeft).distance < reach) return aFirst ? 0 : 1;
      if ((p - box.centerRight).distance < reach) return aFirst ? 1 : 0;
      return box.inflate(reach / 2).contains(p) ? -1 : null;
    }
    if ((p - from).distance < reach) return 0;
    if ((p - to).distance < reach) return 1;
    if (kind == ShapeKind.trend || kind == ShapeKind.ray) {
      final line = to - from;
      if (line.distanceSquared == 0) return null;
      var t = ((p - from).dx * line.dx + (p - from).dy * line.dy) / line.distanceSquared;
      t = max(0, kind == ShapeKind.ray ? t : min(1, t));
      return (p - from - line * t).distance < reach ? -1 : null;
    }
    return Rect.fromPoints(from, to).inflate(reach).contains(p) ? -1 : null;
  }
}

void paintShapes(Canvas canvas, ChartView view, List<Shape> shapes, Shape? selected, String symbol, Object? digits) {
  for (final s in shapes) {
    final from = view.offsetOf(s.a), to = view.offsetOf(s.b);
    final line = Paint()
      ..color = s.paintColor
      ..strokeWidth = s == selected ? 2.5 : 1.5
      ..style = PaintingStyle.stroke;
    final fill = Paint()..color = s.paintColor.withValues(alpha: 0.12);
    switch (s.kind) {
      case ShapeKind.longPosition:
      case ShapeKind.shortPosition:
        _paintPosition(canvas, view, s, s == selected, symbol, digits);
      case ShapeKind.trend:
        canvas.drawLine(from, to, line);
      case ShapeKind.ray:
        final d = to - from;
        if (d.distance > 0) canvas.drawLine(from, from + d / d.distance * 20000, line);
      case ShapeKind.horizontal:
        canvas.drawLine(Offset(0, from.dy), Offset(view.size.width, from.dy), line);
      case ShapeKind.vertical:
        canvas.drawLine(Offset(from.dx, 0), Offset(from.dx, view.size.height), line);
      case ShapeKind.rectangle:
        canvas.drawRect(Rect.fromPoints(from, to), fill);
        canvas.drawRect(Rect.fromPoints(from, to), line);
      case ShapeKind.ellipse:
        canvas.drawOval(Rect.fromPoints(from, to), fill);
        canvas.drawOval(Rect.fromPoints(from, to), line);
      case ShapeKind.fibonacci:
        // Drawn from swing start to swing end: 0 sits at the end, 1 at the start.
        for (final level in Shape.levels) {
          final y = to.dy + (from.dy - to.dy) * level;
          canvas.drawLine(Offset(min(from.dx, to.dx), y), Offset(max(from.dx, to.dx), y), line);
          final value = s.b.price + (s.a.price - s.b.price) * level;
          TextPainter(
            text: TextSpan(text: '$level  ${price(value, digits)}', style: TextStyle(color: s.paintColor, fontSize: 10)),
            textDirection: TextDirection.ltr,
          )
            ..layout()
            ..paint(canvas, Offset(min(from.dx, to.dx), y - 12));
        }
      case ShapeKind.volumeRange:
        // The histogram comes from the volume profile layer; this is its frame.
        final box = s.rangeBox(view);
        canvas.drawLine(Offset(box.left, 0), Offset(box.left, view.size.height), line..strokeWidth = 0.8);
        canvas.drawLine(Offset(box.right, 0), Offset(box.right, view.size.height), line);
        if (s == selected) {
          canvas.drawRect(box, fill);
          for (final p in [box.centerLeft, box.centerRight]) {
            canvas.drawCircle(p, 6, Paint()..color = s.paintColor);
          }
        }
    }
    if (s == selected && s.kind != ShapeKind.volumeRange && !s.kind.position) {
      for (final p in s.kind.single ? [from] : [from, to]) {
        canvas.drawCircle(p, 5, Paint()..color = s.paintColor);
      }
    }
  }
}

void _paintPosition(Canvas canvas, ChartView view, Shape s, bool selected, String symbol, Object? digits) {
  const gain = Color(0xFF089981), loss = Color(0xFFF23645);
  final entry = view.offsetOf(s.a), target = view.offsetOf(s.b);
  final stopY = view.offsetOf(Anchor(s.a.time, s.stop)).dy;
  final left = entry.dx, right = target.dx;
  canvas.drawRect(Rect.fromPoints(entry, target), Paint()..color = gain.withValues(alpha: 0.2));
  canvas.drawRect(Rect.fromPoints(entry, Offset(right, stopY)), Paint()..color = loss.withValues(alpha: 0.2));
  for (final (y, color) in [(target.dy, gain), (entry.dy, const Color(0xFF787B86)), (stopY, loss)]) {
    canvas.drawLine(Offset(left, y), Offset(right, y), Paint()
      ..color = color
      ..strokeWidth = selected ? 2 : 1);
  }

  final d = digits is num ? digits.toInt() : 5;
  String distance(double level) {
    final gap = (level - s.a.price).abs();
    final pips = gap / pipSize(symbol, d);
    final percent = s.a.price == 0 ? 0.0 : gap / s.a.price * 100;
    return '${pips.toStringAsFixed(1)} pips, ${percent.toStringAsFixed(2)}%';
  }

  void tag(String words, double y, Color back, bool above) {
    final painter = TextPainter(
      text: TextSpan(text: ' $words ', style: const TextStyle(color: Colors.white, fontSize: 10)),
      textDirection: TextDirection.ltr,
    )..layout();
    final at = Offset(left, above ? y - painter.height : y);
    canvas.drawRect(at & painter.size, Paint()..color = back);
    painter.paint(canvas, at);
  }

  // Target and stop tags sit outside the boxes, on whichever side each one is.
  final long = s.side == 1;
  tag('Target ${price(s.b.price, d)}  (${distance(s.b.price)})', target.dy, gain, long);
  tag('Stop ${price(s.stop, d)}  (${distance(s.stop)})', stopY, loss, !long);
  tag('${long ? 'Long' : 'Short'} ${price(s.a.price, d)}  R:R ${s.rewardRisk.toStringAsFixed(2)}',
      entry.dy, const Color(0xFF50535E), long);

  if (selected) {
    for (final p in [entry, target, Offset(right, stopY), Offset(right, entry.dy)]) {
      canvas.drawCircle(p, 6, Paint()..color = const Color(0xFF2962FF));
    }
  }
}
