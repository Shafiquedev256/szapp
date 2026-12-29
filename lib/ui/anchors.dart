import 'package:flutter/material.dart';

import '../data/bridge.dart';
import '../data/models.dart';
import 'common.dart';

/// The EA API key and the starting points saved on this phone.
class AnchorsScreen extends StatefulWidget {
  const AnchorsScreen({super.key});

  @override
  State<AnchorsScreen> createState() => _AnchorsScreenState();
}

class _AnchorsScreenState extends State<AnchorsScreen> {
  final key = TextEditingController(), broker = TextEditingController();
  Json state = {};
  String error = '';
  bool saving = false;

  @override
  void initState() {
    super.initState();
    refresh(first: true);
  }

  @override
  void dispose() {
    key.dispose();
    broker.dispose();
    super.dispose();
  }

  Future<void> refresh({bool first = false}) async {
    final next = await Bridge.map('anchorState');
    if (!mounted) return;
    setState(() {
      state = next;
      if (first) broker.text = text(next['broker']);
    });
  }

  Future<void> save() async {
    setState(() {
      saving = true;
      error = '';
    });
    try {
      await Bridge.call('saveEa', {'key': key.text, 'broker': broker.text});
      key.clear();
    } catch (e) {
      error = errorText(e);
    }
    await refresh();
    if (mounted) setState(() => saving = false);
  }

  static String day(Object? seconds) => seconds is num
      ? DateTime.fromMillisecondsSinceEpoch(seconds.toInt() * 1000, isUtc: true).toIso8601String().substring(0, 10)
      : '—';

  @override
  Widget build(BuildContext context) {
    final saved = [for (final a in state['saved'] as List? ?? []) (a as Map).cast<String, dynamic>()];
    final problem = error.isNotEmpty ? error : text(state['error']);
    return Scaffold(
      appBar: AppBar(title: const Text('Starting points')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        TextField(
          controller: key,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            labelText: state['hasKey'] == true ? 'EA API key (saved; blank keeps it)' : 'EA API key',
          ),
        ),
        // Only asked for when the server's pair list does not say which MT5 server it is.
        if (state['needsBroker'] == true || broker.text.isNotEmpty)
          TextField(
            controller: broker,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(labelText: 'MT5 server name (as shown in MT5 accounts)'),
          ),
        const SizedBox(height: 12),
        FilledButton(onPressed: saving ? null : save, child: const Text('Save and fetch')),
        if (problem.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(problem)),
        if (state['monitoring'] == false)
          const Text('Monitoring is off. Turn it on from Home to fetch the starting points.'),
        const SizedBox(height: 16),
        Text('${saved.length} saved on this phone.'),
        for (final a in saved)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(text(a['symbol'])),
            subtitle: Text('A ${day(a['aTime'])}  ${text(a['aPrice'])}\nB ${day(a['bTime'])}  ${text(a['bPrice'])}'),
          ),
      ]),
    );
  }
}
