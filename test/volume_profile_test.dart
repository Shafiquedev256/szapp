import 'package:flutter_test/flutter_test.dart';
import 'package:sz_alarm/data/volume_profile.dart';

/// A candle from [low] to [high]; rising unless [falling].
VolumeBar bar(double low, double high, double volume, {int time = 0, bool falling = false}) =>
    VolumeBar(time, falling ? high : low, high, low, falling ? low : high, volume);

int utc(int month, int day, int hour) => DateTime.utc(2026, month, day, hour).millisecondsSinceEpoch ~/ 1000;

void main() {
  test('volume is shared over the rows a candle covers and none is lost', () {
    final p = VolumeProfile.build([bar(0, 10, 100), bar(2, 4, 50, falling: true)], rowCount: 10)!;
    expect(p.total, closeTo(150, 1e-9));
    expect(p.rows[0].total, closeTo(10, 1e-9));
    expect(p.rows[2].up, closeTo(10, 1e-9));
    expect(p.rows[2].down, closeTo(25, 1e-9));
    expect(p.peak, closeTo(35, 1e-9));
  });

  test('POC is the heaviest row, the middle one when rows are equal', () {
    final p = VolumeProfile.build([bar(0, 10, 100), bar(7.2, 7.8, 40)], rowCount: 10)!;
    expect(p.poc, 7);
    expect(p.pocPrice, closeTo(7.5, 1e-9));
    expect(VolumeProfile.build([bar(0, 9, 90)], rowCount: 9)!.poc, 4);
  });

  test('value area grows from the POC towards the heavier side until the share is held', () {
    // Row volumes, lowest first: 5 5 10 20 30 15 10 5.
    const volumes = [5.0, 5.0, 10.0, 20.0, 30.0, 15.0, 10.0, 5.0];
    final bars = [for (var i = 0; i < volumes.length; i++) bar(i + 0.0, i + 1.0, volumes[i])];
    final p = VolumeProfile.build(bars, rowCount: 8, valueArea: 0.7)!;
    expect(p.poc, 4);
    // 30, then the pair below (30) beats the pair above (25), then the pair above: 85 of 100.
    expect((p.valueLow, p.valueHigh), (2, 6));
    expect(p.val, closeTo(2, 1e-9));
    expect(p.vah, closeTo(7, 1e-9));
  });

  test('high volume nodes are peaks and a low volume node is the valley between them', () {
    const volumes = [2.0, 8.0, 20.0, 40.0, 20.0, 6.0, 1.0, 6.0, 22.0, 45.0, 22.0, 8.0, 2.0];
    final bars = [for (var i = 0; i < volumes.length; i++) bar(i + 0.0, i + 1.0, volumes[i])];
    final p = VolumeProfile.build(bars, rowCount: volumes.length)!;
    expect(p.highNodes, [3, 9]);
    expect(p.lowNodes, [6]);
  });

  test('developing POC follows the volume as it arrives', () {
    final path = VolumeProfile.developingPoc([bar(0, 1, 0), bar(0, 1, 10), bar(9, 10, 5), bar(9, 10, 20)],
        rowCount: 10);
    expect(path.first.isNaN, isTrue);
    expect(path.sublist(1), [0.5, 0.5, 9.5]);
  });

  test('empty, volumeless and flat input', () {
    expect(VolumeProfile.build(const []), isNull);
    expect(VolumeProfile.build([bar(1, 2, 0)]), isNull);
    final flat = VolumeProfile.build([bar(1.5, 1.5, 7)])!;
    expect(flat.total, 7);
    expect(flat.pocPrice, closeTo(1.5, 1e-9));
  });

  test('forex days start at 17:00 New York, winter and summer', () {
    expect(sessionStart(utc(12, 29, 21), SessionPeriod.day), utc(12, 28, 22));
    expect(sessionStart(utc(12, 29, 22), SessionPeriod.day), utc(12, 29, 22));
    expect(sessionStart(utc(7, 14, 20), SessionPeriod.day), utc(7, 13, 21));
    expect(sessionStart(utc(7, 14, 21), SessionPeriod.day), utc(7, 14, 21));
  });

  test('forex weeks start on Sunday, also across a clock change', () {
    expect(sessionStart(utc(12, 30, 10), SessionPeriod.week), utc(12, 27, 22));
    expect(sessionStart(utc(12, 27, 22), SessionPeriod.week), utc(12, 27, 22));
    // US clocks move forward on 8 March 2026 and back on 1 November 2026.
    expect(sessionStart(utc(3, 11, 12), SessionPeriod.week), utc(3, 8, 21));
    expect(sessionStart(utc(11, 4, 12), SessionPeriod.week), utc(11, 1, 22));
  });

  test('the source timeframe is finer than the chart only while it stays small enough', () {
    const seconds = {'D1': 86400, 'H4': 14400, 'H1': 3600, 'M30': 1800, 'M15': 900, 'M5': 300};
    final now = utc(12, 30, 0);
    expect(sourceTimeframe(seconds, 'H1', now - 5 * 86400, now), 'M5');
    expect(sourceTimeframe(seconds, 'D1', now - 80 * 86400, now), 'M15');
    expect(sourceTimeframe(seconds, 'D1', now - 3 * 365 * 86400, now), 'H4');
    expect(sourceTimeframe(seconds, 'M5', now - 86400, now), 'M5');
  });

  test('finer candles replace only the stretch they cover', () {
    final chart = [bar(1, 2, 10, time: 0), bar(1, 2, 10, time: 100), bar(1, 2, 10, time: 200)];
    final fine = [bar(1, 2, 5, time: 100), bar(1, 2, 5, time: 150)];
    expect([for (final b in mergeBars(chart, fine, 50)) b.time], [0, 100, 150, 200]);
  });

  test('settings survive saving, and bad values fall back', () {
    const chosen = ProfileSettings(sessions: true, period: SessionPeriod.week, rows: 80, valueArea: 68);
    final back = ProfileSettings.decode(chosen.encode());
    expect(back.encode(), chosen.encode());
    expect(ProfileSettings.decode('not json').rows, 50);
    expect(ProfileSettings.decode('{"rows": 100000, "width": "x"}').rows, 50);
    expect(ProfileSettings.decode(null).visibleRange, isFalse);
  });
}
