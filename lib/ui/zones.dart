import 'package:flutter/material.dart';

import '../data/api.dart';
import '../data/models.dart';
import 'chart.dart';
import 'common.dart';
import 'zone_editor.dart';

class ZonesScreen extends StatefulWidget {
  const ZonesScreen({super.key});

  @override
  State<ZonesScreen> createState() => _ZonesScreenState();
}

class _ZonesScreenState extends State<ZonesScreen> {
  String state = 'active', level = '', status = '';
  int version = 0;

  void changed() => setState(() => version++);

  @override
  Widget build(BuildContext context) => Scaffold(
        floatingActionButton: FloatingActionButton.extended(
          icon: const Icon(Icons.add),
          label: const Text('Add zone'),
          onPressed: () async {
            if (await showZoneEditor(context) && mounted) changed();
          },
        ),
        body: Column(children: [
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
        Choices('levels', {for (final t in timeframes) t: t}, level, (v) => setState(() => level = v)),
        Choices(
          'statuses',
          const {'fresh': 'Fresh', 'touched': 'Touched', 'confirmed': 'Confirmed', 'invalidated': 'Invalidated'},
          status,
          (v) => setState(() => status = v),
        ),
        Expanded(
          child: Loader<List<Json>>(
            key: ValueKey('$state-$level-$status-$version'),
            empty: 'No zones match these filters.',
            load: () => Api.zones({
              'state': state,
              if (level.isNotEmpty) 'level': level,
              if (status.isNotEmpty) 'status': status,
            }),
            build: (context, zones, reload) => [
              for (final z in zones) ZoneCard(z, onChanged: changed),
              if (zones.isNotEmpty) const SizedBox(height: 72), // keeps the last card clear of the button
            ],
          ),
        ),
      ]),
      );
}

class ZoneCard extends StatelessWidget {
  const ZoneCard(this.zone, {super.key, this.distance, this.pairId, this.symbol, this.onChanged});

  final Json zone;
  final String? distance, pairId, symbol;

  /// Set where the list can reload; it adds the edit and delete menu.
  final VoidCallback? onChanged;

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
          '${zone['manual'] == true ? 'manual · ' : ''}${text(zone['status'])} · from ${text(zone['sourceTf'])} · ${when(zone['formedAt'])}',
        ),
        isThreeLine: true,
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          if (distance != null) Text(distance!, style: Theme.of(context).textTheme.titleSmall),
          if (onChanged != null)
            PopupMenuButton<String>(
              tooltip: 'Edit or delete zone',
              onSelected: (action) async {
                final done = action == 'edit'
                    ? await showZoneEditor(context, zone: zone)
                    : await deleteZone(context, zone);
                if (done) onChanged!();
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'edit', child: Text('Edit')),
                PopupMenuItem(value: 'delete', child: Text('Delete')),
              ],
            ),
        ]),
      ),
    );
  }
}
