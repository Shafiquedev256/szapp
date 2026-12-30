import 'dart:async';

import 'package:flutter/material.dart';

import '../data/bridge.dart';
import '../data/models.dart';

/// cTrader keys and the history download.
class CTraderScreen extends StatefulWidget {
  const CTraderScreen({super.key});

  @override
  State<CTraderScreen> createState() => _CTraderScreenState();
}

class _CTraderScreenState extends State<CTraderScreen> {
  static const fields = {
    'ctClientId': 'Client ID',
    'ctSecret': 'Client secret',
    'ctAccess': 'Access token',
    'ctRefresh': 'Refresh token',
    'login': 'Account number (if you have several)',
  };

  final input = {for (final k in fields.keys) k: TextEditingController()};
  Json state = {};
  bool live = false, loaded = false;
  String pair = ''; // empty means every pair
  int years = 3;
  Timer? timer;

  @override
  void initState() {
    super.initState();
    refresh();
    timer = Timer.periodic(const Duration(seconds: 2), (_) => refresh());
  }

  @override
  void dispose() {
    timer?.cancel();
    for (final c in input.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> refresh() async {
    final next = await Bridge.map('ctraderState');
    if (!mounted) return;
    setState(() {
      state = next;
      if (!loaded) {
        live = next['live'] == true;
        input['login']!.text = text(next['login']);
        loaded = true;
      }
    });
  }

  Future<void> save() async {
    await Bridge.call('saveCtrader', {for (final e in input.entries) e.key: e.value.text, 'live': live});
    for (final e in input.entries) {
      if (e.key != 'login') e.value.clear();
    }
    await Bridge.map('priceState'); // connects now, so any error shows below
    await refresh();
  }

  List<String> get pairs => List<String>.from(state['pairs'] as List? ?? []);

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('cTrader')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          Text(state['connected'] == true ? 'Connected.' : 'Not connected. ${text(state['error'])}'),
          if (state['configured'] == true) const Text('Keys are saved. Leave a field blank to keep it.'),
          for (final e in fields.entries)
            TextField(
              controller: input[e.key],
              obscureText: e.key != 'login',
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(labelText: e.value),
            ),
          SwitchListTile(title: const Text('Live account'), value: live, onChanged: (v) => setState(() => live = v)),
          FilledButton(onPressed: save, child: const Text('Save and connect')),
          const SizedBox(height: 24),
          Text('Download history', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          const Text('Use Wi-Fi and keep monitoring on. More years take longer and use more storage.'),
          Row(children: [
            const Text('Pair'),
            const SizedBox(width: 16),
            Expanded(
              child: DropdownButton<String>(
                isExpanded: true,
                value: pairs.contains(pair) ? pair : '',
                items: [
                  const DropdownMenuItem(value: '', child: Text('All pairs')),
                  for (final p in pairs) DropdownMenuItem(value: p, child: Text(p)),
                ],
                onChanged: (v) => setState(() => pair = v ?? ''),
              ),
            ),
            const SizedBox(width: 24),
            DropdownButton<int>(
              value: years,
              items: [
                for (var y = 1; y <= 10; y++)
                  DropdownMenuItem(value: y, child: Text(y == 1 ? '1 year' : '$y years')),
              ],
              onChanged: (v) => setState(() => years = v ?? years),
            ),
          ]),
          if (state['monitoring'] != true) const Text('Turn monitoring on from Home to download.'),
          if (text(state['progress']).isNotEmpty) Text(text(state['progress'])),
          OutlinedButton(
            onPressed: state['running'] == true || state['monitoring'] != true
                ? null
                : () => Bridge.call('downloadHistory', {
                      'symbol': pairs.contains(pair) ? pair : '',
                      'years': years,
                    }).then((_) => refresh()),
            child: Text(state['running'] == true ? 'Downloading…' : 'Download'),
          ),
        ]),
      );
}
