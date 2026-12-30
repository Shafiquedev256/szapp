import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';

import '../data/bridge.dart';
import '../data/models.dart';
import '../data/volume_profile.dart';
import 'chart_painter.dart';
import 'draw_tools.dart';

/// Finer candles than the chart's, fetched from the phone's history for a more exact profile.
class ProfileFeed {
  List<VolumeBar> bars = const [];
  int period = 0, version = 0;
  String tf = '';
  String _symbol = '';
  int _since = 0, _request = 0;
  DateTime _at = DateTime(0);
  bool _busy = false;

  void clear() {
    bars = const [];
    tf = _symbol = '';
    period = _since = 0;
    _at = DateTime(0);
    _busy = false;
    _request++;
    version++;
  }

  /// A null [tf] means the chart's candles are enough. Returns true when the data changed.
  Future<bool> refresh({required String symbol, required String? tf, required int period, required int since}) async {
    if (tf == null) {
      if (this.tf.isEmpty) return false;
      clear();
      return true;
    }
    final from = since - since % 86400;
    final same = symbol == _symbol && tf == this.tf && from >= _since;
    if (_busy || (same && DateTime.now().difference(_at).inSeconds < 60)) return false;
    _busy = true;
    final mine = ++_request;
    try {
      final raw = await Bridge.call<String>('profileBars', {'symbol': symbol, 'tf': tf, 'since': from});
      if (mine != _request) return false;
      bars = [
        for (final c in (jsonDecode(raw!) as Json)['candles'] as List) _bar(Candle.from(c as List)),
      ];
      this.tf = tf;
      this.period = period;
      _symbol = symbol;
      _since = from;
      _at = DateTime.now();
      version++;
      return true;
    } catch (_) {
      // The chart's own candles still give a profile. Try again in a minute.
      if (mine != _request) return false;
      final stale = !same;
      if (stale) {
        bars = const [];
        version++;
      }
      this.tf = tf;
      this.period = period;
      _symbol = symbol;
      _since = from;
      _at = DateTime.now();
      return stale;
    } finally {
      if (mine == _request) _busy = false;
    }
  }
}

VolumeBar _bar(Candle c) => VolumeBar(c.time, c.open, c.high, c.low, c.close, c.volume);

enum _Kind { visible, session, fixed }

/// One profile and the stretch of time it covers.
class _Block {
  _Block(this.kind, this.profile, this.bars, this.start, this.end, {this.partial = false, this.current = false});

  final _Kind kind;
  final VolumeProfile profile;
  final List<VolumeBar> bars;
  final int start, end; // UTC seconds, end exclusive
  final bool partial; // the loaded history does not reach back to the start
  final bool current; // the session still forming
  List<double> developing = const [];
  Color? accent;
}

/// Works out and draws the visible range, session and fixed range profiles.
class VolumeProfileLayer {
  ProfileSettings settings = const ProfileSettings();
  ProfileFeed feed = ProfileFeed();

  static const pocColor = Color(0xFFFF6D00), areaColor = Color(0xFF1E88E5), developingColor = Color(0xFFAB47BC);
  static const totalColor = Color(0xFF5C7FA8);

  /// Earlier sessions kept for untouched POCs.
  static const _lookBack = {SessionPeriod.day: 14 * 86400, SessionPeriod.week: 70 * 86400};

  List<_Block> _blocks = const [];
  String _key = '';
  String _note = '';

  bool _sessionsFit(int period) => period <= (settings.period == SessionPeriod.day ? 3600 : 14400);

  /// The earliest time any profile on screen needs, or null when there is none.
  int? oldestNeeded(List<Candle> candles, int from, int to, List<Shape> shapes, int period) {
    if (from >= to) return null;
    final left = candles[from].time, right = candles[to - 1].time + period;
    final needed = <int>[
      if (settings.visibleRange) left,
      if (settings.sessions && _sessionsFit(period))
        sessionStart(left, settings.period) - (settings.nakedPoc ? _lookBack[settings.period]! : 0),
      // Ranges off screen must not make the profiles on screen coarser.
      for (final s in shapes)
        if (s.kind == ShapeKind.volumeRange && s.range.end > left && s.range.start < right) s.range.start,
    ];
    return needed.isEmpty ? null : needed.reduce(min);
  }

  /// Rebuilds the profiles only when the candles, the view or the settings have changed.
  void prepare(ChartView view, int from, int to, List<Shape> shapes) {
    final candles = view.candles, last = candles.last;
    final ranges = [
      for (final s in shapes)
        if (s.kind == ShapeKind.volumeRange) s
    ];
    final left = candles[from].time, right = candles[to - 1].time + view.period;
    final key = [
      candles.length, candles.first.time, last.time, last.high, last.low, last.close, last.volume,
      left, right, view.period, feed.version, settings.encode(),
      for (final s in ranges) '${s.a.time}:${s.b.time}:${s.span}:${s.color}',
    ].join('|');
    if (key == _key) return;
    _key = key;
    _note = '';

    final chart = [for (final c in candles) _bar(c)];
    final bars = feed.period > 0 && feed.period < view.period ? mergeBars(chart, feed.bars, feed.period) : chart;
    final blocks = <_Block>[];

    _Block? block(_Kind kind, int start, int end, {bool partial = false, bool current = false}) {
      final part = bars.sublist(firstAtOrAfter(bars, start), firstAtOrAfter(bars, end));
      final profile = VolumeProfile.build(part, rowCount: settings.rows, valueArea: settings.valueArea / 100);
      if (profile == null) return null;
      final result = _Block(kind, profile, part, start, end, partial: partial, current: current);
      if (settings.developing) result.developing = VolumeProfile.developingPoc(part, rowCount: settings.rows);
      blocks.add(result);
      return result;
    }

    if (settings.visibleRange) block(_Kind.visible, left, right);

    if (settings.sessions) {
      if (!_sessionsFit(view.period)) {
        _note = settings.period == SessionPeriod.day
            ? 'Day profiles need H1 or a lower timeframe.'
            : 'Week profiles need H4 or a lower timeframe.';
      } else {
        final reach = settings.nakedPoc ? _lookBack[settings.period]! : 0;
        var i = firstAtOrAfter(bars, sessionStart(left, settings.period) - reach);
        while (i < bars.length && bars[i].time < right) {
          final start = sessionStart(bars[i].time, settings.period);
          // Comfortably inside the next session, whatever the clocks do.
          final step = settings.period == SessionPeriod.day ? 86400 : 7 * 86400;
          final end = sessionStart(start + step + 7200, settings.period);
          // The oldest session is left out when the history begins part way through it.
          final cut = i == 0 && bars.first.time >= start + view.period;
          if (!cut) block(_Kind.session, start, end, current: end > bars.last.time);
          i = max(i + 1, firstAtOrAfter(bars, end));
        }
      }
    }

    for (final shape in ranges) {
      final (:start, :end) = shape.range;
      if (end <= left || start >= right || bars.isEmpty) continue;
      // A weekend may separate the chosen start from the first candle.
      block(_Kind.fixed, start, end, partial: bars.first.time > start + 3 * 86400)?.accent = shape.paintColor;
    }
    _blocks = blocks;
  }

  /// Horizontal position of a time: candle edges, with finer candles placed inside them.
  double _x(ChartView view, int time) {
    final candles = view.candles;
    var low = 0, high = candles.length;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      candles[mid].time <= time ? low = mid + 1 : high = mid;
    }
    final i = low - 1;
    final index = i < 0
        ? (time - candles.first.time) / view.period
        : i + min(1.0, (time - candles[i].time) / view.period);
    return (index - view.first) * view.step;
  }

  double _y(ChartView view, double price) => (view.top - price) / (view.top - view.bottom) * view.size.height;

  /// Left and right edge of a block on screen.
  ({double left, double right}) _sides(ChartView view, _Block b) {
    if (b.kind == _Kind.visible) return (left: 0, right: view.size.width);
    // Ends after the last candle inside, so market closures do not stretch the block.
    final last = b.bars.last.time;
    return (left: _x(view, b.start), right: max(_x(view, b.start) + view.step, _x(view, last + _barPeriod(view))));
  }

  int _barPeriod(ChartView view) => feed.period > 0 && feed.period < view.period ? feed.period : view.period;

  /// Where the histogram of a block starts, how long its longest row is, and which way it grows.
  ({double base, double length, bool leftward}) _histogram(ChartView view, _Block b) {
    final sides = _sides(view, b), share = settings.width / 100;
    if (b.kind == _Kind.visible) {
      final length = view.size.width * share;
      return settings.onLeft
          ? (base: 0, length: length, leftward: false)
          : (base: view.size.width, length: length, leftward: true);
    }
    // Sessions and ranges grow from their own start; they use a larger share of their narrower space.
    return (base: sides.left, length: (sides.right - sides.left) * min(0.9, share * 2), leftward: false);
  }

  void paintHistograms(Canvas canvas, ChartView view, Color up, Color down) {
    for (final b in _blocks) {
      final p = b.profile, at = _histogram(view, b), sides = _sides(view, b);
      if (sides.right < 0 || sides.left > view.size.width) continue;

      if (settings.nodes) {
        final valley = Paint()..color = developingColor.withValues(alpha: 0.10);
        for (final row in p.lowNodes) {
          canvas.drawRect(_rowRect(view, p, row, sides.left, sides.right), valley);
        }
      }

      for (var i = 0; i < p.rows.length; i++) {
        final row = p.rows[i];
        if (row.total <= 0) continue;
        final strength = p.inValueArea(i) ? 0.50 : 0.22;
        var edge = at.base;
        void segment(double volume, Color color) {
          final length = volume / p.peak * at.length;
          final next = at.leftward ? edge - length : edge + length;
          canvas.drawRect(
              _rowRect(view, p, i, min(edge, next), max(edge, next), gap: true),
              Paint()..color = color.withValues(alpha: strength));
          edge = next;
        }

        if (settings.upDown) {
          segment(row.up, up);
          segment(row.down, down);
        } else {
          segment(row.total, totalColor);
        }
        if (settings.nodes && p.highNodes.contains(i)) {
          canvas.drawRect(
              _rowRect(view, p, i, min(at.base, edge), max(at.base, edge), gap: true),
              Paint()
                ..style = PaintingStyle.stroke
                ..color = developingColor);
        }
      }
    }
  }

  Rect _rowRect(ChartView view, VolumeProfile p, int row, double left, double right, {bool gap = false}) {
    final top = _y(view, p.low + p.rowHeight * (row + 1)), bottom = _y(view, p.low + p.rowHeight * row);
    // A hairline between rows, when they are tall enough to spare it.
    return Rect.fromLTRB(left, top, right, gap && bottom - top > 3 ? bottom - 1 : bottom);
  }

  void paintLevels(Canvas canvas, ChartView view, Color ink, Object? digits) {
    var line = 0;
    for (final b in _blocks) {
      final p = b.profile, sides = _sides(view, b);
      final left = sides.left, right = sides.right;

      if (settings.levels) {
        for (final value in [p.vah, p.val]) {
          _dashed(canvas, Offset(left, _y(view, value)), Offset(right, _y(view, value)), areaColor);
        }
      }
      final poc = _y(view, p.pocPrice);
      canvas.drawLine(
          Offset(left, poc),
          Offset(right, poc),
          Paint()
            ..color = pocColor
            ..strokeWidth = 1.5);

      if (settings.nakedPoc && b.kind == _Kind.session && !b.current) _paintNakedPoc(canvas, view, b);
      if (settings.developing) _paintDeveloping(canvas, view, b);

      if (b.kind == _Kind.visible) {
        // Two short lines, so nothing is cut off on a narrow phone.
        for (final s in [
          'VRVP ${_source(view)}  Vol ${compactVolume(p.total)}',
          'POC ${price(p.pocPrice, digits)}  VAH ${price(p.vah, digits)}  VAL ${price(p.val, digits)}',
        ]) {
          _text(canvas, s, Offset(4, 18 + 14.0 * line++), ink);
        }
      } else if (b.kind == _Kind.fixed && right > 0 && left < view.size.width) {
        _text(
          canvas,
          '${compactVolume(p.total)} · ${_source(view)}${b.partial ? ' · partial' : ''}',
          Offset(max(left + 2, 2), max(32, _y(view, p.high) - 14)),
          b.accent ?? ink,
        );
      }
    }
    if (_note.isNotEmpty) _text(canvas, _note, Offset(4, 18 + 14.0 * line), ink);
  }

  /// The timeframe of the candles the profile was built from.
  String _source(ChartView view) => feed.period > 0 && feed.period < view.period && feed.bars.isNotEmpty
      ? feed.tf
      : const {86400: 'D1', 14400: 'H4', 3600: 'H1', 1800: 'M30', 900: 'M15', 300: 'M5'}[view.period] ?? '';

  /// An earlier POC runs on until price comes back to it.
  void _paintNakedPoc(Canvas canvas, ChartView view, _Block b) {
    final level = b.profile.pocPrice;
    for (final c in view.candles) {
      // Touched: it is no longer naked.
      if (c.time >= b.end && c.low <= level && c.high >= level) return;
    }
    final y = _y(view, level), start = max(0.0, _sides(view, b).right);
    if (start < view.size.width) _dashed(canvas, Offset(start, y), Offset(view.size.width, y), pocColor);
  }

  void _paintDeveloping(Canvas canvas, ChartView view, _Block b) {
    final path = Path();
    var started = false;
    double y = 0;
    for (var i = 0; i < b.developing.length; i++) {
      final value = b.developing[i];
      if (value.isNaN) continue;
      final x = _x(view, b.bars[i].time), next = _y(view, value);
      // Steps: the level holds until the candle that moves it.
      if (started) {
        path
          ..lineTo(x, y)
          ..lineTo(x, next);
      } else {
        path.moveTo(x, next);
        started = true;
      }
      y = next;
    }
    if (!started) return;
    path.lineTo(_sides(view, b).right, y);
    canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = developingColor);
  }

  /// POC, VAH and VAL of the visible range on the price axis.
  void paintAxisPrices(Canvas canvas, ChartView view, Object? digits) {
    if (!settings.levels) return;
    for (final b in _blocks) {
      if (b.kind != _Kind.visible) continue;
      final p = b.profile;
      for (final (value, color) in [(p.vah, areaColor), (p.val, areaColor), (p.pocPrice, pocColor)]) {
        final y = _y(view, value);
        if (y < 0 || y > view.size.height) continue;
        _text(canvas, price(value, digits), Offset(view.size.width + 4, y - 6), Colors.white, back: color);
      }
    }
  }

  /// The row under the crosshair.
  void paintReadout(Canvas canvas, ChartView view, Offset? at, Color ink, Color surface, Object? digits) {
    if (at == null || at.dx >= view.size.width || at.dy >= view.size.height) return;
    final value = view.top - at.dy / view.size.height * (view.top - view.bottom);
    // The narrowest kind under the finger wins: a fixed range, then a session, then the visible range.
    for (final kind in _Kind.values.reversed) {
      for (final b in _blocks) {
        final sides = _sides(view, b), p = b.profile;
        if (b.kind != kind || at.dx < sides.left || at.dx > sides.right) continue;
        if (value < p.low || value > p.high) continue;
        final i = p.rowAt(value), row = p.rows[i];
        final lines = [
          '${price(p.low + p.rowHeight * i, digits)} – ${price(p.low + p.rowHeight * (i + 1), digits)}',
          'Vol ${compactVolume(row.total)} (${(row.total / p.total * 100).toStringAsFixed(1)}%)'
              '${settings.upDown ? '  ▲ ${compactVolume(row.up)}  ▼ ${compactVolume(row.down)}' : ''}',
        ];
        for (var n = 0; n < lines.length; n++) {
          _text(canvas, lines[n], Offset(4, view.size.height - 30 + 14.0 * n), surface, back: ink);
        }
        return;
      }
    }
  }

  static void _text(Canvas canvas, String s, Offset at, Color color, {Color? back}) {
    TextPainter(
      text: TextSpan(text: s, style: TextStyle(color: color, fontSize: 10, backgroundColor: back)),
      textDirection: TextDirection.ltr,
    )
      ..layout()
      ..paint(canvas, at);
  }

  /// A horizontal dashed line, drawn only where it can be seen.
  static void _dashed(Canvas canvas, Offset from, Offset to, Color color) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1;
    final end = min(to.dx, canvas.getLocalClipBounds().right);
    var x = max(from.dx, canvas.getLocalClipBounds().left);
    for (; x < end; x += 9) {
      canvas.drawLine(Offset(x, from.dy), Offset(min(x + 5, end), from.dy), paint);
    }
  }
}

/// 950, 12.3K, 4.05M.
String compactVolume(double v) {
  if (v >= 1e6) return '${(v / 1e6).toStringAsFixed(2)}M';
  if (v >= 1e3) return '${(v / 1e3).toStringAsFixed(1)}K';
  return v.toStringAsFixed(0);
}
