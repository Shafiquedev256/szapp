import 'package:flutter/material.dart';

import '../data/api.dart';
import '../data/bridge.dart';
import '../data/models.dart';
import 'common.dart';

class ZonesScreen extends StatefulWidget {
  const ZonesScreen({super.key});

  @override
  State<ZonesScreen> createState() => _ZonesScreenState();
}

class _ZonesScreenState extends State<ZonesScreen> {
  String state = 'active', level = '', status = '';

  @override
  Widget build(BuildContext context) => Column(children: [
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'active', label: Text('Active')),
            ButtonSegment(value: 'historical', label: Text('Historical')),
          ],
          selected: {state},
          onSelectionChanged: (v) => setState(() {
            state = v.first;
            status = '';
          }),
        ),
        Choices('levels', const {'D1': 'D1', 'H4': 'H4'}, level, (v) => setState(() => level = v)),
        Choices(
          'statuses',
          const {'fresh': 'Fresh', 'touched': 'Touched', 'confirmed': 'Confirmed', 'invalidated': 'Invalidated'},
          status,
          (v) => setState(() => status = v),
        ),
        Expanded(
          child: Loader<List<Json>>(
            key: ValueKey('$state-$level-$status'),
            empty: 'No zones match these filters.',
            load: () => Api.zones({
              'state': state,
              if (level.isNotEmpty) 'level': level,
              if (status.isNotEmpty) 'status': status,
            }),
            build: (context, zones, reload) => [for (final z in zones) ZoneCard(z)],
          ),
        ),
      ]);
}

class ZoneCard extends StatelessWidget {
  const ZoneCard(this.zone, {super.key});

  final Json zone;

  @override
  Widget build(BuildContext context) {
    final up = isUp(zone['direction']);
    return Card(
      child: ListTile(
        leading: Container(width: 6, height: 48, color: tone(context, up)),
        title: Text('${text(zone['symbol'])}  ${text(zone['level'])} ${text(zone['direction'])}'),
        subtitle: Text(
          '${price(zone['bottom'], zone['digits'])} to ${price(zone['top'], zone['digits'])}\n'
          '${text(zone['status'])} · from ${text(zone['sourceTf'])} · ${when(zone['formedAt'])}',
        ),
        isThreeLine: true,
        trailing: zone['top'] is num && zone['bottom'] is num
            ? IconButton(
                tooltip: 'Set price alarm',
                icon: const Icon(Icons.add_alarm),
                onPressed: () async {
                  final messenger = ScaffoldMessenger.of(context);
                  await Bridge.call('addPriceAlarm', {
                    'symbol': text(zone['symbol']),
                    'low': zone['bottom'],
                    'high': zone['top'],
                    'digits': zone['digits'],
                  });
                  messenger.showSnackBar(const SnackBar(content: Text('Price alarm set for this zone')));
                },
              )
            : null,
      ),
    );
  }
}
