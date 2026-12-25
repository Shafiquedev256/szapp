import 'package:flutter/material.dart';

import '../data/bridge.dart';
import '../data/models.dart';

/// Requests and re-checks everything the alarm needs to ring reliably.
class SetupScreen extends StatefulWidget {
  const SetupScreen({super.key});

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> with WidgetsBindingObserver {
  Json status = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) check();
  }

  Future<void> check() async {
    final next = await Bridge.map('permissions');
    if (mounted) setState(() => status = next);
  }

  static String autostartHelp(String maker) {
    final m = maker.toLowerCase();
    if (m.contains('tecno') || m.contains('infinix') || m.contains('itel')) {
      return 'Phone Master > Toolbox > Auto-start management: allow S&Z Alarm. '
          'Then in Battery settings set it to "No restrictions", and lock it in recent apps.';
    }
    if (m.contains('xiaomi') || m.contains('redmi') || m.contains('poco')) {
      return 'Settings > Apps > S&Z Alarm: turn on Autostart, set Battery saver to "No restrictions", '
          'and in Other permissions allow "Show on Lock screen".';
    }
    if (m.contains('oppo') || m.contains('realme')) {
      return 'Settings > Apps > S&Z Alarm > Battery usage: allow auto launch and background activity.';
    }
    if (m.contains('samsung')) {
      return 'Settings > Apps > S&Z Alarm > Battery: Unrestricted. '
          'Also keep it out of "Sleeping apps" and "Deep sleeping apps".';
    }
    return 'In your phone settings, allow S&Z Alarm to auto-start and run in the background.';
  }

  Widget item(String name, String title, String help) {
    final ok = status[name] == true;
    return Card(
      child: ListTile(
        leading: Icon(ok ? Icons.check_circle : Icons.error_outline),
        title: Text(title),
        subtitle: Text(help),
        trailing: TextButton(
          onPressed: () => Bridge.call('openPermission', {'name': name}),
          child: Text(ok ? 'Review' : 'Allow'),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Phone setup')),
        body: ListView(padding: const EdgeInsets.all(12), children: [
          item('notifications', 'Notifications', 'Needed for the alarm and warnings.'),
          item('fullScreen', 'Full-screen alerts', 'Shows the ringing page over the lock screen.'),
          item('battery', 'Ignore battery optimisation', 'Keeps checks running while locked.'),
          item('autostart', 'Autostart (check by hand)', autostartHelp(text(status['maker']))),
          const Padding(
            padding: EdgeInsets.all(8),
            child: Text('Also turn your alarm volume up, then run Test alarm from Settings.'),
          ),
          FilledButton(
            onPressed: () async {
              await Bridge.call('save', {'setupDone': true});
              if (context.mounted) Navigator.of(context).pop();
            },
            child: const Text('Done'),
          ),
        ]),
      );
}
