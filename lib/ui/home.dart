import 'dart:async';

import 'package:flutter/material.dart';

import '../data/api.dart';
import '../data/bridge.dart';
import '../data/models.dart';
import 'common.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.state, required this.refreshState});

  final Json state;
  final Future<void> Function() refreshState;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int version = 0;
  Timer? timer;

  @override
  void initState() {
    super.initState();
    timer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (widget.state['monitoring'] == true) setState(() => version++);
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  Future<(List<Json>, List<Json>)> load() async => (await Api.pairs(), await Api.alerts(limit: 10));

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
            if (mounted) setState(() => version++);
          },
        ),
      ),
      Expanded(
        child: !on
            ? const Center(child: Text('Turn monitoring on to see the latest alerts.'))
            : Loader<(List<Json>, List<Json>)>(
                key: ValueKey(version),
                load: load,
                build: (context, data, reload) {
                  final (pairs, alerts) = data;
                  return [
                    Text('EA status', style: Theme.of(context).textTheme.titleMedium),
                    if (pairs.isEmpty) const Text('No pairs yet.'),
                    for (final p in pairs) EaRow(p),
                    const SizedBox(height: 16),
                    Text('Latest alerts', style: Theme.of(context).textTheme.titleMedium),
                    if (alerts.isEmpty) const Text('No alerts yet.'),
                    for (final a in alerts.take(10)) AlertCard(a),
                  ];
                },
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
