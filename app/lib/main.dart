import 'package:flutter/material.dart';

import 'cast_service.dart';
import 'config.dart';
import 'protocol.dart';

void main() => runApp(const SmartcastApp());

class SmartcastApp extends StatefulWidget {
  const SmartcastApp({super.key});

  @override
  State<SmartcastApp> createState() => _SmartcastAppState();
}

class _SmartcastAppState extends State<SmartcastApp> {
  final service = CastService();

  @override
  void dispose() {
    service.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Smartcast',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: Colors.teal, useMaterial3: true),
      darkTheme: ThemeData(
          colorSchemeSeed: Colors.teal,
          brightness: Brightness.dark,
          useMaterial3: true),
      home: ListenableBuilder(
        listenable: service,
        builder: (context, _) => service.state == LinkState.connected
            ? ControlScreen(service: service)
            : ConnectScreen(service: service),
      ),
    );
  }
}

// ======================= Connect screen =======================

class ConnectScreen extends StatelessWidget {
  const ConnectScreen({super.key, required this.service});
  final CastService service;

  @override
  Widget build(BuildContext context) {
    final busy = service.state == LinkState.scanning ||
        service.state == LinkState.connecting;
    return Scaffold(
      appBar: AppBar(title: const Text('Connect to your cast')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (service.error != null)
              Card(
                color: Theme.of(context).colorScheme.errorContainer,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(service.error!),
                ),
              ),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: busy ? null : service.startScan,
              icon: const Icon(Icons.bluetooth_searching),
              label: Text(service.state == LinkState.scanning
                  ? 'Searching…'
                  : service.state == LinkState.connecting
                      ? 'Connecting…'
                      : 'Search for cast'),
            ),
            const SizedBox(height: 16),
            Expanded(
              child: service.found.isEmpty
                  ? Center(
                      child: Text(
                        useMockCast
                            ? 'Mock mode is on: searching finds a simulated '
                                'cast. Turn it off in lib/config.dart to use '
                                'a real cast.'
                            : 'Power on the cast and keep the phone nearby.',
                        textAlign: TextAlign.center,
                      ),
                    )
                  : ListView(
                      children: [
                        for (final r in service.found)
                          ListTile(
                            leading: Icon(r.isMock
                                ? Icons.science_outlined
                                : Icons.healing),
                            title: Text(r.name),
                            subtitle: Text(r.isMock
                                ? 'Simulated cast for testing'
                                : 'Signal ${r.rssi} dBm'),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: busy ? null : () => service.connectTo(r),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

// ======================= Control screen =======================

/// Traffic-light level used for patient-facing checks.
enum Level { good, check, alert, info }

class Reading {
  const Reading({
    required this.icon,
    required this.title,
    required this.level,
    required this.statusText,
    required this.meaning,
  });

  final IconData icon;
  final String title;
  final Level level;
  final String statusText; // the status word(s) shown on the tile
  final String meaning; // plain-language "what this means / what to do"
}

Color levelColor(Level l) => switch (l) {
      Level.good => Colors.green,
      Level.check => Colors.orange,
      Level.alert => Colors.red,
      Level.info => Colors.blueGrey,
    };

class ControlScreen extends StatefulWidget {
  const ControlScreen({super.key, required this.service});
  final CastService service;

  @override
  State<ControlScreen> createState() => _ControlScreenState();
}

class _ControlScreenState extends State<ControlScreen> {
  double? _dragTarget; // slider value while dragging; sent on release

  CastService get s => widget.service;

  // ---------- Plain-language interpretation ----------

  (String, Color) _tempWords(double? t) {
    if (t == null || t.isNaN) return ('No reading', Colors.grey);
    if (t < 20) return ('Cold', Colors.blue.shade700);
    if (t < 26) return ('Cool', Colors.blue);
    if (t < 34) return ('Comfortable', Colors.green);
    if (t < 38) return ('Warm', Colors.orange);
    return ('Hot', Colors.red);
  }

  List<Reading> _readings() {
    final list = <Reading>[];

    final p = s.pressure;
    if (p != null && !p.isNaN) {
      list.add(s.status.pressureHigh
          ? Reading(
              icon: Icons.compress,
              title: 'Pressure',
              level: Level.alert,
              statusText: 'High',
              meaning: 'This can be a sign of swelling. Raise your limb above '
                  'your heart. If it stays high, or the cast feels tight or '
                  'painful, contact your care team.',
            )
          : Reading(
              icon: Icons.compress,
              title: 'Pressure',
              level: Level.good,
              statusText: 'Normal',
              meaning: 'No sign of extra pressure from swelling.',
            ));
    }

    final h = s.humidity;
    if (h != null && !h.isNaN) {
      if (h >= Protocol.humidityWarn) {
        list.add(Reading(
          icon: Icons.water_drop,
          title: 'Moisture',
          level: Level.alert,
          statusText: 'Very damp',
          meaning: 'Skin that stays damp can get sore or irritated. Keep the '
              'cast dry and out of heat. If it stays damp or itches badly, '
              'contact your care team.',
        ));
      } else if (h >= 70) {
        list.add(Reading(
          icon: Icons.water_drop,
          title: 'Moisture',
          level: Level.check,
          statusText: 'A bit damp',
          meaning: 'Slightly sweaty. Try to stay cool and keep the cast dry.',
        ));
      } else {
        list.add(Reading(
          icon: Icons.water_drop_outlined,
          title: 'Moisture',
          level: Level.good,
          statusText: 'Dry',
          meaning: 'Your skin under the cast is staying dry.',
        ));
      }
    }

    final e = s.elevation;
    if (e != null && !e.isNaN) {
      final label = Protocol.elevationLabel(e);
      list.add(Reading(
        icon: label == 'Raised'
            ? Icons.trending_up
            : label == 'Lowered'
                ? Icons.trending_down
                : Icons.trending_flat,
        title: 'Limb position',
        level: label == 'Raised' ? Level.good : Level.info,
        statusText: label,
        meaning: switch (label) {
          'Raised' => 'Raising your limb helps reduce swelling.',
          'Lowered' => 'Your limb is hanging down. If it feels swollen or '
              'throbs, prop it up on a pillow above your heart.',
          _ => 'Your limb is level. Propping it up a little more can help '
              'with swelling.',
        },
      ));
    }

    final a = s.activity;
    if (a != null) {
      final label = Protocol.activityLabel(a);
      list.add(Reading(
        icon: Icons.directions_walk,
        title: 'Movement',
        level: Level.info,
        statusText: label,
        meaning: label == 'Active'
            ? 'You are moving the limb a lot. Follow your care team\'s advice '
                'about how much to use it.'
            : 'Gently wiggling your fingers or toes now and then helps '
                'circulation, unless told otherwise.',
      ));
    }

    return list;
  }

  /// Overall summary from faults and readings.
  (Level, String, String) _summary(List<Reading> readings) {
    final st = s.status;
    if (st.overTemp || st.underTemp || st.sensorFault) {
      return (
        Level.alert,
        'Cooling stopped for safety',
        'See the message below. If anything feels wrong, take the cast\'s '
            'cooling off and contact your care team.'
      );
    }
    final alerts = readings.where((r) => r.level == Level.alert).toList();
    if (alerts.isNotEmpty) {
      return (
        Level.alert,
        'Something needs your attention',
        alerts.map((r) => '${r.title}: ${r.statusText.toLowerCase()}').join(' · ')
      );
    }
    final checks = readings.where((r) => r.level == Level.check).toList();
    if (checks.isNotEmpty || st.lowBattery || st.sessionLimit) {
      return (
        Level.check,
        'Mostly fine — keep an eye on it',
        [
          ...checks.map((r) => '${r.title}: ${r.statusText.toLowerCase()}'),
          if (st.lowBattery) 'Battery low',
          if (st.sessionLimit) 'Session time limit reached',
        ].join(' · ')
      );
    }
    return (
      Level.good,
      'All looks normal',
      'No warning signs from your cast right now.'
    );
  }

  // ---------- UI ----------

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final temp = s.skinTemp;
    final target = _dragTarget ?? s.target;
    final locked = !s.running; // stopped → controls are locked
    final canStart = !s.status.sensorFault;
    final readings = _readings();
    final (sumLevel, sumTitle, sumDetail) = _summary(readings);
    final (tempWord, tempColor) = _tempWords(temp);

    final String activityLine;
    if (!s.running) {
      activityLine = 'Cooling is off';
    } else if (s.status.coolingActive) {
      activityLine = 'Cooling now';
    } else {
      activityLine = 'Resting — your skin is warming up naturally';
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(s.demo
            ? 'Smartcast (mock)'
            : s.device?.platformName.isNotEmpty == true
                ? s.device!.platformName
                : 'Smartcast'),
        actions: [
          if (s.demo)
            PopupMenuButton<int>(
              tooltip: 'Simulate a problem',
              icon: const Icon(Icons.bug_report_outlined),
              onSelected: s.simulateFault,
              itemBuilder: (_) => const [
                PopupMenuItem(value: 0x01, child: Text('Simulate: too hot')),
                PopupMenuItem(value: 0x02, child: Text('Simulate: too cold')),
                PopupMenuItem(value: 0x04, child: Text('Simulate: sensor fault')),
                PopupMenuItem(value: 0x08, child: Text('Simulate: low battery')),
                PopupMenuItem(value: 0x10, child: Text('Simulate: time limit')),
                PopupMenuItem(value: 0x20, child: Text('Simulate: high pressure')),
                PopupMenuItem(
                    value: CastService.simHighHumidity,
                    child: Text('Simulate: very damp')),
                PopupMenuItem(value: 0, child: Text('Clear everything')),
              ],
            ),
          if (s.status.battery > 0)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Row(children: [
                Icon(s.status.lowBattery
                    ? Icons.battery_alert
                    : Icons.battery_std),
                Text('${s.status.battery}%'),
              ]),
            ),
          IconButton(
            tooltip: 'Disconnect',
            icon: const Icon(Icons.link_off),
            onPressed: s.disconnect,
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                // ---- Overall summary, with the cast check to its right ----
                _TopStatus(
                  summary: _SummaryCard(
                      level: sumLevel, title: sumTitle, detail: sumDetail),
                  readings: readings,
                ),
                if (readings.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      'Tap a cast check item to see what it means.',
                      textAlign: TextAlign.right,
                      style: text.bodySmall,
                    ),
                  ),
                const SizedBox(height: 8),

                // ---- Fault messages from the cast ----
                for (final msg in s.status.messages)
                  // (the pressure warning is shown in its own reading card)
                  if (!(msg.startsWith('Pressure') && s.pressure != null))
                    Card(
                      color: scheme.errorContainer,
                      child: ListTile(
                        leading: const Icon(Icons.warning_amber),
                        title: Text(msg),
                      ),
                    ),
                if (s.error != null)
                  Card(
                    color: scheme.errorContainer,
                    child: ListTile(title: Text(s.error!)),
                  ),

                // ---- Skin temperature ----
                Card(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 20),
                    child: Column(children: [
                      const Text('Skin temperature under cast'),
                      const SizedBox(height: 4),
                      Text(
                        temp == null || temp.isNaN
                            ? '--.- °C'
                            : '${temp.toStringAsFixed(1)} °C',
                        style: text.displayMedium?.copyWith(
                            color: tempColor, fontWeight: FontWeight.bold),
                      ),
                      Text(tempWord,
                          style: text.titleMedium?.copyWith(color: tempColor)),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            s.running && s.status.coolingActive
                                ? Icons.ac_unit
                                : Icons.pause_circle_outline,
                            size: 18,
                            color: scheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 6),
                          Flexible(child: Text(activityLine)),
                        ],
                      ),
                    ]),
                  ),
                ),

                // ---- Cooling controls (locked while stopped) ----
                const SizedBox(height: 16),
                Text('Cooling', style: text.titleMedium),
                if (locked)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text('Press START COOLING to change this.',
                        style: text.bodySmall),
                  ),
                const SizedBox(height: 8),
                IgnorePointer(
                  ignoring: locked,
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 200),
                    opacity: locked ? 0.4 : 1.0,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _LimitBox(
                          label: 'Cooling temperature',
                          value: target,
                          color: Colors.blue,
                          onMinus: () => s.setTarget(s.target - 0.5),
                          onPlus: () => s.setTarget(s.target + 0.5),
                        ),
                        Slider(
                          min: Protocol.minTemp,
                          max: Protocol.maxTemp,
                          divisions:
                              ((Protocol.maxTemp - Protocol.minTemp) * 2).round(),
                          value: target,
                          label: '${target.toStringAsFixed(1)} °C',
                          onChanged: (v) => setState(() => _dragTarget = v),
                          onChangeEnd: (v) {
                            setState(() => _dragTarget = null);
                            s.setTarget(v);
                          },
                        ),
                        Text(
                          'Cools whenever your skin gets more than '
                          '${Protocol.coolBand.toStringAsFixed(1)} °C warmer '
                          'than this, and rests once it is back at this '
                          'temperature. The cast can only cool, so a setting '
                          'above your current skin temperature has no effect.',
                          style: text.bodySmall,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Allowed ${Protocol.minTemp.toStringAsFixed(0)}–'
                          '${Protocol.maxTemp.toStringAsFixed(0)} °C. The cast '
                          'also enforces its own safety limits.',
                          style: text.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ),

                // ---- When to get help ----
                const SizedBox(height: 16),
                Card(
                  child: ExpansionTile(
                    leading: const Icon(Icons.local_hospital_outlined,
                        color: Colors.red),
                    title: const Text('When to get help'),
                    childrenPadding:
                        const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    expandedCrossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Stop cooling and contact your care team straight away '
                        '— or get urgent care — if you notice:',
                      ),
                      const SizedBox(height: 8),
                      for (final sign in const [
                        'Pain that keeps getting worse, or isn\'t helped by '
                            'raising your limb',
                        'Numbness, tingling or pins and needles',
                        'Fingers or toes that look pale, blue or grey, or feel '
                            'cold',
                        'Not being able to move your fingers or toes',
                        'The cast feeling much tighter, or new swelling '
                            'beyond the cast',
                        'A burning or stinging feeling, a bad smell, or '
                            'fluid coming from the cast',
                      ])
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('•  '),
                              Expanded(child: Text(sign)),
                            ],
                          ),
                        ),
                      const SizedBox(height: 8),
                      Text(
                        'Trust how your limb feels over the numbers in this '
                        'app.',
                        style: text.bodyMedium
                            ?.copyWith(fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'This app shows information from your cast\'s sensors. It is '
                  'not a medical device and can\'t diagnose problems.',
                  textAlign: TextAlign.center,
                  style: text.bodySmall,
                ),
              ],
            ),
          ),

          // ---------- Stop / Start (always usable) ----------
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: SizedBox(
                width: double.infinity,
                height: 64,
                child: s.running
                    ? FilledButton.icon(
                        style: FilledButton.styleFrom(
                            backgroundColor: Colors.red,
                            foregroundColor: Colors.white),
                        onPressed: s.stop,
                        icon: const Icon(Icons.stop_circle, size: 32),
                        label: const Text('STOP',
                            style: TextStyle(fontSize: 20)),
                      )
                    : FilledButton.icon(
                        style: FilledButton.styleFrom(
                            backgroundColor: Colors.green,
                            foregroundColor: Colors.white),
                        onPressed: canStart ? s.start : null,
                        icon: const Icon(Icons.play_circle, size: 32),
                        label: const Text('START COOLING',
                            style: TextStyle(fontSize: 20)),
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Summary card on the left, cast-check tiles on the right.
/// On very narrow screens the tiles drop below the summary instead.
class _TopStatus extends StatelessWidget {
  const _TopStatus({required this.summary, required this.readings});

  final Widget summary;
  final List<Reading> readings;

  @override
  Widget build(BuildContext context) {
    if (readings.isEmpty) return summary;
    final tiles = Column(
      mainAxisSize: MainAxisSize.min,
      children: [for (final r in readings) _CheckTile(reading: r)],
    );
    return LayoutBuilder(builder: (context, box) {
      if (box.maxWidth < 330) {
        return Column(children: [summary, const SizedBox(height: 4), tiles]);
      }
      return IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: summary),
            const SizedBox(width: 4),
            Expanded(child: tiles),
          ],
        ),
      );
    });
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard(
      {required this.level, required this.title, required this.detail});

  final Level level;
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = levelColor(level);
    final icon = switch (level) {
      Level.good => Icons.check_circle,
      Level.check => Icons.info,
      Level.alert => Icons.error,
      Level.info => Icons.info_outline,
    };
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      color: c.withValues(alpha: 0.12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: c, width: 1.5),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: c, size: 40),
            const SizedBox(height: 6),
            Text(title,
                textAlign: TextAlign.center,
                style:
                    text.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
            const SizedBox(height: 4),
            Text(detail, textAlign: TextAlign.center, style: text.bodySmall),
          ],
        ),
      ),
    );
  }
}

/// One cast-check item: name and status only. Tap for what it means.
class _CheckTile extends StatelessWidget {
  const _CheckTile({required this.reading});
  final Reading reading;

  void _explain(BuildContext context) {
    final c = levelColor(reading.level);
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Icon(reading.icon, color: c),
                const SizedBox(width: 8),
                Text('${reading.title}: ${reading.statusText}',
                    style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                        color: c, fontWeight: FontWeight.bold)),
              ]),
              const SizedBox(height: 12),
              Text(reading.meaning),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = levelColor(reading.level);
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 2),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => _explain(context),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(
            children: [
              Icon(reading.icon, color: c, size: 20),
              const SizedBox(width: 6),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(reading.title, style: text.labelSmall),
                    Text(reading.statusText,
                        overflow: TextOverflow.ellipsis,
                        style: text.labelLarge?.copyWith(
                            color: c, fontWeight: FontWeight.bold)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LimitBox extends StatelessWidget {
  const _LimitBox({
    required this.label,
    required this.value,
    required this.color,
    required this.onMinus,
    required this.onPlus,
  });

  final String label;
  final double value;
  final Color color;
  final VoidCallback? onMinus;
  final VoidCallback? onPlus;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
        child: Column(children: [
          Text(label, style: TextStyle(color: color)),
          Text('${value.toStringAsFixed(1)} °C',
              style: Theme.of(context).textTheme.titleLarge),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                icon: const Icon(Icons.remove),
                onPressed: value <= Protocol.minTemp ? null : onMinus,
              ),
              IconButton(
                icon: const Icon(Icons.add),
                onPressed: value >= Protocol.maxTemp ? null : onPlus,
              ),
            ],
          ),
        ]),
      ),
    );
  }
}
