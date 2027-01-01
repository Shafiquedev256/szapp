import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../data/bridge.dart';
import '../data/models.dart';
import '../data/trades.dart';
import 'chart.dart';
import 'common.dart';
import 'trade_form.dart';

Future<List<Json>> loadTrades() async =>
    jsonList(jsonDecode(await Bridge.call<String>('trades') ?? '[]'));

/// The live bid and ask by feed symbol; empty while cTrader is not connected.
Future<Map<String, dynamic>> loadPrices() async {
  final state = await Bridge.map('priceState');
  final feed = jsonDecode(state['feed'] as String? ?? '{}') as Json;
  if (feed['connected'] != true) return {};
  return (feed['prices'] as Map?)?.cast<String, dynamic>() ?? {};
}

/// [side] is 'bid' or 'ask'.
double? quote(Map<String, dynamic> prices, String symbol, [String side = 'bid']) {
  final v = (prices[quoteKey(prices.keys, symbol)] as Map?)?[side];
  return v is num ? v.toDouble() : null;
}

String dollars(double? v) => v == null ? '—' : '${v < 0 ? '-' : ''}\$${v.abs().toStringAsFixed(2)}';

class TradesScreen extends StatefulWidget {
  const TradesScreen({super.key});

  @override
  State<TradesScreen> createState() => _TradesScreenState();
}

class _TradesScreenState extends State<TradesScreen> {
  List<Json> trades = [];
  Map<String, dynamic> prices = {};
  bool monitoring = true, busy = false;
  String syncError = '';
  Timer? timer;

  @override
  void initState() {
    super.initState();
    refresh();
    sync();
    timer = Timer.periodic(const Duration(seconds: 2), (_) => refresh());
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  Future<void> refresh() async {
    if (busy) return;
    busy = true;
    try {
      final next = await loadTrades();
      final state = await Bridge.map('state');
      // Prices are only asked for while there is something to track.
      final live = next.any((t) => t['status'] == 'open') && state['monitoring'] == true
          ? await loadPrices()
          : <String, dynamic>{};
      if (mounted) {
        setState(() {
          trades = next;
          prices = live;
          monitoring = state['monitoring'] == true;
        });
      }
    } finally {
      busy = false;
    }
  }

  Future<void> sync() async {
    try {
      await Bridge.call('syncTrades');
      syncError = '';
    } catch (e) {
      syncError = errorText(e);
    }
    if (mounted) await refresh();
  }

  Future<void> edit(Json trade, {bool closing = false}) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => TradeForm(trade, closing: closing, prices: prices),
    ));
    await sync();
  }

  Future<void> save(Json trade) async {
    await Bridge.call('saveTrade', {'json': jsonEncode(trade)});
    await sync();
  }

  Widget list(List<Json> items, Widget Function(Json) card, String empty) => RefreshIndicator(
        onRefresh: sync,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(12),
          children: [
            if (!monitoring)
              const Card(child: ListTile(title: Text('Monitoring is off: no live prices, alerts or sync.'))),
            if (syncError.isNotEmpty) Text('Not synced: $syncError'),
            if (items.isEmpty) Padding(padding: const EdgeInsets.all(32), child: Text(empty, textAlign: TextAlign.center)),
            for (final t in items) card(t),
          ],
        ),
      );

  Widget openCard(Json t) {
    final symbol = text(t['symbol']), digits = t['digits'], short = t['direction'] == 'short';
    // A buy closes at the bid, a sell at the ask.
    final now = quote(prices, symbol, short ? 'ask' : 'bid');
    final gain = now == null ? null : money(t, now, (s) => quote(prices, s));
    final done = now == null ? 0.0 : progress(t, now);
    final hit = text(t['hit']);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(short ? Icons.south_east : Icons.north_east, color: tone(context, !short)),
            const SizedBox(width: 8),
            Expanded(
              child: Text('$symbol  ${short ? 'Sell' : 'Buy'}  ${t['positions']} × ${t['lots']} lot',
                  style: Theme.of(context).textTheme.titleMedium),
            ),
            Text(dollars(gain), style: TextStyle(color: tone(context, (gain ?? 0) >= 0), fontWeight: FontWeight.bold)),
          ]),
          Text('Entry ${price(t['entry'], digits)} · SL ${price(t['stop'], digits)} · TP ${price(t['target'], digits)}'),
          Text('Risked ${dollars((t['risk'] as num?)?.toDouble())} · Now ${price(now, digits)} · ${when(_iso(t['takenAt']))}'),
          const SizedBox(height: 8),
          LinearProgressIndicator(value: done.clamp(0.0, 1.0)),
          Text(now == null ? 'No live price' : '${(done * 100).toStringAsFixed(0)}% of the way to TP'),
          if (t['mssAt'] != null)
            Text('M15 ${short ? 'bullish' : 'bearish'} MSS against this trade, ${when(_iso(t['mssAt']))}',
                style: TextStyle(color: tone(context, false), fontWeight: FontWeight.bold)),
          if (hit.isNotEmpty) ...[
            Text(
              hit == 'both'
                  ? 'One candle reached both TP and SL. Check MT5.'
                  : '${hit.toUpperCase()} reached. Check MT5, then confirm.',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            Wrap(spacing: 8, children: [
              FilledButton(onPressed: () => edit(t, closing: true), child: const Text('Confirm close')),
              OutlinedButton(
                onPressed: () async {
                  await Bridge.call('ignoreHit', {'id': t['id']});
                  await refresh();
                },
                child: const Text('Still open'),
              ),
            ]),
          ],
          Wrap(spacing: 8, children: [
            TextButton(
              onPressed: t['stop'] == t['entry'] ? null : () => save({...t, 'stop': t['entry']}),
              child: const Text('SL to breakeven'),
            ),
            TextButton(onPressed: () => edit(t), child: const Text('Edit')),
            TextButton(onPressed: () => edit(t, closing: true), child: const Text('Close')),
            TextButton(
              onPressed: () => openChart(context, pairId: text(t['pairId']), symbol: symbol, tf: 'M15'),
              child: const Text('Chart'),
            ),
          ]),
          if (t['dirty'] == true) const Text('Waiting to sync'),
        ]),
      ),
    );
  }

  Widget closedCard(Json t) {
    final profit = (t['profit'] as num?)?.toDouble() ?? 0;
    return Card(
      child: ListTile(
        onTap: () => edit(t),
        title: Text('${text(t['symbol'])}  ${t['direction'] == 'short' ? 'Sell' : 'Buy'}  ${text(t['result'])}'),
        subtitle: Text('${when(_iso(t['closedAt']))} · ${t['positions']} × ${t['lots']} lot'
            '${t['dirty'] == true ? ' · waiting to sync' : ''}'),
        trailing: Text(dollars(profit), style: TextStyle(color: tone(context, profit >= 0))),
      ),
    );
  }

  List<Widget> stats() {
    final (all, pairs) = statistics(trades);
    Widget row(String label, String value) => ListTile(dense: true, title: Text(label), trailing: Text(value));
    Widget heading(String words) => Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Text(words, style: Theme.of(context).textTheme.titleMedium),
        );
    List<Widget> ranked(Iterable<Totals> list) => [
          for (final p in list)
            ListTile(
              title: Text(p.symbol),
              subtitle: Text('${p.wins} won, ${p.losses} lost · win rate ${p.winRate.toStringAsFixed(0)}%'),
              trailing: Text(dollars(p.profit), style: TextStyle(color: tone(context, p.profit >= 0))),
            ),
          if (list.isEmpty) const ListTile(dense: true, title: Text('None yet.')),
        ];
    return [
      row('Closed trades', '${all.closed}'),
      row('Win rate', '${all.winRate.toStringAsFixed(1)}%  (${all.wins})'),
      row('Loss rate', '${all.lossRate.toStringAsFixed(1)}%  (${all.losses})'),
      row('Breakeven', '${all.breakeven}'),
      row('Net profit', dollars(all.profit)),
      heading('Top winning pairs'),
      ...ranked(pairs.where((p) => p.profit > 0).take(5)),
      heading('Top losing pairs'),
      ...ranked(pairs.reversed.where((p) => p.profit < 0).take(5)),
    ];
  }

  @override
  Widget build(BuildContext context) => DefaultTabController(
        length: 3,
        child: Scaffold(
          appBar: AppBar(
            title: const Text('Trades'),
            bottom: const TabBar(tabs: [Tab(text: 'Open'), Tab(text: 'History'), Tab(text: 'Stats')]),
          ),
          body: TabBarView(children: [
            list(trades.where((t) => t['status'] == 'open').toList(), openCard,
                'No open trades. Draw a position on the chart, select it and tap Take trade.'),
            list(
              trades.where((t) => t['status'] == 'closed').toList()
                ..sort((a, b) => ((b['closedAt'] as num?) ?? 0).compareTo((a['closedAt'] as num?) ?? 0)),
              closedCard,
              'No closed trades yet.',
            ),
            ListView(padding: const EdgeInsets.all(12), children: stats()),
          ]),
        ),
      );
}

/// Trade times are UTC seconds; [when] reads ISO strings.
String? _iso(Object? seconds) => seconds is num
    ? DateTime.fromMillisecondsSinceEpoch(seconds.toInt() * 1000, isUtc: true).toIso8601String()
    : null;
