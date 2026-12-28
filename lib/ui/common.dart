import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/models.dart';

Color tone(BuildContext context, bool up) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  if (up) return dark ? const Color(0xFF4ADE80) : const Color(0xFF15803D);
  return dark ? const Color(0xFFF87171) : const Color(0xFFB91C1C);
}

String errorText(Object? e) => e is PlatformException ? (e.message ?? 'Something went wrong.') : '$e';

/// Loading, error, empty and pull-to-refresh for every list screen.
class Loader<T> extends StatefulWidget {
  const Loader({super.key, required this.load, required this.build, this.empty = 'Nothing here yet.'});

  final Future<T> Function() load;
  final List<Widget> Function(BuildContext context, T data, VoidCallback reload) build;
  final String empty;

  @override
  State<Loader<T>> createState() => _LoaderState<T>();
}

class _LoaderState<T> extends State<Loader<T>> {
  late Future<T> future = widget.load();

  Future<void> reload() async {
    if (!mounted) return;
    final next = widget.load();
    setState(() {
      future = next;
    });
    try {
      await next;
    } catch (_) {
      // Shown by the builder below.
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<T>(
        future: future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          var children = snap.hasError ? <Widget>[] : widget.build(context, snap.data as T, reload);
          if (children.isEmpty) {
            children = [
              Padding(
                padding: const EdgeInsets.all(32),
                child: Column(children: [
                  Text(snap.hasError ? errorText(snap.error) : widget.empty, textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  OutlinedButton(onPressed: reload, child: const Text('Try again')),
                ]),
              ),
            ];
          }
          return RefreshIndicator(
            onRefresh: reload,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(12),
              children: children,
            ),
          );
        },
      );
}

class AlertCard extends StatelessWidget {
  const AlertCard(this.alert, {super.key, this.onTap});

  final Json alert;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final up = isUp(alert['direction']);
    final unread = alert['read'] != true;
    return Card(
      child: ListTile(
        onTap: onTap,
        leading: Icon(up ? Icons.trending_up : Icons.trending_down, color: tone(context, up)),
        title: Text(
          '${text(alert['symbol'])}  ${text(alert['type']).replaceAll('_', ' ')}',
          style: TextStyle(fontWeight: unread ? FontWeight.bold : FontWeight.normal),
        ),
        subtitle: Text(
          '${text(alert['direction'])} · ${text(alert['timeframe'])} · '
          '${price(alert['price'], alert['digits'])}\n'
          '${when(alert['receivedAt'])}${alert['late'] == true ? ' · late' : ''}'
          '${alert['local'] == true ? ' · on this phone' : ''}',
        ),
        isThreeLine: true,
        trailing: unread ? const Icon(Icons.circle, size: 10, semanticLabel: 'Unread') : null,
      ),
    );
  }
}

/// A row of single-choice chips; the empty value means "All".
class Choices extends StatelessWidget {
  const Choices(this.label, this.options, this.value, this.onChanged, {super.key});

  final String label;
  final Map<String, String> options;
  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(children: [
          for (final e in {'': 'All $label', ...options}.entries)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(label: Text(e.value), selected: value == e.key, onSelected: (_) => onChanged(e.key)),
            ),
        ]),
      );
}
