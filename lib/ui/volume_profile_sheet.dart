import 'package:flutter/material.dart';

import '../data/volume_profile.dart';

/// The volume profile settings. Every change is applied to the chart at once.
Future<void> showProfileSettings(
        BuildContext context, ProfileSettings current, ValueChanged<ProfileSettings> onChanged) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      // Keeps the chart readable behind the sheet while trying settings.
      barrierColor: Colors.black12,
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
      builder: (_) => _ProfileSheet(current, onChanged),
    );

class _ProfileSheet extends StatefulWidget {
  const _ProfileSheet(this.current, this.onChanged);

  final ProfileSettings current;
  final ValueChanged<ProfileSettings> onChanged;

  @override
  State<_ProfileSheet> createState() => _ProfileSheetState();
}

class _ProfileSheetState extends State<_ProfileSheet> {
  late ProfileSettings value = widget.current;

  void apply(ProfileSettings next) {
    setState(() => value = next);
    widget.onChanged(next);
  }

  Widget toggle(String title, bool on, ProfileSettings Function(bool) change, [String? note]) => SwitchListTile(
        dense: true,
        title: Text(title),
        subtitle: note == null ? null : Text(note),
        value: on,
        onChanged: (v) => apply(change(v)),
      );

  Widget choice<T>(String title, Map<T, String> options, T selected, ProfileSettings Function(T) change) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title),
          const SizedBox(height: 4),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SegmentedButton<T>(
              segments: [for (final e in options.entries) ButtonSegment(value: e.key, label: Text(e.value))],
              selected: {selected},
              onSelectionChanged: (v) => apply(change(v.first)),
            ),
          ),
        ]),
      );

  @override
  Widget build(BuildContext context) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text('Volume profile', style: Theme.of(context).textTheme.titleLarge),
          ),
          toggle('Visible range', value.visibleRange, (v) => value.copyWith(visibleRange: v), 'The candles on screen'),
          toggle('Session profiles', value.sessions, (v) => value.copyWith(sessions: v),
              'Forex days and weeks start at 17:00 New York'),
          if (value.sessions) ...[
            choice('Session', const {SessionPeriod.day: 'Day', SessionPeriod.week: 'Week'}, value.period,
                (v) => value.copyWith(period: v)),
            toggle('Extend untouched POCs', value.nakedPoc, (v) => value.copyWith(nakedPoc: v)),
          ],
          const Divider(),
          choice('Rows', {for (final n in ProfileSettings.rowChoices) n: '$n'}, value.rows,
              (v) => value.copyWith(rows: v)),
          choice('Value area', {for (final n in ProfileSettings.areaChoices) n: '$n%'}, value.valueArea,
              (v) => value.copyWith(valueArea: v)),
          choice('Histogram width', {for (final n in ProfileSettings.widthChoices) n: '$n%'}, value.width,
              (v) => value.copyWith(width: v)),
          toggle('Rising and falling volume', value.upDown, (v) => value.copyWith(upDown: v),
              'Split by candle direction'),
          toggle('Value area lines', value.levels, (v) => value.copyWith(levels: v), 'VAH, VAL and axis prices'),
          toggle('High and low volume nodes', value.nodes, (v) => value.copyWith(nodes: v),
              'Outlined rows are peaks, shaded bands are gaps'),
          toggle('Developing POC', value.developing, (v) => value.copyWith(developing: v)),
          toggle('Visible range on the left', value.onLeft, (v) => value.copyWith(onLeft: v)),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: Text('Uses cTrader tick volume (price changes), not traded lots. '
                'For a fixed range, pick its tool above the chart and drag across the candles.'),
          ),
        ]),
      );
}
