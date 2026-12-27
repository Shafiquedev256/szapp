import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../data/bridge.dart';
import '../data/models.dart';
import 'common.dart';

class PriceAlarmsScreen extends StatefulWidget {
  const PriceAlarmsScreen({super.key});

  @override
  State<PriceAlarmsScreen> createState() => _PriceAlarmsScreenState();
}

class _PriceAlarmsScreenState extends State<PriceAlarmsScreen> {
  Json data = {};
  Timer? timer;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    refresh();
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
      final next = await Bridge.map('priceState');
      if (mounted) setState(() => data = next);
    } finally {
      busy = false;
    }
  }

  Future<String?> ask(String title, String hint, {String initial = ''}) {
    var value = initial;
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextFormField(
          initialValue: initial,
          autofocus: true,
          decoration: InputDecoration(hintText: hint),
          onChanged: (v) => value = v,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, value.trim()), child: const Text('Save')),
        ],
      ),
    );
  }

  Future<void> editUrl() async {
    final url = await ask('Price server URL', 'https://your-url', initial: text(data['url']));
    if (url == null) return;
    await Bridge.call('savePriceUrl', {'url': url});
    await refresh();
  }

  Future<void> add(String symbol, num bid) async {
    var value = '', direction = 'above';
    final save = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(builder: (context, update) {
        final level = double.tryParse(value.trim().replaceAll(',', '.'));
        final now = level != null && level > 0 && (direction == 'above' ? bid >= level : bid <= level);
        return AlertDialog(
          title: Text('Alarm for $symbol'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'above', label: Text('Above')),
                ButtonSegment(value: 'below', label: Text('Below')),
              ],
              selected: {direction},
              onSelectionChanged: (v) => update(() => direction = v.first),
            ),
            TextField(
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                hintText: 'Price, now $bid',
                helperText: now ? 'Already $direction: rings at once.' : 'Rings when price is $direction this.',
              ),
              onChanged: (v) => update(() => value = v),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
            FilledButton(
              onPressed: level == null || level <= 0 ? null : () => Navigator.pop(context, true),
              child: const Text('Save'),
            ),
          ],
        );
      }),
    );
    if (save != true) return;
    final level = double.parse(value.trim().replaceAll(',', '.'));
    await Bridge.call('addPriceAlarm', {
      'symbol': symbol,
      'low': level,
      'high': level,
      'digits': digitsOf(level, bid),
      'when': direction,
    });
    await refresh();
  }

  static int digitsOf(num a, num b) {
    int count(num v) => v.toString().contains('.') ? v.toString().split('.').last.length : 0;
    final most = count(a) > count(b) ? count(a) : count(b);
    return most.clamp(0, 5);
  }

  @override
  Widget build(BuildContext context) {
    final alarms = jsonList(jsonDecode(data['alarms'] as String? ?? '[]'));
    final feed = jsonDecode(data['feed'] as String? ?? '{}') as Json;
    final prices = (feed['prices'] as Map?)?.cast<String, dynamic>() ?? <String, dynamic>{};
    final heading = Theme.of(context).textTheme.titleMedium;
    final watched = {
      for (final s in List<String>.from(data['dbPairs'] as List? ?? [])) quoteKey(prices.keys, s),
    };
    final status = text(data['url']).isEmpty
        ? 'Tap to add your price server URL.'
        : feed['connected'] == true
            ? 'Live from cTrader'
            : 'Not connected. Tap to check the URL.';
    return Scaffold(
      appBar: AppBar(title: const Text('Price alarms')),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        ListTile(
          leading: Icon(Icons.circle, size: 12, color: tone(context, feed['connected'] == true)),
          title: Text(status),
          trailing: const Icon(Icons.edit),
          onTap: editUrl,
        ),
        if (data['monitoring'] != true) const Text('Turn monitoring on from Home, or alarms will not ring.'),
        Text('My alarms', style: heading),
        if (alarms.isEmpty) const Text('None yet. Tap a price below to add one.'),
        for (final a in alarms)
          SwitchListTile(
            title: Text('${text(a['symbol'])}  ${a['when'] == null ? '' : '${a['when']} '}${price(a['low'], a['digits'])}'
                '${a['low'] == a['high'] ? '' : ' to ${price(a['high'], a['digits'])}'}'),
            subtitle: Text('${a['zone'] == true ? 'Zone · ' : ''}${a['on'] == true ? 'Armed' : 'Off'}'),
            // Zone alarms follow the database, so they can be switched off but not deleted.
            secondary: a['zone'] == true ? const Icon(Icons.layers_outlined) : IconButton(
              icon: const Icon(Icons.delete_outline),
              onPressed: () async {
                await Bridge.call('deletePriceAlarm', {'id': a['id']});
                await refresh();
              },
            ),
            value: a['on'] == true,
            onChanged: (v) async {
              await Bridge.call('setPriceAlarm', {'id': a['id'], 'on': v});
              await refresh();
            },
          ),
        Text('Live prices (bid)', style: heading),
        if (watched.isEmpty) const Text('Turn monitoring on to load your database pairs.'),
        for (final e in prices.entries)
          if (watched.contains(e.key) && (e.value as Map)['bid'] is num)
            ListTile(
              dense: true,
              title: Text(e.key),
              trailing: Text('${(e.value as Map)['bid']}'),
              onTap: () => add(e.key, (e.value as Map)['bid'] as num),
            ),
      ]),
    );
  }
}
