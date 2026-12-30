import 'package:flutter/material.dart';

import '../data/api.dart';
import '../data/models.dart';
import 'common.dart';

const _seconds = {'D1': 86400, 'H4': 14400, 'H1': 3600, 'M30': 1800, 'M15': 900, 'M5': 300};

/// Adds a zone, or edits [zone]. The other values prefill a new one. True when saved.
Future<bool> showZoneEditor(
  BuildContext context, {
  Json? zone,
  String pairId = '',
  String level = 'H4',
  String direction = 'demand',
  double? top,
  double? bottom,
  int? time,
}) async =>
    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _ZoneEditor(zone, pairId, level, direction, top, bottom, time),
    ) ??
    false;

/// Asks first, then deletes. True when the zone is gone.
Future<bool> deleteZone(BuildContext context, Json zone) async {
  final messenger = ScaffoldMessenger.of(context);
  final yes = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Delete this zone?'),
      content: Text('${text(zone['symbol'])} ${text(zone['level'])} ${text(zone['direction'])}, '
          '${price(zone['bottom'], zone['digits'])} to ${price(zone['top'], zone['digits'])}'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
      ],
    ),
  );
  if (yes != true) return false;
  try {
    await Api.deleteZone(text(zone['_id']));
    messenger.showSnackBar(const SnackBar(content: Text('Zone deleted')));
    return true;
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(errorText(e))));
    return false;
  }
}

class _ZoneEditor extends StatefulWidget {
  const _ZoneEditor(this.zone, this.pairId, this.level, this.direction, this.top, this.bottom, this.time);

  final Json? zone;
  final String pairId, level, direction;
  final double? top, bottom;
  final int? time;

  @override
  State<_ZoneEditor> createState() => _ZoneEditorState();
}

class _ZoneEditorState extends State<_ZoneEditor> {
  late final Json? zone = widget.zone;
  late String pairId = widget.pairId;
  late String level = zone == null ? widget.level : text(zone!['level']);
  late String direction = zone == null ? widget.direction : text(zone!['direction']);
  late String status = zone == null ? 'fresh' : text(zone!['status']);
  late final top = TextEditingController(text: _start('top', widget.top));
  late final bottom = TextEditingController(text: _start('bottom', widget.bottom));
  List<Json> pairs = [];
  bool busy = false;
  String? error;

  String _start(String key, double? value) {
    if (zone != null) return price(zone![key], zone!['digits']);
    return value == null ? '' : value.toStringAsFixed(5);
  }

  @override
  void initState() {
    super.initState();
    if (zone == null) loadPairs();
  }

  @override
  void dispose() {
    top.dispose();
    bottom.dispose();
    super.dispose();
  }

  Future<void> loadPairs() async {
    try {
      final found = await Api.pairs();
      if (!mounted) return;
      setState(() {
        pairs = found;
        if (!found.any((p) => text(p['_id']) == pairId)) {
          pairId = found.isEmpty ? '' : text(found.first['_id']);
        }
      });
    } catch (e) {
      if (mounted) setState(() => error = errorText(e));
    }
  }

  static double? _number(String s) => double.tryParse(s.trim().replaceAll(',', '.'));

  Future<void> save() async {
    final high = _number(top.text), low = _number(bottom.text);
    if (zone == null && pairId.isEmpty) return setState(() => error = 'Choose a pair.');
    if (high == null || low == null || low <= 0 || high <= low) {
      return setState(() => error = 'Enter two prices, with top above bottom.');
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (zone == null) {
        await Api.addZone({
          'pairId': pairId,
          'level': level,
          'direction': direction,
          'top': high,
          'bottom': low,
          // Without a drawn start, the box begins 30 candles back so it is easy to see.
          'candleTime': widget.time ?? DateTime.now().millisecondsSinceEpoch ~/ 1000 - 30 * (_seconds[level] ?? 14400),
        });
      } else {
        // Only what changed is sent, so untouched prices keep their exact values.
        final changes = <String, dynamic>{
          if (level != text(zone!['level'])) 'level': level,
          if (direction != text(zone!['direction'])) 'direction': direction,
          if (status != text(zone!['status'])) 'status': status,
          if (top.text != price(zone!['top'], zone!['digits'])) 'top': high,
          if (bottom.text != price(zone!['bottom'], zone!['digits'])) 'bottom': low,
        };
        if (changes.isNotEmpty) await Api.updateZone(text(zone!['_id']), changes);
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = errorText(e);
        });
      }
    }
  }

  Widget priceField(TextEditingController controller, String label) => TextField(
        controller: controller,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(labelText: label),
      );

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(
            zone == null ? 'Add zone' : 'Edit ${text(zone!['symbol'])} zone',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          if (zone == null) ...[
            const SizedBox(height: 8),
            DropdownButton<String>(
              isExpanded: true,
              hint: const Text('Pair'),
              value: pairs.any((p) => text(p['_id']) == pairId) ? pairId : null,
              items: [
                for (final p in pairs) DropdownMenuItem(value: text(p['_id']), child: Text(text(p['symbol']))),
              ],
              onChanged: (v) => setState(() => pairId = v ?? ''),
            ),
          ],
          const SizedBox(height: 12),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'demand', label: Text('Demand')),
              ButtonSegment(value: 'supply', label: Text('Supply')),
            ],
            selected: {direction},
            onSelectionChanged: (v) => setState(() => direction = v.first),
          ),
          const SizedBox(height: 12),
          Wrap(spacing: 8, children: [
            for (final t in timeframes)
              ChoiceChip(label: Text(t), selected: level == t, onSelected: (_) => setState(() => level = t)),
          ]),
          priceField(top, 'Top price'),
          priceField(bottom, 'Bottom price'),
          if (zone != null) ...[
            const SizedBox(height: 12),
            Wrap(spacing: 8, children: [
              for (final s in ['fresh', 'touched', 'confirmed', 'invalidated'])
                ChoiceChip(label: Text(s), selected: status == s, onSelected: (_) => setState(() => status = s)),
            ]),
            const SizedBox(height: 8),
            const Text('After saving, the EA no longer updates this zone.'),
          ],
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: busy ? null : save,
            child: Text(busy ? 'Saving…' : (zone == null ? 'Add zone' : 'Save changes')),
          ),
        ]),
      );
}
