
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/api.dart';
import '../data/bridge.dart';
import '../data/models.dart';
import '../data/trades.dart';
import '../data/volume_profile.dart';
import 'chart_painter.dart';
import 'common.dart';
import 'draw_tools.dart';
import 'replay.dart';
import 'trade_form.dart';
import 'trades.dart';
import 'volume_profile_layer.dart';
import 'volume_profile_sheet.dart';
import 'zone_editor.dart';

/// Opens the chart for one pair. Without a pair it starts on the first one.
Future<void> openChart(BuildContext context,
        {String pairId = '', String symbol = '', String tf = 'H1', bool fitZones = false}) =>
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => ChartScreen(pairId: pairId, symbol: symbol, tf: tf, fitZones: fitZones),
    ));

/// Live candles for a database pair, with its zones and market structure.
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
  Json pair = {}, drawings = {};
  String structureNote = '';
  bool drawing = false;
  DateTime drawnAt = DateTime(0);
  List<Candle> candles = [];
  num? bid;
  late String tf = seconds.containsKey(widget.tf) ? widget.tf : 'H1';
  String? error;
  late bool fitZones = widget.fitZones;
  bool busy = false, fullScreen = false;
  double visible = 80, offset = 0, startVisible = 80;
  Offset? cross;
  DateTime loadedAt = DateTime(0);
  int request = 0;
  Timer? timer;
  StreamSubscription<dynamic>? ticks;
  String watching = '';

  final view = ChartView();
  final profile = VolumeProfileLayer();
  final profileFeed = ProfileFeed();
  List<Shape> shapes = [];
  String shapesFor = '';
  ShapeKind? tool;
  Shape? selected;
  int? handle; // end being dragged; -1 moves the whole shape
  Offset down = Offset.zero, last = Offset.zero;
  bool creating = false; // a new position is being dragged out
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

  Future<void> loadProfileSettings() async {
    final raw = await Bridge.call<String>('loadProfile');
    if (!mounted) return;
    setState(() => profile.settings = ProfileSettings.decode(raw));
  }

  void openProfileSettings() => showProfileSettings(context, profile.settings, (next) {
        setState(() => profile.settings = next);
        Bridge.call('saveProfile', {'json': next.encode()});
        refreshProfile();
      });

  /// Fetches finer candles for the profiles on screen; they appear when the download finishes.
  Future<void> refreshProfile() async {
    if (candles.isEmpty) return;
    final at = ChartPainter.span(candles.length, visible, offset);
    final since = profile.oldestNeeded(candles, at.from, at.to, shapes, seconds[tf]!);
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final source = since == null ? tf : sourceTimeframe(seconds, tf, since, now);
    final changed = await profileFeed.refresh(
      symbol: text(pair['symbol']),
      tf: source == tf ? null : source,
      period: seconds[source]!,
      since: since ?? now,
    );
    if (changed && mounted) setState(() {});
  }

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
    creating = false;
    if (shapesFor.isEmpty) return;
    final kind = tool;
    if (kind != null) {
      final at = view.anchor(down, view.period);
      final shape = Shape(kind, at, at, 0, view.period);
      if (kind.position) shape.stop = at.price;
      creating = kind.position;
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
          if (shape.kind.position) {
            final gap = (view.top - view.bottom) * 0.005;
            if (handle == -1) {
              shape.move(view, d.localFocalPoint - last, view.period);
            } else if (creating) {
              shape.dragNew(now, view.period, gap);
            } else {
              shape.dragPosition(handle!, now, view.period, gap);
            }
            last = d.localFocalPoint;
            return;
          }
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
    final shape = selected;
    // A sideways drag gives no target distance: use the default size instead.
    if (creating && shape != null && shape.a.price == shape.b.price) {
      shape.defaults(view.period, (view.top - view.bottom) * 0.08);
    }
    creating = false;
    if (shape != null && shape.kind == ShapeKind.volumeRange) {
      // Only an edited end takes the length of this timeframe's candles.
      final movedEnd = handle == -1 ||
          (handle == 0 && shape.a.time >= shape.b.time) ||
          (handle == 1 && shape.b.time >= shape.a.time);
      if (movedEnd) shape.span = view.period;
    }
    setState(() {
      handle = null;
      tool = null;
    });
    saveShapes();
    refreshProfile();
  }

  void tap() => setState(() {
        cross = null;
        final kind = tool;
        if (kind != null) {
          // Two-point tools are drawn by dragging; one-point lines also work with a tap.
          if (!(kind.single || kind.position) || shapesFor.isEmpty || candles.isEmpty) return;
          final at = view.anchor(down, view.period);
          selected = Shape(kind, at, at);
          if (kind.position) selected!.defaults(view.period, (view.top - view.bottom) * 0.08);
          shapes.add(selected!);
          tool = null;
          saveShapes();
          return;
        }
        // A volume range covers a wide area, so lines and boxes inside it are picked first.
        final found = shapes.reversed.where((s) => s.hit(view, down) != null).toList();
        final lines = found.where((s) => s.kind != ShapeKind.volumeRange);
        selected = lines.isNotEmpty ? lines.first : (found.isEmpty ? null : found.first);
      });

  Widget toolbar() => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          // First, so it is on screen without scrolling the tools.
          if (selected?.kind.position ?? false)
            Padding(
              padding: const EdgeInsets.only(left: 8),
              child: FilledButton.icon(
                icon: const Icon(Icons.check_circle_outline),
                label: const Text('Take trade'),
                onPressed: () => takeTrade(selected!),
              ),
            ),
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
            if (selected!.kind == ShapeKind.volumeRange)
              IconButton(
                tooltip: 'Volume profile settings',
                icon: const Icon(Icons.tune),
                onPressed: openProfileSettings,
              ),
            if (selected!.kind == ShapeKind.rectangle)
              IconButton(
                tooltip: 'Save as zone',
                icon: const Icon(Icons.add_box_outlined),
                onPressed: () => saveAsZone(selected!),
              ),
            if (!selected!.kind.position)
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

  /// Records the drawn position as a trade that is being taken. No order is placed.
  Future<void> takeTrade(Shape position) async {
    final symbol = text(pair['symbol']);
    final direction = position.side == 1 ? 'long' : 'short';
    final digits = (pair['digits'] as num?)?.toInt() ?? 5;
    double rounded(double v) => double.parse(v.toStringAsFixed(digits));
    final entry = rounded(position.a.price);
    final repeated = (await loadTrades()).any((t) =>
        t['status'] == 'open' && t['symbol'] == symbol && t['direction'] == direction && t['entry'] == entry);
    final prices = await loadPrices();
    final state = await Bridge.map('state');
    if (!mounted) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final saved = await Navigator.of(context).push(MaterialPageRoute<bool>(
      builder: (_) => TradeForm(isNew: true, prices: prices, {
        'id': '$now-${Random().nextInt(1 << 30)}',
        'pairId': text(pair['_id']),
        'symbol': symbol,
        'broker': text(pair['broker']),
        'digits': digits,
        'direction': direction,
        'entry': entry,
        'stop': rounded(position.stop),
        'target': rounded(position.b.price),
        'lots': 0.01,
        'positions': 1,
        'contractSize': contractSizeFor(symbol),
        'takenAt': now ~/ 1000,
        'note': repeated ? 'Second trade at the same entry.' : '',
      }),
    ));
    if (saved != true || !mounted) return;
    Bridge.call('syncTrades').ignore();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(state['monitoring'] == true
          ? 'Trade saved and being watched.'
          : 'Trade saved. Turn monitoring on to get its alerts.'),
      action: SnackBarAction(
        label: 'View',
        onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const TradesScreen())),
      ),
    ));
  }

  Future<void> saveAsZone(Shape box) async {
    final high = max(box.a.price, box.b.price), low = min(box.a.price, box.b.price);
    final saved = await showZoneEditor(
      context,
      pairId: text(pair['_id']),
      level: tf,
      // A box under the price is usually demand, above it supply.
      direction: (bid ?? candles.last.close) >= (high + low) / 2 ? 'demand' : 'supply',
      top: high,
      bottom: low,
      time: min(box.a.time, box.b.time),
    );
    if (!saved || !mounted) return;
    setState(() {
      shapes.remove(box);
      selected = null;
    });
    saveShapes();
    loadedAt = DateTime(0); // the next tick draws the new zone
  }

  @override
  void initState() {
    super.initState();
    loadProfileSettings();
    tick();
    timer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => tick(),
    );
  }

  /// Listens to every price change of the pair on screen.
  void watch() {
    final symbol = text(pair['symbol']);
    if (symbol == watching) return;
    watching = symbol;
    ticks = Bridge.ticks(symbol).listen((event) {
      if (!mounted || symbol != text(pair['symbol'])) return;
      final tick = event as List;
      setState(() => onPrice((tick[0] as num).toDouble(), (tick[1] as num).toInt() ~/ 1000));
    });
  }

  void unwatch() {
    ticks?.cancel();
    ticks = null;
    watching = '';
  }

  /// Moves the forming candle, and opens the next one as soon as its time starts, as MT5 does.
  void onPrice(double price, int at) {
    bid = price;
    if (candles.isEmpty) return;
    final last = candles.last, length = seconds[tf]!;
    final passed = (at - last.time) ~/ length;
    if (passed <= 0) {
      last.update(price);
      return;
    }
    candles.add(Candle(last.time + passed * length, price, price, price, price));
    // A scrolled-back view stays where it is.
    if (offset > 0) offset += 1;
    // Fetch the closed candle and the new structure in about 10 seconds.
    loadedAt = drawnAt = DateTime.now().subtract(const Duration(seconds: 50));
  }

  @override
  void dispose() {
    unwatch();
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
      structureNote = '';
      drawing = false;
      drawnAt = DateTime(0);

      if (nextPair != null) {
        unwatch();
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
      profileFeed.clear();
      error = null;
      loadedAt = DateTime(0);
      request++;
      busy = false;
    });

    tick();
  }

  /// Every 2 seconds: keeps the feed connected, and reloads history every 60 or when a candle is due.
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
      watch();

      final age = DateTime.now().difference(loadedAt).inSeconds;
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;

      final due = candles.isNotEmpty &&
          now >= candles.last.time + seconds[tf]!;

      if (age >= 60 || (due && age >= 10)) {
        loadedAt = DateTime.now();
        await load(mine);
      }

      if (mine != request || !mounted) return;

      // Not awaited: live prices keep moving while history downloads.
      refreshProfile();
      if (!drawing && DateTime.now().difference(drawnAt).inSeconds >= (due ? 10 : 60)) {
        loadStructure(mine);
      }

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

      // Ticks arrive through watch(); this only fills the first price and clears a lost one.
      if (rawBid is! num) {
        bid = null;
      } else {
        bid ??= rawBid;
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

  /// Market structure worked out on the phone from the pair's saved points A and B.
  Future<void> loadStructure(int mine) async {
    drawing = true;
    drawnAt = DateTime.now();
    if (drawings.isEmpty) setState(() => structureNote = 'Preparing market structure…');
    try {
      final raw = await Bridge.call<String>('structure', {
        'symbol': text(pair['symbol']),
        'tf': tf,
        'broker': text(pair['broker']),
        'digits': pair['digits'],
      });
      if (mine != request || !mounted) return;
      final result = jsonDecode(raw!) as Json;
      setState(() {
        drawings = result;
        structureNote = text(result['note']);
      });
    } catch (e) {
      if (mine == request && mounted) setState(() => structureNote = errorText(e));
    } finally {
      if (mine == request) drawing = false;
    }
  }

  Future<void> load(int mine) async {
    final id = text(pair['_id']);

    // Zones first, so they still load if the price server is down.
    // If our server is down, the last zones stay.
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
    } catch (_) {}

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

    // Keeps older candles already scrolled in.
    candles = [...candles.where((c) => next.isNotEmpty && c.time < next.first.time), ...next];

    // The download is slightly older than the latest tick.
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    if (bid != null && candles.isNotEmpty && now < candles.last.time + seconds[tf]!) {
      candles.last.update(bid!.toDouble());
    }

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
                profile: profile..feed = profileFeed,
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
                      tooltip: 'Bar replay',
                      icon: const Icon(Icons.history),
                      onPressed: () => openReplay(context, symbol: text(pair['symbol']), tf: tf),
                    ),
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
                        IconButton(
                          tooltip: 'Volume profile',
                          icon: const Icon(Icons.bar_chart),
                          isSelected: profile.settings.visibleRange || profile.settings.sessions,
                          onPressed: openProfileSettings,
                        ),
                        const Spacer(),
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
                    if (structureNote.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Text(structureNote),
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
