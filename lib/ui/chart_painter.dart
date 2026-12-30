import 'dart:math';

import 'package:flutter/material.dart';

import '../data/models.dart';
import 'draw_tools.dart';
import 'volume_profile_layer.dart';

class Candle {
  Candle(this.time, this.open, this.high, this.low, this.close, [this.volume = 0]);

  factory Candle.from(List c) => Candle((c[0] as num).toInt(), (c[1] as num).toDouble(), (c[2] as num).toDouble(),
      (c[3] as num).toDouble(), (c[4] as num).toDouble(), c.length > 5 ? (c[5] as num).toDouble() : 0);

  final int time; // open time, UTC seconds
  final double open;
  double high, low, close;
  final double volume; // tick volume; 0 until the candle has been downloaded

  void update(double price) {
    close = price;
    high = max(high, price);
    low = min(low, price);
  }
}

int? _seconds(Object? iso) {
  final t = DateTime.tryParse(text(iso));
  return t == null ? null : t.millisecondsSinceEpoch ~/ 1000;
}

/// Candles, zones, and market structure drawn the way the EA draws it.
class ChartPainter extends CustomPainter {
  ChartPainter({
    required this.candles,
    required this.zones,
    required this.drawings,
    required this.pair,
    required this.bid,
    required this.visible,
    required this.offset,
    required this.fitZones,
    required this.cross,
    required this.up,
    required this.down,
    required this.ink,
    required this.view,
    required this.shapes,
    required this.profile,
    this.selected,
  });

  final ChartView view;
  final List<Shape> shapes;
  final Shape? selected;
  final VolumeProfileLayer profile;

  final List<Candle> candles;
  final List<Json> zones;
  final Json pair, drawings;
  final num? bid;
  final double visible, offset;
  final bool fitZones;
  final Offset? cross;
  final Color up, down, ink;

  // MT5 colours of the EA's zone inputs
  static const demandD1 = Color(0xFF2E8B57), supplyD1 = Color(0xFFB22222);
  static const demand = Color(0xFF66CDAA), supply = Color(0xFFFFA07A);

  static const axisWidth = 64.0, axisHeight = 20.0, rightGap = 5;

  /// The candle position at the left edge, and the loaded candles on screen as [from, to).
  static ({double first, int from, int to}) span(int count, double visible, double offset) {
    final first = count + rightGap - visible - offset;
    return (first: first, from: max(0, first.floor()), to: min(count, (first + visible).ceil()));
  }

  /// Index of the candle covering [time]; far left when it is before the loaded history.
  double indexOf(int time) {
    if (time < candles.first.time) return -1000;
    var low = 0, high = candles.length - 1;
    while (low < high) {
      final mid = (low + high + 1) ~/ 2;
      if (candles[mid].time <= time) {
        low = mid;
      } else {
        high = mid - 1;
      }
    }
    return low.toDouble();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final width = size.width - axisWidth, height = size.height - axisHeight;
    final step = width / visible;
    final (:first, :from, :to) = span(candles.length, visible, offset);
    if (from >= to) return;

    var top = candles[from].high, bottom = candles[from].low;
    for (final c in candles.sublist(from, to)) {
      top = max(top, c.high);
      bottom = min(bottom, c.low);
    }
    if (fitZones) {
      for (final z in zones) {
        top = max(top, (z['top'] as num).toDouble());
        bottom = min(bottom, (z['bottom'] as num).toDouble());
      }
    }
    final pad = max((top - bottom) * 0.05, 1e-5);
    top += pad;
    bottom -= pad;

    double x(double index) => (index - first + 0.5) * step;
    double y(num p) => (top - p) / (top - bottom) * height;
    double xAt(int time) => x(indexOf(time));
    final digits = pair['digits'];
    view
      ..candles = candles
      ..first = first
      ..step = step
      ..top = top
      ..bottom = bottom
      ..size = Size(width, height);
    final paint = Paint()..strokeWidth = 1;

    void label(String s, Offset at, Color color, {Color? back}) {
      final painter = TextPainter(
        text: TextSpan(text: s, style: TextStyle(color: color, fontSize: 10, backgroundColor: back)),
        textDirection: TextDirection.ltr,
      )..layout();
      painter.paint(canvas, at);
    }

    for (var i = 0; i <= 5; i++) {
      final p = top - (top - bottom) * i / 5;
      canvas.drawLine(Offset(0, y(p)), Offset(width, y(p)), paint..color = ink.withValues(alpha: 0.08));
      label(price(p, digits), Offset(width + 4, min(y(p), height - 12)), ink);
    }
    for (var i = from; i < to; i += max(1, visible ~/ 4)) {
      label(when(DateTime.fromMillisecondsSinceEpoch(candles[i].time * 1000).toIso8601String()),
          Offset(x(i.toDouble()), height + 4), ink);
    }

    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, 0, width, height));

    for (final z in zones) {
      final start = _seconds(z['candleTime']);
      if (start == null) continue;
      final status = text(z['status']);
      final past = status == 'confirmed' || status == 'invalidated';
      final end = past ? _seconds(z['${status}At']) : null;
      final buy = isUp(z['direction']), daily = z['level'] == 'D1';
      var color = daily ? (buy ? demandD1 : supplyD1) : (buy ? demand : supply);
      if (past) color = color.withValues(alpha: 0.45);
      final rect = Rect.fromLTRB(
          max(0, xAt(start)), y(z['top'] as num), end == null ? width : xAt(end), y(z['bottom'] as num));
      if (rect.right <= 0) continue;
      if (past) {
        for (final side in [(rect.topLeft, rect.topRight), (rect.bottomLeft, rect.bottomRight)]) {
          _line(canvas, side.$1, side.$2, color, 2);
        }
      } else {
        canvas.drawRect(rect, Paint()..color = color.withValues(alpha: 0.35));
      }
      final note = past ? ' - $status' : (status == 'touched' ? ' - touched, waiting for M15' : '');
      label('${z['level']} ${buy ? 'Demand' : 'Supply'}$note', rect.topLeft - const Offset(0, 12), color);
    }

    // Histograms sit behind the candles, their levels in front.
    profile.prepare(view, from, to, shapes);
    profile.paintHistograms(canvas, view, up, down);

    for (var i = from; i < to; i++) {
      final c = candles[i], cx = x(i.toDouble());
      paint.color = c.close >= c.open ? up : down;
      canvas.drawLine(Offset(cx, y(c.high)), Offset(cx, y(c.low)), paint);
      canvas.drawRect(
          Rect.fromLTRB(cx - step * 0.35, y(max(c.open, c.close)), cx + step * 0.35, y(min(c.open, c.close)) + 1),
          paint);
    }

    final start = candles.first.time;
    for (final l in drawings['lines'] as List? ?? []) {
      final t1 = (l[0] as num).toInt(), t2 = (l[2] as num).toInt();
      if (t2 < start) continue;
      var p1 = (l[1] as num).toDouble();
      final p2 = (l[3] as num).toDouble();
      // A line that began before the loaded history is cut at the left edge, keeping its slope.
      if (t1 < start && t2 > t1) p1 += (p2 - p1) * (start - t1) / (t2 - t1);
      _line(canvas, Offset(xAt(max(t1, start)), y(p1)), Offset(xAt(t2), y(p2)), _colour(l[5]), l[4] as int);
    }
    for (final t in drawings['texts'] as List? ?? []) {
      final time = (t[0] as num).toInt();
      if (time < start) continue;
      // MT5 anchor: which point of the text sits on the price
      final anchor = t[3] as int;
      final fx = anchor <= 2 ? 0.0 : (anchor >= 4 && anchor <= 6 ? 1.0 : 0.5);
      final fy = const [0, 6, 7].contains(anchor) ? 0.0 : (anchor >= 2 && anchor <= 4 ? 1.0 : 0.5);
      final painter = TextPainter(
        text: TextSpan(text: t[2] as String, style: TextStyle(color: _colour(t[4]), fontSize: 10)),
        textDirection: TextDirection.ltr,
      )..layout();
      painter.paint(canvas, Offset(xAt(time) - painter.width * fx, y(t[1] as num) - painter.height * fy));
    }

    profile.paintLevels(canvas, view, ink, digits);
    paintShapes(canvas, view, shapes, selected, text(pair['symbol']), digits);

    if (bid != null) {
      canvas.drawLine(Offset(0, y(bid!)), Offset(width, y(bid!)), paint..color = ink.withValues(alpha: 0.6));
    }
    canvas.restore();

    final surface = ink.computeLuminance() > 0.5 ? Colors.black : Colors.white;
    profile.paintAxisPrices(canvas, view, digits);
    if (bid != null) label(price(bid, digits), Offset(width + 4, y(bid!) - 6), surface, back: ink);

    final at = cross;
    if (at != null && at.dx < width && at.dy < height) {
      paint.color = ink;
      canvas.drawLine(Offset(at.dx, 0), Offset(at.dx, height), paint);
      canvas.drawLine(Offset(0, at.dy), Offset(width, at.dy), paint);
      label(price(top - at.dy / height * (top - bottom), digits), Offset(width + 4, at.dy - 6), surface, back: ink);
      final i = (first + at.dx / step).floor();
      if (i >= 0 && i < candles.length) {
        final c = candles[i];
        label(
          'O ${price(c.open, digits)}  H ${price(c.high, digits)}  '
          'L ${price(c.low, digits)}  C ${price(c.close, digits)}',
          const Offset(4, 4),
          surface,
          back: ink,
        );
      }
    }
    profile.paintReadout(canvas, view, at, ink, surface, digits);
  }

  static Color _colour(Object? hex) => Color(0xFF000000 | int.parse(text(hex).substring(1), radix: 16));

  /// MT5 line styles: 0 solid, 1 dash, 2 dot, 3 dash-dot.
  static void _line(Canvas canvas, Offset from, Offset to, Color color, int style) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1;
    final pattern = const [<double>[], [8.0, 4.0], [2.0, 3.0], [8.0, 3.0, 2.0, 3.0]][style.clamp(0, 3)];
    final length = (to - from).distance;
    if (pattern.isEmpty || length == 0) return canvas.drawLine(from, to, paint);
    final unit = (to - from) / length;
    var at = 0.0;
    for (var i = 0; at < length; i++) {
      final next = min(at + pattern[i % pattern.length], length);
      if (i.isEven) canvas.drawLine(from + unit * at, from + unit * next, paint);
      at = next;
    }
  }

  // Candles are updated in place, so every rebuild repaints.
  @override
  bool shouldRepaint(ChartPainter old) => true;
}
