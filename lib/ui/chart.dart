
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../data/api.dart';
import '../data/bridge.dart';
import '../data/models.dart';
import 'chart_painter.dart';
import 'common.dart';

/// Live candles for a database pair, with everything the EA has drawn on it.
class ChartScreen extends StatefulWidget {
  const ChartScreen({super.key});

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
  List<Candle> candles = [];
  num? bid;
  String tf = 'H1';
  String? error;
  bool fitZones = false, busy = false;
  double visible = 80, offset = 0, startVisible = 80;
  Offset? cross;
  DateTime loadedAt = DateTime(0);
  int request = 0;
  Timer? timer;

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
    super.dispose();
  }

  void select({Json? nextPair, String? nextTf}) {
    setState(() {
      pair = nextPair ?? pair;
      tf = nextTf ?? tf;
      candles = [];
      drawings = {};

      if (nextPair != null) {
        zones = [];
        bid = null;
      }

      offset = 0;
      cross = null;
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

        pair = pairs.first;
      }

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

  Future<void> load(int mine) async {
    final id = text(pair['_id']);

    // Drawings first, so they still load if the price server is down.
    final drawn = await Api.zones({'pair': id});

    if (mine != request || !mounted) return;

    final marks = await Api.drawings(id, tf);

    if (mine != request || !mounted) return;

    final raw = await Bridge.call<String>(
      'candles',
      {
        'symbol': text(pair['symbol']),
        'tf': tf,
      },
    );

    if (mine != request || !mounted) return;

    candles = [
      for (final c in (jsonDecode(raw!) as Json)['candles'] as List)
        Candle.from(c as List),
    ];

    zones = drawn;
    drawings = marks;

    error = candles.isEmpty ? 'No candles for this pair.' : null;
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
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
                    nextPair: pairs.firstWhere(
                      (p) => text(p['_id']) == id,
                    ),
                  ),
                ),
          actions: [
            IconButton(
              tooltip: fitZones ? 'Fit candles' : 'Fit all zones',
              icon: Icon(
                fitZones ? Icons.unfold_less : Icons.unfold_more,
              ),
              onPressed: () => setState(
                () => fitZones = !fitZones,
              ),
            ),
          ],
        ),
        body: Column(
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SegmentedButton<String>(
                segments: [
                  for (final t in timeframes.reversed)
                    ButtonSegment(
                      value: t,
                      label: Text(t),
                    ),
                ],
                selected: {tf},
                onSelectionChanged: (v) => select(
                  nextTf: v.first,
                ),
              ),
            ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.all(8),
                child: Text(error!),
              ),
            Expanded(
              child: candles.isEmpty
                  ? Center(
                      child: error == null
                          ? const CircularProgressIndicator()
                          : null,
                    )
                  : LayoutBuilder(
                      builder: (context, box) => GestureDetector(
                        onScaleStart: (_) => startVisible = visible,
                        onScaleUpdate: (d) => setState(() {
                          visible = (startVisible /
                                  d.horizontalScale.clamp(0.1, 10))
                              .clamp(20.0, 400.0);

                          offset = (offset +
                                  d.focalPointDelta.dx *
                                      visible /
                                      box.maxWidth)
                              .clamp(
                            0.0,
                            candles.length > 10
                                ? candles.length - 10.0
                                : 0.0,
                          );
                        }),
                        onLongPressStart: (d) => setState(
                          () => cross = d.localPosition,
                        ),
                        onLongPressMoveUpdate: (d) => setState(
                          () => cross = d.localPosition,
                        ),
                        onTap: () => setState(
                          () => cross = null,
                        ),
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
                            ink: Theme.of(context)
                                .colorScheme
                                .onSurface,
                          ),
                        ),
                      ),
                    ),
            ),
          ],
        ),
      );
}
