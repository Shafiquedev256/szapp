import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import 'data/bridge.dart';
import 'data/models.dart';
import 'ui/alerts.dart';
import 'ui/chart.dart';
import 'ui/checklist.dart';
import 'ui/home.dart';
import 'ui/login.dart';
import 'ui/pairs.dart';
import 'ui/price_alarms.dart';
import 'ui/replay.dart';
import 'ui/settings.dart';
import 'ui/setup.dart';
import 'ui/trades.dart';
import 'ui/zones.dart';

void main() => runApp(const App());

class App extends StatelessWidget {
  const App({super.key});

  static ThemeData theme(Brightness brightness) => ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF1D4E89), brightness: brightness),
      );

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Structure & Zones',
        theme: theme(Brightness.light),
        darkTheme: theme(Brightness.dark),
        home: const Shell(),
      );
}

class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  Json? state;
  int tab = 0;
  Timer? timer;
  bool offeredSetup = false;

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
    final next = await Bridge.map('state');
    if (!mounted) return;
    setState(() => state = next);
    final open = next['open'] as String?;
    if (open != null && next['signedIn'] == true) {
      // An alert tapped on the ringing page.
      final a = jsonDecode(open) as Json;
      openChart(
        context,
        pairId: text(a['pairId']),
        symbol: text(a['symbol']),
        tf: a['type'] == 'CONFIRMATION' ? 'M15' : text(a['timeframe']),
      );
    }
    if (next['signedIn'] == true && next['setupDone'] != true && !offeredSetup) {
      offeredSetup = true;
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SetupScreen()));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = state;
    if (s == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (s['signedIn'] != true) return LoginScreen(onDone: refresh);
    const titles = ['Home', 'Alerts', 'Zones', 'Pairs', 'Settings'];
    final ringing = s['ringing'] as int? ?? 0;
    return Scaffold(
      appBar: AppBar(title: Text(titles[tab]), actions: [
        IconButton(
          tooltip: 'Live chart',
          icon: const Icon(Icons.candlestick_chart),
          onPressed: () => Navigator.of(context)
              .push(MaterialPageRoute<void>(builder: (_) => const ChartScreen())),
        ),
        IconButton(
          tooltip: 'Trades',
          icon: const Icon(Icons.receipt_long),
          onPressed: () => Navigator.of(context)
              .push(MaterialPageRoute<void>(builder: (_) => const TradesScreen())),
        ),
        IconButton(
          tooltip: 'Bar replay (offline)',
          icon: const Icon(Icons.history),
          onPressed: () => openReplay(context),
        ),
        IconButton(
          tooltip: 'Pairs without zones',
          icon: const Icon(Icons.checklist),
          onPressed: () => Navigator.of(context)
              .push(MaterialPageRoute<void>(builder: (_) => const ChecklistScreen())),
        ),
        IconButton(
          tooltip: 'Price alarms',
          icon: const Icon(Icons.add_alarm),
          onPressed: () => Navigator.of(context)
              .push(MaterialPageRoute<void>(builder: (_) => const PriceAlarmsScreen())),
        ),
      ]),
      body: Column(children: [
        if (ringing > 0)
          MaterialBanner(
            content: Text(ringing == 1 ? '1 alert is ringing' : '$ringing alerts are ringing'),
            actions: [
              FilledButton(onPressed: () => Bridge.call('stopAlarm'), child: Text(ringing == 1 ? 'Stop' : 'Stop all')),
            ],
          ),
        Expanded(
          child: switch (tab) {
            0 => HomeScreen(state: s, refreshState: refresh),
            1 => const AlertsScreen(),
            2 => const ZonesScreen(),
            3 => const PairsScreen(),
            _ => SettingsScreen(state: s, refreshState: refresh),
          },
        ),
      ]),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: (i) => setState(() => tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), label: 'Home'),
          NavigationDestination(icon: Icon(Icons.notifications_outlined), label: 'Alerts'),
          NavigationDestination(icon: Icon(Icons.layers_outlined), label: 'Zones'),
          NavigationDestination(icon: Icon(Icons.currency_exchange), label: 'Pairs'),
          NavigationDestination(icon: Icon(Icons.settings_outlined), label: 'Settings'),
        ],
      ),
    );
  }
}
