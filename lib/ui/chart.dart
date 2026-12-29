
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/api.dart';
import '../data/bridge.dart';
import '../data/models.dart';
import 'chart_painter.dart';
import 'common.dart';
import 'draw_tools.dart';

/// Opens the chart for one pair. Without a pair it starts on the first one.
Future<void> openChart(BuildContext context,
        {String pairId = '', String symbol = '', String tf = 'H1', bool fitZones = false}) =>
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => ChartScreen(pairId: pairId, symbol: symbol, tf: tf, fitZones: fitZones),
    ));

/// Live candles for a database pair, with everything the EA has drawn on it.
class ChartScreen extends StatefulWidget {
  const ChartScreen({super.key, this.pairId = '', this.symbol = '', this.tf = 'H1', this.fitZones = false});

  final String pairId, symbol, tf;
  final bool fitZones;

  @override
  State<ChartScreen> createState() => _ChartScreenState();
}

class _ChartScreenState extends State<ChartScreen> {
  static const seconds = {
    'D1': 86400,
    'H4': 14400,
    'H1': 3600,
    'M30': 1800,
    'M15': 900,
    'M5': 300,
  };

  List<Json> pairs = [], zones = [];
  Json pair = {}, drawings = {}, eaDrawings = {};
  List<Candle> candles = [];
  num? bid;
  late String tf = seconds.containsKey(widget.tf) ? widget.tf : 'H1';
  String? error;
  late bool fitZones = widget.fitZones;
  bool busy = false, fullScreen = false, localMarks = false;
  double visible = 80, offset = 0, startVisible = 80;
  Offset? cross;
  DateTime loadedAt = DateTime(0);
  int request = 0;
  Timer? timer;

  final view = ChartView();
  List<Shape> shapes = [];
  String shapesFor = '';
  ShapeKind? tool;
  Shape? selected;
  int? handle; // end being dragged; -1 moves the whole shape
  Offset down = Offset.zero, last = Offset.zero;
  bool loadingOlder = false, noOlder = false;

  Future<void> loadShapes() async {
    final symbol = text(pair['symbol']);
    if (symbol == shapesFor) return;
    final raw = await Bridge.call<String>('loadShapes', {'symbol': symbol});
    if (!mounted || symbol != text(pair['symbol'])) return;
    shapesFor = symbol;
    shapes = Shape.decode(raw);
    selected = null;
  }

  void saveShapes() => Bridge.call('saveShapes', {'symbol': shapesFor, 'json': Shape.encode(shapes)});

  /// Reads saved history when the user scrolls near the oldest loaded candle.
  Future<void> loadOlder() async {
    if (loadingOlder || noOlder || candles.isEmpty || candles.length - offset - visible > 50) return;
    loadingOlder = true;
    final mine = request;
    try {
      final raw = await Bridge.call<String>(
          'olderCandles', {'symbol': text(pair['symbol']), 'tf': tf, 'before': candles.first.time});
      if (!mounted || mine != request) return;
      final older = [for (final c in (jsonDecode(raw!) as Json)['candles'] as List) Candle.from(c as List)];
      noOlder = older.isEmpty;
      setState(() => candles = [...older, ...candles]);
    } finally {
      loadingOlder = false;
    }
  }

  void gestureStart() {
    startVisible = visible;
    last = down;
    handle = null;
    if (shapesFor.isEmpty) return;
    final kind = tool;
    if (kind != null) {
      final at = view.anchor(down, view.period);
      final shape = Shape(kind, at, at);
      shapes.add(shape);
      selected = shape;
      handle = 1;
    } else if (selected != null) {
      handle = selected!.hit(view, down);
    }
  }

  void gestureUpdate(ScaleUpdateDetails d, double width) => setState(() {
        final shape = selected;
        if (handle != null && shape != null) {
          final now = view.anchor(d.localFocalPoint, view.period);
          if (handle == 0) shape.a = now;
          if (handle == 1) shape.b = now;
          if (handle == -1) {
            shape.a = view.anchor(view.offsetOf(shape.a) + d.localFocalPoint - last, view.period);
            shape.b = view.anchor(view.offsetOf(shape.b) + d.localFocalPoint - last, view.period);
          }
          last = d.localFocalPoint;
        } else if (tool == null) {
          visible = (startVisible / d.horizontalScale.clamp(0.1, 10)).clamp(20.0, 400.0);
          offset = clampOffset(offset + d.focalPointDelta.dx * visible / width);
          loadOlder();
        }
      });

  void gestureEnd() {
    if (handle == null) return;
    setState(() {
      handle = null;
      tool = null;
    });
    saveShapes();
  }

  void tap() => setState(() {
        cross = null;
        final kind = tool;
        if (kind != null) {
          // Two-point tools are drawn by dragging; one-point lines also work with a tap.
          if (!kind.single || shapesFor.isEmpty) return;
          final at = view.anchor(down, view.period);
          selected = Shape(kind, at, at);
          shapes.add(selected!);
          tool = null;
          saveShapes();
          return;
        }
        final found = shapes.reversed.where((s) => s.hit(view, down) != null);
        selected = found.isEmpty ? null : found.first;
      });

  Widget toolbar() => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          for (final k in ShapeKind.values)
            IconButton(
              tooltip: k.title,
              icon: Icon(k.icon),
              isSelected: tool == k,
              onPressed: () => setState(() {
                tool = tool == k ? null : k;
                selected = null;
                cross = null;
              }),
            ),
          if (selected != null) ...[
            IconButton(
              tooltip: 'Change colour',
              icon: Icon(Icons.palette, color: selected!.paintColor),
              onPressed: () {
                setState(() => selected!.color = (selected!.color + 1) % Shape.colors.length);
                saveShapes();
              },
            ),
            IconButton(
              tooltip: 'Delete drawing',
              icon: const Icon(Icons.delete_outline),
              onPressed: () {
                setState(() {
                  shapes.remove(selected);
                  selected = null;
                });
                saveShapes();
              },
            ),
          ],
        ]),
      );

  @override
  void initState() {
    super.initState();
    tick();
    timer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => tick(),
    );
  }

  @override
  void dispose() {
    timer?.cancel();
    if (fullScreen) SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  void setFullScreen(bool on) {
    SystemChrome.setEnabledSystemUIMode(on ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);
    setState(() => fullScreen = on);
    if (on) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Double-tap or press Back to leave full screen.'),
        duration: Duration(seconds: 2),
      ));
    }
  }

  double clampOffset(double value) => value.clamp(0.0, candles.length > 10 ? candles.length - 10.0 : 0.0);

  /// Below 1 zooms in (fewer candles), above 1 zooms out.
  void zoom(double factor) => setState(() {
        visible = (visible * factor).clamp(20.0, 400.0);
        cross = null;
      });

  void resetZoom() => setState(() {
        visible = 80;
        offset = 0;
        cross = null;
      });

  void select({Json? nextPair, String? nextTf}) {
    setState(() {
      pair = nextPair ?? pair;
      tf = nextTf ?? tf;
      candles = [];
      drawings = {};
      eaDrawings = {};
      localMarks = false;

      if (nextPair != null) {
        zones = [];
        bid = null;
      }

      offset = 0;
      cross = null;
      selected = null;
      tool = null;
      noOlder = false;
      if (nextPair != null) {
        shapes = [];
        shapesFor = '';
      }
      error = null;
      loadedAt = DateTime(0);
      request++;
      busy = false;
    });

    tick();
  }

  /// Live price every 2 seconds; history and drawings every 60 or when a new candle is due.
  Future<void> tick() async {
    if (busy || !mounted) return;

    busy = true;
    final mine = request;

    try {
      if (pairs.isEmpty) {
        pairs = await Api.pairs();

        if (mine != request || !mounted) return;

        if (pairs.isEmpty) {
          throw 'No pairs in the database.';
        }

        if (widget.pairId.isEmpty && widget.symbol.isEmpty) {
          pair = pairs.first;
        } else {
          final wanted = pairs.where((p) => text(p['_id']) == widget.pairId).followedBy(
                pairs.where((p) => text(p['symbol']) == widget.symbol),
              );
          if (wanted.isEmpty) {
            pairs = [];
            throw '${widget.symbol} is not in the database.';
          }
          pair = wanted.first;
        }
      }

      await loadShapes();
      if (mine != request || !mounted) return;

      final age = DateTime.now().difference(loadedAt).inSeconds;
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;

      final due = candles.isNotEmpty &&
          now >= candles.last.time + seconds[tf]!;

      if (age >= 60 || (due && age >= 10)) {
        loadedAt = DateTime.now();
        await load(mine);
      }

      if (mine != request || !mounted) return;

      final state = await Bridge.map('priceState');

      if (mine != request || !mounted) return;

      final feed = jsonDecode(
        state['feed'] as String? ?? '{}',
      ) as Json;

      final prices =
          (feed['prices'] as Map?)?.cast<String, dynamic>() ?? {};

      final quote = prices[
        quoteKey(prices.keys, text(pair['symbol']))
      ] as Map?;

      final rawBid = feed['connected'] == true && quote != null
          ? quote['bid']
          : null;

      bid = rawBid is num ? rawBid : null;

      // A due candle is left alone until the server sends the new one.
      if (bid != null && !due && candles.isNotEmpty) {
        candles.last.update(bid!.toDouble());
      }
    } catch (e) {
      if (mine == request && mounted) {
        error = errorText(e);
      }
    } finally {
      if (mounted && mine == request) {
        busy = false;
        setState(() {});
      }
    }
  }

  /// The same 3 minute rule the service uses for "EA offline".
  bool get eaOffline {
    final seen = DateTime.tryParse(text(pair['eaLastSeen']));
    return seen == null || DateTime.now().toUtc().difference(seen.toUtc()).inMinutes >= 3;
  }

  Future<void> load(int mine) async {
    final id = text(pair['_id']);
    var serverDown = false;

    // Drawings first, so they still load if the price server is down.
    // If our server is down, the last zones and drawings stay.
    try {
      final fresh = await Api.pairs();

      if (mine != request || !mounted) return;

      final same = fresh.where((p) => text(p['_id']) == id);
      if (same.isNotEmpty) {
        pairs = fresh;
        pair = same.first;
      }

      final drawn = await Api.zones({'pair': id});

      if (mine != request || !mounted) return;

      zones = drawn;

      final marks = await Api.drawings(id, tf);

      if (mine != request || !mounted) return;

      eaDrawings = marks;
    } catch (_) {
      serverDown = true;
    }

    if (mine != request || !mounted) return;

    final raw = await Bridge.call<String>(
      'candles',
      {
        'symbol': text(pair['symbol']),
        'tf': tf,
      },
    );

    if (mine != request || !mounted) return;

    final next = [
      for (final c in (jsonDecode(raw!) as Json)['candles'] as List)
        Candle.from(c as List),
    ];

    var marks = eaDrawings;
    final local = serverDown || eaOffline;

    // Worked out on the phone and never uploaded; the EA's own drawings take over when it is back.
    if (local) {
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final merged = await Bridge.call<String>('continueDrawing', {
        'candles': jsonEncode([
          for (final c in next)
            if (c.time + seconds[tf]! <= now) [c.time, c.open, c.high, c.low, c.close],
        ]),
        'drawings': jsonEncode(eaDrawings),
      });

      if (mine != request || !mounted) return;

      if (merged != null) marks = jsonDecode(merged) as Json;
    }

    // Keeps older candles already scrolled in. Markings above use only the latest window.
    candles = [...candles.where((c) => next.isNotEmpty && c.time < next.first.time), ...next];
    drawings = marks;
    localMarks = local;

    error = candles.isEmpty ? 'No candles for this pair.' : null;
  }

  Widget chart(BuildContext context) => candles.isEmpty
      ? Center(
          child: error == null ? const CircularProgressIndicator() : null,
        )
      : LayoutBuilder(
          builder: (context, box) => Listener(
            onPointerDown: (e) => down = e.localPosition,
            child: GestureDetector(
            onScaleStart: (_) => gestureStart(),
            onScaleUpdate: (d) => gestureUpdate(d, box.maxWidth),
            onScaleEnd: (_) => gestureEnd(),
            onLongPressStart: (d) => setState(() => cross = d.localPosition),
            onLongPressMoveUpdate: (d) => setState(() => cross = d.localPosition),
            onTap: tap,
            onDoubleTap: fullScreen ? () => setFullScreen(false) : null,
            child: CustomPaint(
              size: Size.infinite,
              painter: ChartPainter(
                candles: candles,
                zones: zones,
                drawings: drawings,
                pair: pair,
                bid: bid,
                visible: visible,
                offset: offset,
                fitZones: fitZones,
                cross: cross,
                up: tone(context, true),
                down: tone(context, false),
                ink: Theme.of(context).colorScheme.onSurface,
                view: view..period = seconds[tf]!,
                shapes: shapes,
                selected: selected,
              ),
            ),
          ),
          ),
        );

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !fullScreen,
        onPopInvokedWithResult: (didPop, result) {
          if (!didPop) setFullScreen(false);
        },
        child: Scaffold(
          appBar: fullScreen
              ? null
              : AppBar(
                  title: pairs.isEmpty
                      ? const Text('Chart')
                      : DropdownButton<String>(
                          value: text(pair['_id']),
                          underline: const SizedBox(),
                          items: [
                            for (final p in pairs)
                              DropdownMenuItem(
                                value: text(p['_id']),
                                child: Text(text(p['symbol'])),
                              ),
                          ],
                          onChanged: (id) => select(
                            nextPair: pairs.firstWhere((p) => text(p['_id']) == id),
                          ),
                        ),
                  actions: [
                    IconButton(
                      tooltip: fitZones ? 'Fit candles' : 'Fit all zones',
                      icon: Icon(fitZones ? Icons.unfold_less : Icons.unfold_more),
                      onPressed: () => setState(() => fitZones = !fitZones),
                    ),
                  ],
                ),
          body: fullScreen
              ? SafeArea(child: chart(context))
              : Column(
                  children: [
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: SegmentedButton<String>(
                        segments: [
                          for (final t in timeframes.reversed) ButtonSegment(value: t, label: Text(t)),
                        ],
                        selected: {tf},
                        onSelectionChanged: (v) => select(nextTf: v.first),
                      ),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        IconButton(tooltip: 'Zoom out', icon: const Icon(Icons.zoom_out), onPressed: () => zoom(1.4)),
                        IconButton(tooltip: 'Zoom in', icon: const Icon(Icons.zoom_in), onPressed: () => zoom(1 / 1.4)),
                        IconButton(tooltip: 'Reset zoom', icon: const Icon(Icons.restart_alt), onPressed: resetZoom),
                        IconButton(
                          tooltip: 'Full screen',
                          icon: const Icon(Icons.fullscreen),
                          onPressed: () => setFullScreen(true),
                        ),
                      ],
                    ),
                    toolbar(),
                    if (localMarks)
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 8),
                        child: Text('EA offline: newer markings are calculated on this phone.'),
                      ),
                    if (error != null)
                      Padding(
                        padding: const EdgeInsets.all(8),
                        child: Text(error!),
                      ),
                    Expanded(child: chart(context)),
                  ],
                ),
        ),
      );
}
