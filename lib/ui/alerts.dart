import 'dart:convert';

import 'package:flutter/material.dart';

import '../data/api.dart';
import '../data/bridge.dart';
import '../data/models.dart';
import 'chart.dart';
import 'common.dart';

class AlertsScreen extends StatefulWidget {
  const AlertsScreen({super.key});

  @override
  State<AlertsScreen> createState() => _AlertsScreenState();
}

class _AlertsScreenState extends State<AlertsScreen> {
  String pair = '', type = '', timeframe = '';
  bool unread = false;
  int version = 0;
  late final Future<List<Json>> pairs = Api.pairs().catchError((_) => <Json>[]);

  void change(VoidCallback f) => setState(() {
        f();
        version++;
      });

  Future<void> mark(Future<void> Function() action) async {
    try {
      await action();
      if (mounted) change(() {});
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorText(e))));
    }
  }

  /// Server alerts plus the confirmations this phone found itself.
  Future<List<Json>> load() async {
    final stored = await Bridge.call<String>('localAlerts');
    final local = [
      for (final a in jsonList(jsonDecode(stored ?? '[]')))
        if ((pair.isEmpty || a['pairId'] == pair) &&
            (type.isEmpty || a['type'] == type) &&
            (timeframe.isEmpty || a['timeframe'] == timeframe) &&
            (!unread || a['read'] != true))
          a
    ];
    var server = <Json>[];
    try {
      server = await Api.alerts(filters: {
        if (pair.isNotEmpty) 'pair': pair,
        if (type.isNotEmpty) 'type': type,
        if (timeframe.isNotEmpty) 'timeframe': timeframe,
        if (unread) 'unread': 'true',
      });
    } catch (_) {
      if (local.isEmpty) rethrow;
    }
    DateTime at(Json a) => DateTime.tryParse(text(a['receivedAt'])) ?? DateTime(0);
    return [...server, ...local]..sort((a, b) => at(b).compareTo(at(a)));
  }

  /// Shows the alert's chart (M15 for a confirmation, where the pattern is) and marks it read.
  Future<void> open(Json a) async {
    await openChart(
      context,
      pairId: text(a['pairId']),
      symbol: text(a['symbol']),
      tf: a['type'] == 'CONFIRMATION' ? 'M15' : text(a['timeframe']),
    );
    if (!mounted || a['read'] == true) return;
    final ids = [text(a['_id'])];
    await mark(() => a['local'] == true ? Bridge.call('readLocal', {'ids': ids}) : Api.markRead(ids));
  }

  Future<void> markAll() async {
    await Bridge.call('readLocal');
    await Api.markAllRead();
  }

  @override
  Widget build(BuildContext context) => Column(children: [
        FutureBuilder<List<Json>>(
          future: pairs,
          builder: (context, snap) => Choices(
            'pairs',
            {for (final p in snap.data ?? <Json>[]) text(p['_id']): text(p['symbol'])},
            pair,
            (v) => change(() => pair = v),
          ),
        ),
        Choices('types', {for (final t in alertTypes) t: t.replaceAll('_', ' ')}, type, (v) => change(() => type = v)),
        Choices('timeframes', {for (final t in timeframes) t: t}, timeframe, (v) => change(() => timeframe = v)),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(children: [
            FilterChip(label: const Text('Unread only'), selected: unread, onSelected: (v) => change(() => unread = v)),
            const Spacer(),
            TextButton(onPressed: () => mark(markAll), child: const Text('Mark all read')),
          ]),
        ),
        Expanded(
          child: Loader<List<Json>>(
            key: ValueKey(version),
            empty: 'No alerts match these filters.',
            load: load,
            build: (context, alerts, reload) => [for (final a in alerts) AlertCard(a, onTap: () => open(a))],
          ),
        ),
      ]);
}
