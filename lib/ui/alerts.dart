import 'package:flutter/material.dart';

import '../data/api.dart';
import '../data/models.dart';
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
            TextButton(onPressed: () => mark(Api.markAllRead), child: const Text('Mark all read')),
          ]),
        ),
        Expanded(
          child: Loader<List<Json>>(
            key: ValueKey(version),
            empty: 'No alerts match these filters.',
            load: () => Api.alerts(filters: {
              if (pair.isNotEmpty) 'pair': pair,
              if (type.isNotEmpty) 'type': type,
              if (timeframe.isNotEmpty) 'timeframe': timeframe,
              if (unread) 'unread': 'true',
            }),
            build: (context, alerts, reload) => [
              for (final a in alerts)
                AlertCard(a, onTap: a['read'] == true ? null : () => mark(() => Api.markRead([text(a['_id'])]))),
            ],
          ),
        ),
      ]);
}
