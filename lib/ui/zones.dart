import 'package:flutter/material.dart';

import '../data/api.dart';
import '../data/models.dart';
import 'chart.dart';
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
  const ZoneCard(this.zone, {super.key, this.distance, this.pairId, this.symbol});

  final Json zone;
  final String? distance, pairId, symbol;

  @override
  Widget build(BuildContext context) {
    final up = isUp(zone['direction']);
    return Card(
      child: ListTile(
        onTap: () => openChart(
          context,
          pairId: pairId ?? text(zone['pairId']),
          symbol: symbol ?? text(zone['symbol']),
          tf: text(zone['level']),
          fitZones: true,
        ),
        leading: Container(width: 6, height: 48, color: tone(context, up)),
        title: Text('${text(zone['symbol'])}  ${text(zone['level'])} ${text(zone['direction'])}'),
        subtitle: Text(
          '${price(zone['bottom'], zone['digits'])} to ${price(zone['top'], zone['digits'])}\n'
          '${text(zone['status'])} · from ${text(zone['sourceTf'])} · ${when(zone['formedAt'])}',
        ),
        isThreeLine: true,
        trailing: distance == null ? null : Text(distance!, style: Theme.of(context).textTheme.titleSmall),
      ),
    );
  }
}
