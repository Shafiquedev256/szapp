import 'package:flutter/material.dart';

import '../data/api.dart';
import '../data/bridge.dart';
import '../data/models.dart';
import 'anchors.dart';
import 'ctrader.dart';
import 'setup.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.state, required this.refreshState});

  final Json state;
  final Future<void> Function() refreshState;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final Future<List<Json>> pairs = Api.pairs();

  Future<void> save(String key, Object value) async {
    await Bridge.call('save', {key: value});
    await widget.refreshState();
  }

  Widget toggleMuted(String key, String id, String title) {
    final muted = List<String>.from(widget.state[key] as List? ?? []);
    return SwitchListTile(
      title: Text(title),
      value: !muted.contains(id),
      onChanged: (ring) => save(key, ring ? (muted..remove(id)) : [...muted, id]),
    );
  }

  Widget heading(String s) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
        child: Text(s, style: Theme.of(context).textTheme.titleMedium),
      );

  @override
  Widget build(BuildContext context) => ListView(children: [
        heading('Check every'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: SegmentedButton<int>(
            segments: [for (final s in [15, 30, 60]) ButtonSegment(value: s, label: Text('$s s'))],
            selected: {widget.state['interval'] as int? ?? 15},
            onSelectionChanged: (v) => save('interval', v.first),
          ),
        ),
        heading('Alarm'),
        ListTile(
          title: const Text('Sound'),
          subtitle: Text(text(widget.state['sound'])),
          onTap: () async {
            await Bridge.call('pickSound');
            await widget.refreshState();
          },
        ),
        SwitchListTile(
          title: const Text('Vibrate'),
          value: widget.state['vibrate'] == true,
          onChanged: (v) => save('vibrate', v),
        ),
        SwitchListTile(
          title: const Text('Silence late alerts'),
          value: widget.state['silenceLate'] == true,
          onChanged: (v) => save('silenceLate', v),
        ),
        ListTile(
          leading: const Icon(Icons.notifications_active),
          title: const Text('Test alarm'),
          onTap: () => Bridge.call('testAlarm'),
        ),
        heading('Alert types that ring'),
        for (final t in alertTypes) toggleMuted('mutedTypes', t, t.replaceAll('_', ' ')),
        heading('Pairs that ring'),
        FutureBuilder<List<Json>>(
          future: pairs,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) return const LinearProgressIndicator();
            if (snap.hasError) return const ListTile(title: Text('Turn monitoring on to load your pairs.'));
            if (snap.data!.isEmpty) return const ListTile(title: Text('No pairs yet.'));
            return Column(children: [
              for (final p in snap.data!) toggleMuted('mutedPairs', text(p['_id']), text(p['symbol'])),
            ]);
          },
        ),
        heading('Market structure'),
        ListTile(
          title: const Text('Starting points'),
          subtitle: const Text('EA API key and saved points A and B'),
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AnchorsScreen())),
        ),
        ListTile(
          title: const Text('cTrader and history download'),
          subtitle: const Text('Keys, and candles by pair and years'),
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const CTraderScreen())),
        ),
        heading('Phone and account'),
        ListTile(
          title: const Text('Phone setup and permissions'),
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SetupScreen())),
        ),
        ListTile(
          title: const Text('Sign out'),
          onTap: () async {
            await Bridge.call('logout');
            await widget.refreshState();
          },
        ),
      ]);
}
