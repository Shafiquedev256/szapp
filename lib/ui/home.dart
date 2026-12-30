import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../data/api.dart';
import '../data/bridge.dart';
import '../data/models.dart';
import 'common.dart';
import 'zones.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.state, required this.refreshState});

  final Json state;
  final Future<void> Function() refreshState;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  List<Json>? zones;
  Json prices = {};
  Object? error;
  Timer? timer;
  bool busy = false;
  DateTime loadedAt = DateTime(0);

  @override
  void initState() {
    super.initState();
    refresh();
    timer = Timer.periodic(const Duration(seconds: 3), (_) => refresh());
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  /// Prices every 3 seconds, zones every 30, without blanking the list.
  Future<void> refresh() async {
    if (busy || widget.state['monitoring'] != true) return;
    busy = true;
    try {
      if (DateTime.now().difference(loadedAt).inSeconds >= 30) {
        loadedAt = DateTime.now();
        try {
          zones = await Api.zones({'state': 'active'});
          error = null;
        } catch (e) {
          error = e;
        }
      }
      final feed = jsonDecode((await Bridge.map('priceState'))['feed'] as String? ?? '{}') as Json;
      prices = feed['connected'] == true ? (feed['prices'] as Map?)?.cast<String, dynamic>() ?? {} : {};
    } finally {
      busy = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> reload() {
    loadedAt = DateTime(0);
    return refresh();
  }

  /// Nearest first; zones without a live price go last.
  List<Widget> zoneCards() {
    final rows = [
      for (final z in zones!)
        (z, pipsToZone(z, (prices[quoteKey(prices.keys, text(z['symbol']))] as Map?)?['bid']))
    ]..sort((a, b) => (a.$2 ?? double.infinity).compareTo(b.$2 ?? double.infinity));
    return [
      for (final (z, pips) in rows)
        ZoneCard(z,
            onChanged: reload,
            distance: pips == null
                ? 'No live price'
                : pips == 0
                    ? 'In zone'
                    : '${pips.toStringAsFixed(1)} pips'),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final on = widget.state['monitoring'] == true;
    final last = widget.state['lastSuccess'] as int? ?? 0;
    return Column(children: [
      Card(
        margin: const EdgeInsets.all(12),
        child: SwitchListTile(
          contentPadding: const EdgeInsets.all(20),
          title: Text(on ? 'Monitoring is on' : 'App is off', style: Theme.of(context).textTheme.headlineSmall),
          subtitle: Text(!on
              ? 'No checks, no ringing.'
              : last == 0
                  ? 'Waiting for the first check…'
                  : 'Last check ${when(DateTime.fromMillisecondsSinceEpoch(last).toIso8601String())}'),
          value: on,
          onChanged: (v) async {
            await Bridge.call('setMonitoring', {'on': v});
            await widget.refreshState();
            await reload();
          },
        ),
      ),
      Expanded(
        child: !on
            ? const Center(child: Text('Turn monitoring on to see your zones.'))
            : zones == null && error == null
                ? const Center(child: CircularProgressIndicator())
                : RefreshIndicator(
                    onRefresh: reload,
                    child: ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.all(12),
                      children: [
                        if (error != null) Text(errorText(error)),
                        if (zones != null && zones!.isEmpty) const Text('No active zones in the database.'),
                        if (zones != null) ...zoneCards(),
                      ],
                    ),
                  ),
      ),
    ]);
  }
}

class EaRow extends StatelessWidget {
  const EaRow(this.pair, {super.key});

  final Json pair;

  @override
  Widget build(BuildContext context) {
    final seen = DateTime.tryParse(text(pair['eaLastSeen']));
    final live = seen != null && DateTime.now().toUtc().difference(seen.toUtc()).inMinutes < 3;
    final error = text(pair['eaError']);
    return ListTile(
      dense: true,
      leading: Icon(Icons.circle, size: 12, color: tone(context, live)),
      title: Text('${text(pair['symbol'])}  ${live ? 'online' : 'offline'}'),
      subtitle: Text([
        'Seen ${when(pair['eaLastSeen'])}',
        text(pair['eaStatus']),
        error,
      ].where((s) => s.isNotEmpty).join(' · ')),
    );
  }
}
