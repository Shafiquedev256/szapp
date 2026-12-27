import 'package:flutter/material.dart';

import '../data/api.dart';
import '../data/bridge.dart';
import '../data/models.dart';
import 'common.dart';

/// Database pairs that have no active zone. Ticks are kept on the phone.
class ChecklistScreen extends StatefulWidget {
  const ChecklistScreen({super.key});

  @override
  State<ChecklistScreen> createState() => _ChecklistScreenState();
}

class _ChecklistScreenState extends State<ChecklistScreen> {
  Set<String> checked = {};

  Future<List<Json>> load() async {
    final saved = (await Bridge.map('state'))['checkedPairs'] as List?;
    final pairs = await Api.pairs();
    final zoned = {for (final z in await Api.zones({'state': 'active'})) text(z['symbol'])};
    final missing = [
      for (final p in pairs)
        if (!zoned.contains(text(p['symbol']))) p
    ];
    // A pair that has gained a zone loses its tick.
    checked = {...List<String>.from(saved ?? [])}.intersection({for (final p in missing) text(p['_id'])});
    await Bridge.call('save', {'checkedPairs': checked.toList()});
    return missing;
  }

  Future<void> tick(String id, bool on) async {
    setState(() => on ? checked.add(id) : checked.remove(id));
    await Bridge.call('save', {'checkedPairs': checked.toList()});
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Pairs without zones')),
        body: Loader<List<Json>>(
          load: load,
          empty: 'No pairs are missing a zone.',
          build: (context, pairs, reload) => [
            for (final p in pairs)
              CheckboxListTile(
                title: Text(text(p['symbol'])),
                value: checked.contains(text(p['_id'])),
                onChanged: (v) => tick(text(p['_id']), v == true),
              ),
          ],
        ),
      );
}
