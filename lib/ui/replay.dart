import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';

import '../data/bridge.dart';
import '../data/models.dart';
import 'chart_painter.dart';
import 'common.dart';
import 'draw_tools.dart';
import 'volume_profile_layer.dart';

Future<void> openReplay(BuildContext context, {String symbol = '', String tf = 'H1'}) => Navigator.of(context)
    .push(MaterialPageRoute<void>(builder: (_) => ReplayScreen(symbol: symbol, tf: tf)));

/// Bar replay from the candles saved on the phone. No network is used.
class ReplayScreen extends StatefulWidget {
  const ReplayScreen({super.key, this.symbol = '', this.tf = 'H1'});

  final String symbol, tf;

  @override
  State<ReplayScreen> createState() => _ReplayScreenState();
}

class _ReplayScreenState extends State<ReplayScreen> {
  static const seconds = {'M5': 300, 'M15': 900, 'M30': 1800, 'H1': 3600, 'H4': 14400, 'D1': 86400};
  static const speeds = [0.5, 1.0, 2.0, 5.0, 10.0];

  List<List<dynamic>> saved = []; // [symbol, tf, first, last]
  late String symbol = widget.symbol, tf = widget.tf, stepTf = widget.tf;
  List<Candle> all = [], fine = [], shown = [];
  int now = 0; // replay time: nothing at or after it is revealed
  bool picking = true, loading = true;
  String? error;
  Timer? timer;
  double speed = 1, visible = 80, offset = 0, startVisible = 80;
  int request = 0;

  final view = ChartView();
  final profile = VolumeProfileLayer();
  List<Shape> shapes = [];
  ShapeKind? tool;
  Anchor? firstPoint;
  Offset? cross;

  int side = 0, trades = 0, wins = 0; // practice position: 1 long, -1 short
  double entry = 0, total = 0;

  int get length => seconds[tf]!;
  int get digits => symbol.contains('JPY') || symbol.startsWith('XAU') ? (symbol.startsWith('XAU') ? 2 : 3) : 5;
  List<String> get symbols => {for (final r in saved) r[0] as String}.toList()..sort();
  List<String> get frames => [
        for (final t in seconds.keys)
          if (saved.any((r) => r[0] == symbol && r[1] == t)) t
      ];

  @override
  void initState() {
    super.initState();
    start();
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  Future<void> start() async {
    try {
      saved = (jsonDecode((await Bridge.call<String>('replaySaved'))!) as List).cast<List<dynamic>>();
      if (!mounted) return;
      if (saved.isEmpty) {
        setState(() {
          loading = false;
          error = 'No saved candles. While online, use Settings > cTrader and history download.';
        });
        return;
      }
      await openSymbol(symbols.contains(symbol) ? symbol : symbols.first);
    } catch (e) {
      if (mounted) setState(() => error = errorText(e));
    }
  }

  Future<void> openSymbol(String next) async {
    pause();
    symbol = next;
    if (!frames.contains(tf)) tf = frames.first;
    stepTf = tf;
    now = 0;
    picking = true;
    side = trades = wins = 0;
    total = 0;
    firstPoint = null;
    final raw = await Bridge.call<String>('loadShapes', {'symbol': 'replay-$next'});
    if (!mounted) return;
    shapes = Shape.decode(raw);
    await load();
  }

  Future<List<Candle>> read(String frame, int at) async {
    final raw = await Bridge.call<String>('replayBars', {'symbol': symbol, 'tf': frame, 'at': at});
    return [for (final c in (jsonDecode(raw!) as Json)['candles'] as List) Candle.from(c as List)];
  }

  /// Reloads the candles around the replay time (the newest ones before a start is chosen).
  Future<void> load() async {
    final mine = ++request;
    setState(() => loading = true);
    try {
      final at = now == 0 ? 1 << 50 : now;
      final bars = await read(tf, at);
      final small = stepTf == tf ? <Candle>[] : await read(stepTf, at);
      if (!mounted || mine != request) return;
      all = bars;
      fine = small;
      error = null;
      reveal();
    } catch (e) {
      if (mounted && mine == request) error = errorText(e);
    }
    if (mounted && mine == request) setState(() => loading = false);
  }

  /// Closed candles, plus the forming one built from the smaller step candles.
  void reveal() {
    if (picking) {
      shown = all;
      return;
    }
    shown = [];
    for (final c in all) {
      if (c.time >= now) break;
      if (c.time + length <= now) {
        shown.add(c);
        continue;
      }
      final part = [
        for (final f in fine)
          if (f.time >= c.time && f.time + seconds[stepTf]! <= now) f
      ];
      if (part.isEmpty) break;
      shown.add(Candle(c.time, part.first.open, part.map((f) => f.high).reduce(max), part.map((f) => f.low).reduce(min),
          part.last.close, part.fold(0.0, (sum, f) => sum + f.volume)));
    }
  }

  /// Moves one step; returns false when there is nothing further.
  Future<bool> step(int direction) async {
    if (loading || picking) return true;
    int? target() {
      final source = stepTf == tf ? all : fine;
      final size = seconds[stepTf]!;
      final ends = source.map((c) => c.time + size);
      if (direction > 0) return ends.where((e) => e > now).firstOrNull;
      return ends.where((e) => e < now).lastOrNull;
    }

    var next = target();
    if (next == null) {
      await load();
      if (!mounted) return false;
      next = target();
    }
    if (next == null) return false;
    setState(() {
      now = next!;
      reveal();
    });
    // Stepping back far enough needs older candles.
    if (direction < 0 && shown.length < 50) await load();
    return true;
  }

  void pause() {
    timer?.cancel();
    timer = null;
  }

  void play() {
    pause();
    timer = Timer.periodic(Duration(milliseconds: (1000 / speed).round()), (_) async {
      if (!await step(1) && mounted) setState(pause);
    });
    setState(() {});
  }

  /// Starts the replay at [time].
  Future<void> startAt(int time) async {
    pause();
    now = time;
    picking = false;
    offset = 0;
    side = 0;
    await load();
  }

  Future<void> pickDate() async {
    final row = saved.firstWhere((r) => r[0] == symbol && r[1] == tf);
    DateTime date(Object? s) => DateTime.fromMillisecondsSinceEpoch((s as int) * 1000);
    final chosen = await showDatePicker(
        context: context, firstDate: date(row[2]), lastDate: date(row[3]), initialDate: date(row[3]));
    if (chosen != null && mounted) await startAt(chosen.millisecondsSinceEpoch ~/ 1000);
  }

  Future<void> randomBar() async {
    final row = saved.firstWhere((r) => r[0] == symbol && r[1] == tf);
    final first = row[2] as int, last = row[3] as int;
    await startAt(first + (Random().nextDouble() * (last - first)).toInt());
  }

  void saveShapes() => Bridge.call('saveShapes', {'symbol': 'replay-$symbol', 'json': Shape.encode(shapes)});

  void tap(Offset at) {
    if (shown.isEmpty) return;
    if (picking) {
      final i = (view.first + at.dx / view.step - 0.5).round();
      if (i >= 0 && i < shown.length) startAt(shown[i].time + length);
      return;
    }
    final kind = tool;
    if (kind == null) {
      setState(() => cross = null);
      return;
    }
    final point = view.anchor(at, view.period);
    // Lines and positions take one tap, everything else two.
    if (!(kind.single || kind.position) && firstPoint == null) {
      setState(() => firstPoint = point);
      return;
    }
    final shape = Shape(kind, firstPoint ?? point, point, 0, view.period);
    if (kind.position) shape.defaults(view.period, (view.top - view.bottom) * 0.08);
    setState(() {
      shapes.add(shape);
      tool = null;
      firstPoint = null;
    });
    saveShapes();
  }

  double pips(double price) => (price - entry) * side / pipSize(symbol, digits);

  void trade(int next) {
    if (shown.isEmpty) return;
    final price = shown.last.close;
    setState(() {
      if (side != 0) {
        final result = pips(price);
        total += result;
        trades++;
        if (result > 0) wins++;
      }
      side = next;
      entry = price;
    });
  }

  Widget button(String tip, IconData icon, VoidCallback? onPressed) =>
      IconButton(tooltip: tip, icon: Icon(icon), onPressed: onPressed);

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: symbols.contains(symbol)
              ? DropdownButton<String>(
                  value: symbol,
                  underline: const SizedBox(),
                  items: [for (final s in symbols) DropdownMenuItem(value: s, child: Text(s))],
                  onChanged: (s) => openSymbol(s!),
                )
              : const Text('Replay'),
          actions: [
            button('Select start bar', Icons.content_cut, () {
              pause();
              setState(() {
                picking = true;
                side = 0;
              });
              load();
            }),
            button('Start from date', Icons.event, saved.isEmpty ? null : pickDate),
            button('Random bar', Icons.shuffle, saved.isEmpty ? null : randomBar),
          ],
        ),
        body: SafeArea(
          child: Column(children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                for (final t in frames)
                  ChoiceChip(
                    label: Text(t),
                    selected: t == tf,
                    onSelected: (_) {
                      pause();
                      tf = t;
                      stepTf = t;
                      load();
                    },
                  ),
              ]),
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                for (final k in ShapeKind.values)
                  IconButton(
                    tooltip: k.title,
                    icon: Icon(k.icon),
                    isSelected: tool == k,
                    onPressed: () => setState(() {
                      tool = tool == k ? null : k;
                      firstPoint = null;
                    }),
                  ),
                button('Undo drawing', Icons.undo, () {
                  if (shapes.isEmpty) return;
                  setState(shapes.removeLast);
                  saveShapes();
                }),
              ]),
            ),
            Text(error ?? (picking ? 'Tap the candle to start from.' : when(DateTime.fromMillisecondsSinceEpoch(now * 1000).toIso8601String()))),
            Expanded(
              child: shown.isEmpty
                  ? Center(child: loading ? const CircularProgressIndicator() : const Text('No candles here.'))
                  : LayoutBuilder(
                      builder: (context, box) => GestureDetector(
                        onTapUp: (d) => tap(d.localPosition),
                        onScaleStart: (_) => startVisible = visible,
                        onScaleUpdate: (d) => setState(() {
                          visible = (startVisible / d.horizontalScale.clamp(0.1, 10)).clamp(20.0, 400.0);
                          offset = (offset + d.focalPointDelta.dx * visible / box.maxWidth)
                              .clamp(0.0, max(0, shown.length - 10).toDouble());
                        }),
                        onLongPressStart: (d) => setState(() => cross = d.localPosition),
                        onLongPressMoveUpdate: (d) => setState(() => cross = d.localPosition),
                        child: CustomPaint(
                          size: Size.infinite,
                          painter: ChartPainter(
                            candles: shown,
                            zones: const [],
                            drawings: const {},
                            pair: {'symbol': symbol, 'digits': digits},
                            bid: picking ? null : shown.last.close,
                            visible: visible,
                            offset: offset,
                            fitZones: false,
                            cross: cross,
                            up: tone(context, true),
                            down: tone(context, false),
                            ink: Theme.of(context).colorScheme.onSurface,
                            view: view..period = length,
                            shapes: shapes,
                            profile: profile,
                          ),
                        ),
                      ),
                    ),
            ),
            if (!picking) ...[
              Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                button('Step back', Icons.skip_previous, () => step(-1)),
                button(timer == null ? 'Play' : 'Pause', timer == null ? Icons.play_arrow : Icons.pause,
                    () => timer == null ? play() : setState(pause)),
                button('Step forward', Icons.skip_next, () => step(1)),
                DropdownButton<double>(
                  value: speed,
                  items: [for (final s in speeds) DropdownMenuItem(value: s, child: Text('$s/s'))],
                  onChanged: (s) {
                    setState(() => speed = s!);
                    if (timer != null) play();
                  },
                ),
                DropdownButton<String>(
                  value: stepTf,
                  items: [
                    for (final t in frames)
                      if (seconds[t]! <= length) DropdownMenuItem(value: t, child: Text('by $t'))
                  ],
                  onChanged: (t) {
                    pause();
                    stepTf = t!;
                    load();
                  },
                ),
              ]),
              Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                FilledButton(onPressed: side == 1 ? null : () => trade(1), child: const Text('Buy')),
                FilledButton(onPressed: side == -1 ? null : () => trade(-1), child: const Text('Sell')),
                OutlinedButton(onPressed: side == 0 ? null : () => trade(0), child: const Text('Close')),
              ]),
              Text('Open ${side == 0 || shown.isEmpty ? '—' : pips(shown.last.close).toStringAsFixed(1)} pips · '
                  'Closed ${total.toStringAsFixed(1)} pips · $wins/$trades won'),
            ],
          ]),
        ),
      );
}
