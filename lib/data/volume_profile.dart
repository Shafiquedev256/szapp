/// Volume profile maths. Pure Dart (no Flutter imports), so it can be tested on its own.
///
/// cTrader reports tick volume (the number of price changes), not traded lots. Forex and CFDs have no
/// central exchange, so tick volume is the usual stand-in for every profile built from broker data.
library;

import 'dart:convert';
import 'dart:math';

/// One candle as the profile sees it.
class VolumeBar {
  const VolumeBar(this.time, this.open, this.high, this.low, this.close, this.volume);

  final int time; // open time, UTC seconds
  final double open, high, low, close, volume;
}

class ProfileRow {
  double up = 0, down = 0;
  double get total => up + down;
}

/// Volume traded at each price over a set of candles.
class VolumeProfile {
  VolumeProfile._(this.low, this.rowHeight, this.rows);

  final double low, rowHeight;
  final List<ProfileRow> rows; // from the lowest price upwards

  double total = 0, peak = 0;
  int poc = 0, valueLow = 0, valueHigh = 0; // row indexes

  /// High and low volume nodes, as row indexes.
  List<int> highNodes = const [], lowNodes = const [];

  double get high => low + rowHeight * rows.length;
  double get pocPrice => priceOf(poc);

  /// Value area high and low: the outer edges of the rows that hold the value area.
  double get vah => low + rowHeight * (valueHigh + 1);
  double get val => low + rowHeight * valueLow;

  /// Middle price of a row.
  double priceOf(int row) => low + rowHeight * (row + 0.5);

  int rowAt(double price) => ((price - low) / rowHeight).floor().clamp(0, rows.length - 1);

  bool inValueArea(int row) => row >= valueLow && row <= valueHigh;

  /// Null when there is nothing to measure.
  static VolumeProfile? build(List<VolumeBar> bars, {int rowCount = 50, double valueArea = 0.7}) {
    final grid = _Grid.of(bars, rowCount);
    if (grid == null) return null;
    final profile = VolumeProfile._(grid.low, grid.height, List.generate(grid.count, (_) => ProfileRow()));
    for (final bar in bars) {
      final upward = bar.close >= bar.open;
      grid.spread(bar, (row, volume) {
        upward ? profile.rows[row].up += volume : profile.rows[row].down += volume;
      });
    }
    for (final row in profile.rows) {
      profile.total += row.total;
      profile.peak = max(profile.peak, row.total);
    }
    if (profile.total <= 0) return null;
    profile
      ..poc = _highest([for (final r in profile.rows) r.total])
      .._findValueArea(valueArea)
      .._findNodes();
    return profile;
  }

  /// Starts at the POC and keeps taking the heavier pair of rows above or below until the share is reached.
  void _findValueArea(double share) {
    var from = poc, to = poc, held = rows[poc].total;
    final target = total * share.clamp(0.0, 1.0);
    // The tolerance keeps rounding errors from adding one pair too many.
    while (held < target - total * 1e-9 && (from > 0 || to < rows.length - 1)) {
      var above = 0.0, below = 0.0;
      final upTo = min(to + 2, rows.length - 1), downTo = max(from - 2, 0);
      for (var i = to + 1; i <= upTo; i++) {
        above += rows[i].total;
      }
      for (var i = downTo; i < from; i++) {
        below += rows[i].total;
      }
      if (to < rows.length - 1 && (from == 0 || above >= below)) {
        to = upTo;
        held += above;
      } else {
        from = downTo;
        held += below;
      }
    }
    valueLow = from;
    valueHigh = to;
  }

  /// Peaks (accepted prices) and valleys (rejected prices) of the smoothed profile.
  void _findNodes() {
    final n = rows.length;
    final smooth = List.generate(n, (i) {
      var sum = 0.0, count = 0;
      for (var j = max(0, i - 1); j <= min(n - 1, i + 1); j++) {
        sum += rows[j].total;
        count++;
      }
      return sum / count;
    });
    final reach = max(2, n ~/ 16), mean = total / n;
    final highs = <int>[], lows = <int>[];
    var lastHigh = -n, lastLow = -n;
    for (var i = 0; i < n; i++) {
      final from = max(0, i - reach), to = min(n - 1, i + reach);
      var top = smooth[i], bottom = smooth[i];
      for (var j = from; j <= to; j++) {
        top = max(top, smooth[j]);
        bottom = min(bottom, smooth[j]);
      }
      // One marker for a flat stretch.
      if (smooth[i] >= top && smooth[i] > mean && i - lastHigh > reach) {
        highs.add(i);
        lastHigh = i;
      }
      // A valley needs clearly more volume on both sides, so the thin ends of the range do not count.
      if (smooth[i] <= bottom && i >= reach && i < n - reach && i - lastLow > reach) {
        final left = smooth.sublist(from, i).reduce(max), right = smooth.sublist(i + 1, to + 1).reduce(max);
        if (smooth[i] < min(left, right) * 0.7) {
          lows.add(i);
          lastLow = i;
        }
      }
    }
    highNodes = highs;
    lowNodes = lows;
  }

  /// The POC price after each candle, to show how it moved while the range built up.
  static List<double> developingPoc(List<VolumeBar> bars, {int rowCount = 50}) {
    final grid = _Grid.of(bars, rowCount);
    if (grid == null) return const [];
    final held = List<double>.filled(grid.count, 0);
    final path = <double>[];
    var best = -1;
    for (final bar in bars) {
      grid.spread(bar, (row, volume) {
        held[row] += volume;
        if (best < 0 || held[row] > held[best]) best = row;
      });
      // No price until the first candle with volume.
      path.add(best < 0 ? double.nan : grid.low + grid.height * (best + 0.5));
    }
    return path;
  }

  /// The heaviest row; of equal rows, the one nearest the middle.
  static int _highest(List<double> values) {
    final middle = (values.length - 1) / 2;
    var best = 0;
    for (var i = 1; i < values.length; i++) {
      final more = values[i] - values[best];
      if (more > 1e-9 || (more.abs() <= 1e-9 && (i - middle).abs() < (best - middle).abs())) best = i;
    }
    return best;
  }
}

/// Equal price rows covering a set of candles.
class _Grid {
  const _Grid(this.low, this.height, this.count);

  final double low, height;
  final int count;

  static _Grid? of(List<VolumeBar> bars, int rowCount) {
    if (bars.isEmpty || rowCount < 1) return null;
    var low = bars.first.low, high = bars.first.high;
    for (final b in bars) {
      low = min(low, b.low);
      high = max(high, b.high);
    }
    // A flat market still gets one thin row.
    if (high <= low) return _Grid(low - 5e-6, 1e-5, 1);
    return _Grid(low, (high - low) / rowCount, rowCount);
  }

  int _row(double price) => ((price - low) / height).floor().clamp(0, count - 1);

  /// Shares a candle's volume over the rows it covers, in proportion to the overlap.
  void spread(VolumeBar bar, void Function(int row, double volume) add) {
    if (bar.volume <= 0) return;
    final range = bar.high - bar.low;
    if (range <= 0) return add(_row(bar.close), bar.volume);
    final last = _row(bar.high);
    for (var i = _row(bar.low); i <= last; i++) {
      final overlap = min(bar.high, low + height * (i + 1)) - max(bar.low, low + height * i);
      if (overlap > 0) add(i, bar.volume * overlap / range);
    }
  }
}

enum SessionPeriod { day, week }

/// New York's offset from UTC in seconds, with the US daylight saving rule.
int newYorkOffset(int time) {
  final year = DateTime.fromMillisecondsSinceEpoch(time * 1000, isUtc: true).year;
  int sunday(int month, int nth, int hourUtc) {
    final first = DateTime.utc(year, month, 1);
    final day = 1 + (DateTime.sunday - first.weekday) % 7 + 7 * (nth - 1);
    return DateTime.utc(year, month, day, hourUtc).millisecondsSinceEpoch ~/ 1000;
  }

  final summer = time >= sunday(3, 2, 7) && time < sunday(11, 1, 6);
  return (summer ? -4 : -5) * 3600;
}

/// When the forex session containing [time] opened. A day starts at 17:00 New York, a week on
/// Sunday 17:00 New York.
int sessionStart(int time, SessionPeriod period) {
  const day = 86400, toMidnight = 7 * 3600;
  // Shifted so that 17:00 New York falls on midnight.
  final local = time + newYorkOffset(time) + toMidnight;
  var start = local - local % day;
  if (period == SessionPeriod.week) {
    // 1 January 1970 was a Thursday; trading weeks start on Monday of the shifted clock.
    start -= ((start ~/ day + 3) % 7) * day;
  }
  final guess = start - toMidnight - newYorkOffset(time);
  // The offset can differ at the start of a week that contains a clock change.
  return start - toMidnight - newYorkOffset(guess);
}

/// Index of the first bar at or after [time].
int firstAtOrAfter(List<VolumeBar> bars, int time) {
  var low = 0, high = bars.length;
  while (low < high) {
    final mid = (low + high) ~/ 2;
    bars[mid].time < time ? low = mid + 1 : high = mid;
  }
  return low;
}

/// The finest timeframe that reaches back to [from] without too many candles; never coarser than the chart.
String sourceTimeframe(Map<String, int> seconds, String chartTf, int from, int now, {int limit = 6000}) {
  final byLength = seconds.keys.toList()..sort((a, b) => seconds[a]!.compareTo(seconds[b]!));
  for (final tf in byLength) {
    if (seconds[tf]! >= seconds[chartTf]!) break;
    // Markets are open about five days in seven.
    if ((now - from) / seconds[tf]! * 5 / 7 <= limit) return tf;
  }
  return chartTf;
}

/// Finer candles where they are available, the chart's own candles before and after them.
List<VolumeBar> mergeBars(List<VolumeBar> chart, List<VolumeBar> fine, int finePeriod) {
  if (fine.isEmpty) return chart;
  final start = fine.first.time, end = fine.last.time + finePeriod;
  return [
    ...chart.where((b) => b.time < start),
    ...fine,
    ...chart.where((b) => b.time >= end),
  ];
}

/// The user's choices, saved on the phone.
class ProfileSettings {
  const ProfileSettings({
    this.visibleRange = false,
    this.sessions = false,
    this.period = SessionPeriod.day,
    this.rows = 50,
    this.valueArea = 70,
    this.width = 30,
    this.onLeft = false,
    this.upDown = true,
    this.levels = true,
    this.nodes = false,
    this.developing = false,
    this.nakedPoc = true,
  });

  static const rowChoices = [24, 50, 80, 120];
  static const areaChoices = [68, 70, 80];
  static const widthChoices = [20, 30, 45, 60];

  final bool visibleRange, sessions;
  final SessionPeriod period;
  final int rows, valueArea, width; // value area and width in percent
  final bool onLeft, upDown, levels, nodes, developing, nakedPoc;

  ProfileSettings copyWith({
    bool? visibleRange,
    bool? sessions,
    SessionPeriod? period,
    int? rows,
    int? valueArea,
    int? width,
    bool? onLeft,
    bool? upDown,
    bool? levels,
    bool? nodes,
    bool? developing,
    bool? nakedPoc,
  }) =>
      ProfileSettings(
        visibleRange: visibleRange ?? this.visibleRange,
        sessions: sessions ?? this.sessions,
        period: period ?? this.period,
        rows: rows ?? this.rows,
        valueArea: valueArea ?? this.valueArea,
        width: width ?? this.width,
        onLeft: onLeft ?? this.onLeft,
        upDown: upDown ?? this.upDown,
        levels: levels ?? this.levels,
        nodes: nodes ?? this.nodes,
        developing: developing ?? this.developing,
        nakedPoc: nakedPoc ?? this.nakedPoc,
      );

  String encode() => jsonEncode({
        'visibleRange': visibleRange,
        'sessions': sessions,
        'period': period.name,
        'rows': rows,
        'valueArea': valueArea,
        'width': width,
        'onLeft': onLeft,
        'upDown': upDown,
        'levels': levels,
        'nodes': nodes,
        'developing': developing,
        'nakedPoc': nakedPoc,
      });

  /// Anything missing or unreadable falls back to the default.
  static ProfileSettings decode(String? raw) {
    const base = ProfileSettings();
    try {
      final v = jsonDecode(raw ?? '{}') as Map<String, dynamic>;
      bool flag(String key, bool other) => v[key] is bool ? v[key] as bool : other;
      int choice(String key, List<int> allowed, int other) => allowed.contains(v[key]) ? v[key] as int : other;
      return ProfileSettings(
        visibleRange: flag('visibleRange', base.visibleRange),
        sessions: flag('sessions', base.sessions),
        period: v['period'] == SessionPeriod.week.name ? SessionPeriod.week : SessionPeriod.day,
        rows: choice('rows', rowChoices, base.rows),
        valueArea: choice('valueArea', areaChoices, base.valueArea),
        width: choice('width', widthChoices, base.width),
        onLeft: flag('onLeft', base.onLeft),
        upDown: flag('upDown', base.upDown),
        levels: flag('levels', base.levels),
        nodes: flag('nodes', base.nodes),
        developing: flag('developing', base.developing),
        nakedPoc: flag('nakedPoc', base.nakedPoc),
      );
    } on FormatException {
      return base;
    } on TypeError {
      return base;
    }
  }
}
