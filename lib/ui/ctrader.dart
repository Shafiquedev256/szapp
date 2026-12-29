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
          const Text('History: up to 3 years for your pairs. Use Wi-Fi and keep monitoring on.'),
          if (text(state['progress']).isNotEmpty) Text(text(state['progress'])),
          OutlinedButton(
            onPressed: state['running'] == true ? null : () => Bridge.call('downloadHistory').then((_) => refresh()),
            child: const Text('Download history'),
          ),
        ]),
      );
}
