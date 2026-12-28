import 'dart:convert';

import 'package:flutter/material.dart';

import '../data/api.dart';
import '../data/models.dart';
import 'common.dart';
import 'home.dart';
import 'zones.dart';

class PairsScreen extends StatelessWidget {
  const PairsScreen({super.key});

  @override
  Widget build(BuildContext context) => Loader<List<Json>>(
        load: Api.pairs,
        empty: 'No pairs yet. Add them from your dashboard.',
        build: (context, pairs, reload) => [
          for (final p in pairs)
            Card(
              child: InkWell(
                onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => PairScreen(id: text(p['_id']), symbol: text(p['symbol'])),
                )),
                child: EaRow(p),
              ),
            ),
        ],
      );
}

class PairScreen extends StatelessWidget {
  const PairScreen({super.key, required this.id, required this.symbol});

  final String id, symbol;

  static String show(Object? v) => v is Map || v is List ? jsonEncode(v) : text(v);

  static Widget fields(Json data) => Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final e in data.entries)
            if (e.value != null && e.key != '_id' && e.key != '__v') Text('${e.key}: ${show(e.value)}'),
        ]),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(symbol)),
        body: Loader<Json>(
          load: () => Api.pair(id),
          build: (context, data, reload) {
            final pair = (data['pair'] as Map?)?.cast<String, dynamic>() ?? <String, dynamic>{};
            final zones = jsonList(pair['activeZones']);
            final rawLegs = data['legs'];
            final legs = rawLegs is Map
                ? [for (final e in rawLegs.entries) <String, dynamic>{'leg': e.key, 'details': e.value}]
                : jsonList(rawLegs);
            return [
              Card(child: fields(Map.of(pair)..remove('activeZones'))),
              if (zones.isNotEmpty) Text('Active zones', style: Theme.of(context).textTheme.titleMedium),
              for (final z in zones) ZoneCard(z, pairId: id, symbol: symbol),
              Text('Legs', style: Theme.of(context).textTheme.titleMedium),
              if (legs.isEmpty) const Text('No legs yet.'),
              for (final leg in legs) Card(child: fields(leg)),
            ];
          },
        ),
      );
}
