import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';

import '../data/bridge.dart';
import '../data/models.dart';
import '../data/trades.dart';
import 'trades.dart';

/// Takes a new trade, or edits or closes a saved one.
class TradeForm extends StatefulWidget {
  const TradeForm(this.trade, {super.key, this.isNew = false, this.closing = false, this.prices = const {}});

  final Json trade;
  final bool isNew, closing;
  final Map<String, dynamic> prices;

  @override
  State<TradeForm> createState() => _TradeFormState();
}

class _TradeFormState extends State<TradeForm> {
  late final Json trade = widget.trade;
  late bool closed = widget.closing || trade['status'] == 'closed';
  late String direction = text(trade['direction']);
  late String result = text(trade['result']);
  late int takenAt = (trade['takenAt'] as num).toInt();
  late int? closedAt = (trade['closedAt'] as num?)?.toInt();
  String? error;
  final fields = <String, TextEditingController>{};

  TextEditingController field(String name) => fields[name]!;

  double? number(String name) {
    final v = double.tryParse(field(name).text.trim().replaceAll(',', '.'));
    return v != null && v.isFinite ? v : null;
  }

  @override
  void initState() {
    super.initState();
    for (final name in [
      'symbol', 'entry', 'stop', 'initialStop', 'target', 'lots', 'positions', 'contractSize', 'risk', 'exit',
      'profit', 'note'
    ]) {
      fields[name] = TextEditingController(text: text(trade[name]));
    }
    if (widget.isNew) calculateRisk();
    if (widget.closing && trade['status'] != 'closed') {
      final hit = trade['hit'];
      final side = direction == 'short' ? 'ask' : 'bid';
      final exit = switch (hit) {
        'tp' => (trade['target'] as num).toDouble(),
        'sl' => (trade['stop'] as num).toDouble(),
        'both' => null,
        _ => quote(widget.prices, text(trade['symbol']), side),
      };
      if (exit != null) field('exit').text = price(exit, trade['digits']);
      calculateProfit();
    }
  }

  @override
  void dispose() {
    for (final c in fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  /// The form's values laid over the saved trade.
  Json current() => {
        ...trade,
        'symbol': field('symbol').text.trim(),
        'direction': direction,
        for (final name in ['entry', 'stop', 'target', 'lots', 'contractSize']) name: number(name) ?? 0,
        'initialStop': number(widget.isNew ? 'stop' : 'initialStop') ?? 0,
        'takenAt': takenAt,
        'positions': number('positions')?.round() ?? 0,
      };

  double? bidOf(String symbol) => quote(widget.prices, symbol);

  /// Dollars lost if the original stop is hit.
  void calculateRisk() {
    final next = current();
    final stop = (next['initialStop'] as num).toDouble();
    final loss = money(next, stop, bidOf);
    field('risk').text = loss == null || stop == 0 ? '' : loss.abs().toStringAsFixed(2);
  }

  void calculateProfit() {
    final exit = number('exit');
    final next = current();
    final profit = exit == null ? null : money(next, exit, bidOf);
    field('profit').text = profit == null ? '' : profit.toStringAsFixed(2);
    result = profit == null ? '' : resultFor(next, exit!, profit);
  }

  Future<void> save() async {
    final next = current()..['note'] = field('note').text;
    final risk = number('risk');
    String? problem;
    if (text(next['symbol']).isEmpty) problem = 'Enter the pair.';
    for (final name in ['entry', 'stop', 'initialStop', 'target', 'lots', 'contractSize']) {
      if ((next[name] as num) <= 0) problem = 'Enter a number above 0 for $name.';
    }
    if ((next['positions'] as int) < 1) problem = 'Enter at least 1 position.';
    final side = sideOf(next);
    if (widget.isNew && problem == null) {
      if (((next['entry'] as num) - (next['stop'] as num)) * side <= 0) problem = 'SL is on the wrong side of the entry.';
      if (((next['target'] as num) - (next['entry'] as num)) * side <= 0) problem = 'TP is on the wrong side of the entry.';
    }
    if (risk == null || risk < 0) problem ??= 'Enter the dollars risked.';
    next['risk'] = risk;
    next['status'] = closed ? 'closed' : 'open';
    if (closed) {
      final exit = number('exit'), profit = number('profit');
      if (exit == null || exit <= 0 || profit == null || result.isEmpty) {
        problem ??= 'Enter the exit price, profit and result.';
      }
      next.addAll({'exit': exit, 'profit': profit, 'result': result});
      next['closedAt'] = closedAt ?? max(DateTime.now().millisecondsSinceEpoch ~/ 1000, takenAt);
    } else {
      for (final name in ['exit', 'profit', 'result', 'closedAt']) {
        next.remove(name);
      }
    }
    if (problem != null) {
      setState(() => error = problem);
      return;
    }
    await Bridge.call('saveTrade', {'json': jsonEncode(next)});
    if (mounted) Navigator.pop(context, true);
  }

  /// A date, then a time, in the phone's zone. Returns UTC seconds.
  Future<int?> pickTime(int seconds) async {
    final from = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
    final date = await showDatePicker(
        context: context, initialDate: from, firstDate: DateTime(2000), lastDate: DateTime(2100));
    if (date == null || !mounted) return null;
    final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(from));
    if (time == null) return null;
    return DateTime(date.year, date.month, date.day, time.hour, time.minute).millisecondsSinceEpoch ~/ 1000;
  }

  Widget moment(String label, int? seconds, void Function(int) changed) {
    final shown = seconds == null
        ? 'Now'
        : when(DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true).toIso8601String());
    return ListTile(
      title: Text(label),
      trailing: Text(shown),
      onTap: () async {
        final next = await pickTime(seconds ?? DateTime.now().millisecondsSinceEpoch ~/ 1000);
        if (next != null && mounted) setState(() => changed(next));
      },
    );
  }

  Future<void> delete() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this trade?'),
        content: const Text('It is removed from your statistics and the database.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
        ],
      ),
    );
    if (yes != true) return;
    await Bridge.call('deleteTrade', {'id': trade['id']});
    if (mounted) Navigator.pop(context, true);
  }

  Widget input(String name, String label, {bool words = false, void Function()? changed}) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: TextField(
          controller: field(name),
          keyboardType: words ? null : const TextInputType.numberWithOptions(decimal: true, signed: true),
          decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
          onChanged: changed == null ? null : (_) => setState(changed),
        ),
      );

  /// A size or price changed: the worked-out dollars follow.
  void recalculate() {
    calculateRisk();
    if (closed) calculateProfit();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Text(widget.isNew ? 'Take trade' : 'Trade'),
          actions: [
            if (!widget.isNew)
              IconButton(tooltip: 'Delete trade', icon: const Icon(Icons.delete_outline), onPressed: delete),
          ],
        ),
        body: ListView(padding: const EdgeInsets.all(12), children: [
          input('symbol', 'Pair', words: true, changed: recalculate),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'long', label: Text('Buy')),
              ButtonSegment(value: 'short', label: Text('Sell')),
            ],
            selected: {direction},
            onSelectionChanged: (v) => setState(() {
              direction = v.first;
              recalculate();
            }),
          ),
          const SizedBox(height: 8),
          input('entry', 'Entry price', changed: recalculate),
          input('stop', 'Stop loss', changed: recalculate),
          if (!widget.isNew) input('initialStop', 'Original stop loss (sets the risk)', changed: recalculate),
          input('target', 'Take profit'),
          input('lots', 'Lot size of each position', changed: recalculate),
          input('positions', 'Number of positions', changed: recalculate),
          input('contractSize', 'Units per lot (gold 100, forex 100000)', changed: recalculate),
          input('risk', 'Dollars risked (change to match Exness)'),
          if (!widget.isNew) moment('Opened', takenAt, (v) => takenAt = v),
          if (!widget.isNew)
            SwitchListTile(
              title: const Text('Trade is closed'),
              value: closed,
              onChanged: (v) => setState(() {
                closed = v;
                if (v) calculateProfit();
              }),
            ),
          if (closed) ...[
            moment('Closed', closedAt, (v) => closedAt = v),
            input('exit', 'Exit price', changed: calculateProfit),
            input('profit', 'Profit in dollars (minus for a loss)', changed: () {
              final exit = number('exit'), profit = number('profit');
              if (exit != null && profit != null) result = resultFor(current(), exit, profit);
            }),
            SegmentedButton<String>(
              emptySelectionAllowed: true,
              segments: const [
                ButtonSegment(value: 'win', label: Text('Win')),
                ButtonSegment(value: 'loss', label: Text('Loss')),
                ButtonSegment(value: 'breakeven', label: Text('Breakeven')),
              ],
              selected: {if (result.isNotEmpty) result},
              onSelectionChanged: (v) => setState(() => result = v.isEmpty ? '' : v.first),
            ),
            const SizedBox(height: 8),
          ],
          input('note', 'Note', words: true),
          if (error != null) Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          FilledButton(onPressed: save, child: Text(widget.isNew ? 'Take trade' : 'Save')),
        ]),
      );
}
