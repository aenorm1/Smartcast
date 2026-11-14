// Handles scanning, connecting and talking to the cast over Bluetooth LE,
// plus a demo mode that simulates a cast with no hardware.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import 'config.dart';
import 'protocol.dart';

enum LinkState { idle, scanning, connecting, connected }

/// A cast found by "Search for cast": a real Bluetooth device, or the mock.
class FoundCast {
  const FoundCast({required this.name, required this.rssi, this.device});

  final String name;
  final int rssi; // signal strength in dBm
  final BluetoothDevice? device; // null = the mock cast

  bool get isMock => device == null;
}

class CastService extends ChangeNotifier {
  LinkState state = LinkState.idle;
  List<FoundCast> found = [];
  BluetoothDevice? device;
  String? error;

  double? skinTemp;
  double? pressure; // pounds; null if the cast doesn't report it
  double? humidity; // % RH inside the cast; null if not reported
  double? elevation; // limb angle in degrees from horizontal; null if not reported
  int? activity; // movement level 0–100; null if not reported
  /// Cooling temperature: the cast cools whenever skin is warmer than this.
  double target = Protocol.defaultTarget;

  /// What the cast is actually doing right now (Off when stopped).
  CastMode mode = CastMode.off;


  CastStatus status = CastStatus.empty;

  bool get running => mode != CastMode.off;

  BluetoothCharacteristic? _tempChar,
      _modeChar,
      _statusChar,
      _targetChar,
      _pressureChar,
      _humidityChar,
      _motionChar;
  final List<StreamSubscription> _subs = [];
  StreamSubscription? _scanSub;
  StreamSubscription? _connSub;

  // ---------- Demo mode (simulated cast, no Bluetooth) ----------

  bool demo = false;
  Timer? _demoTimer;
  int _demoTicks = 0;
  bool _demoCooling = false;

  /// Opens the control screen with a fake cast so the UI can be tried
  /// without hardware. No Bluetooth calls are made.
  void startDemo() {
    _reset();
    demo = true;
    error = null;
    skinTemp = 32.0;
    pressure = 1.5;
    humidity = 58.0;
    elevation = 0.0;
    activity = 5;
    target = Protocol.defaultTarget;
    mode = CastMode.off;
    status = const CastStatus(0, 87);
    state = LinkState.connected;
    _demoTimer = Timer.periodic(const Duration(seconds: 1), (_) => _demoTick());
    notifyListeners();
  }

  // Simulates the behaviour the firmware should have (cooling only):
  // Cool: cool whenever skin is more than `coolBand` above the target, and
  // rest once it is back at the target.
  void _demoTick() {
    const restingSkin = 32.0; // where skin drifts with nothing running
    const step = 0.15; // °C per second while cooling
    var t = skinTemp ?? restingSkin;

    switch (mode) {
      case CastMode.cool:
        if (t > target + Protocol.coolBand) _demoCooling = true;
        if (t <= target) _demoCooling = false;
      case CastMode.off:
        _demoCooling = false;
    }

    t = _demoCooling ? t - step : t + (restingSkin - t) * 0.05;
    t += ((_demoTicks * 7919) % 11 - 5) / 100.0; // small sensor noise
    skinTemp = double.parse(t.toStringAsFixed(1));

    // Pressure wanders gently around its current level.
    final p = (pressure ?? 1.5) + ((_demoTicks * 104729) % 7 - 3) / 100.0;
    pressure = double.parse(p.clamp(0.2, 10.0).toStringAsFixed(2));

    // Humidity wanders a little; it creeps up slowly while resting.
    if (_demoHumidityOverride == null) {
      final h = (humidity ?? 58.0) +
          (_demoCooling ? -0.05 : 0.03) +
          ((_demoTicks * 15485863) % 5 - 2) / 20.0;
      humidity = double.parse(h.clamp(40.0, 80.0).toStringAsFixed(1));
    } else {
      humidity = _demoHumidityOverride;
    }

    // The limb is slowly raised and lowered, as if propped on a pillow.
    final angle = 25 * math.sin(_demoTicks / 25.0);
    final speed = (25 / 25.0 * math.cos(_demoTicks / 25.0)).abs(); // °/s
    elevation = double.parse(angle.toStringAsFixed(1));
    activity = (speed * 30 + (_demoTicks % 4)).round().clamp(0, 100);

    // The real firmware sets this bit whenever the Peltier is on.
    final f = _demoCooling ? status.flags | 0x40 : status.flags & ~0x40;
    status = CastStatus(f, status.battery);

    _demoTicks++;
    if (running && _demoTicks % 20 == 0 && status.battery > 0) {
      status = CastStatus(status.flags, status.battery - 1);
    }
    notifyListeners();
  }

  /// Demo-only code for [simulateFault]: high humidity (not a status flag).
  static const simHighHumidity = 0x100;
  double? _demoHumidityOverride;

  /// Demo only: pretend the cast reported a fault (CastStatus flag bit),
  /// [simHighHumidity], or pass 0 to clear everything.
  void simulateFault(int flag) {
    if (!demo) return;
    if (flag == simHighHumidity) {
      _demoHumidityOverride = 91.0;
      humidity = 91.0;
    } else if (flag == 0) {
      status = CastStatus(0, status.battery);
      pressure = 1.5;
      _demoHumidityOverride = null;
      humidity = 58.0;
    } else {
      status = CastStatus(status.flags | flag, status.battery);
      if (flag == 0x20) pressure = 6.8;
      if (status.shutOff) mode = CastMode.off; // the firmware shuts off on these
    }
    notifyListeners();
  }

  // ---------- Scanning ----------

  Future<void> startScan() async {
    error = null;
    if (useMockCast) {
      // Pretend to search, then "find" the mock cast. No Bluetooth is used.
      found = [];
      state = LinkState.scanning;
      notifyListeners();
      await Future.delayed(const Duration(milliseconds: 1500));
      found = [const FoundCast(name: 'Smartcast (mock)', rssi: -52)];
      notifyListeners();
      await Future.delayed(const Duration(milliseconds: 1000));
      if (state == LinkState.scanning) {
        state = LinkState.idle;
        notifyListeners();
      }
      return;
    }
    if (await FlutterBluePlus.isSupported == false) {
      _fail('Bluetooth LE is not supported on this device.');
      return;
    }
    if (FlutterBluePlus.adapterStateNow != BluetoothAdapterState.on) {
      _fail('Turn Bluetooth on, then try again.');
      return;
    }
    found = [];
    state = LinkState.scanning;
    notifyListeners();

    await _scanSub?.cancel();
    _scanSub = FlutterBluePlus.onScanResults.listen((results) {
      found = [
        for (final r in results)
          FoundCast(
            name: r.device.platformName.isEmpty
                ? 'Smartcast'
                : r.device.platformName,
            rssi: r.rssi,
            device: r.device,
          ),
      ];
      notifyListeners();
    });
    try {
      await FlutterBluePlus.startScan(
        withServices: [Protocol.serviceUuid],
        timeout: const Duration(seconds: 10),
      );
    } catch (e) {
      _fail('Scan failed: $e');
      return;
    }
    await FlutterBluePlus.isScanning.where((s) => s == false).first;
    if (state == LinkState.scanning) {
      state = LinkState.idle;
      notifyListeners();
    }
  }

  // ---------- Connecting ----------

  /// Connect to a cast picked from the search results (real or mock).
  Future<void> connectTo(FoundCast cast) async {
    if (!cast.isMock) return connect(cast.device!);
    // Mock: show "Connecting…" briefly, then start the simulated cast.
    state = LinkState.connecting;
    error = null;
    notifyListeners();
    await Future.delayed(const Duration(milliseconds: 1200));
    startDemo();
  }

  Future<void> connect(BluetoothDevice d) async {
    await FlutterBluePlus.stopScan();
    device = d;
    state = LinkState.connecting;
    error = null;
    notifyListeners();

    try {
      await d.connect(timeout: const Duration(seconds: 10), autoConnect: false);

      await _connSub?.cancel();
      _connSub = d.connectionState.listen((s) {
        if (s == BluetoothConnectionState.disconnected &&
            state == LinkState.connected) {
          // The firmware turns cooling off when the link drops.
          _reset();
          error = 'Connection lost. The cast switches itself off when disconnected.';
          notifyListeners();
        }
      });

      final services = await d.discoverServices();
      final svc = services.firstWhere(
        (s) => s.uuid == Protocol.serviceUuid,
        orElse: () => throw Exception('Smartcast service not found on device'),
      );
      BluetoothCharacteristic? maybe(Guid id) {
        for (final c in svc.characteristics) {
          if (c.uuid == id) return c;
        }
        return null;
      }

      BluetoothCharacteristic find(Guid id) =>
          maybe(id) ?? (throw Exception('Missing characteristic $id'));

      _tempChar = find(Protocol.tempUuid);
      _modeChar = find(Protocol.modeUuid);
      _statusChar = find(Protocol.statusUuid);
      _targetChar = find(Protocol.targetUuid);
      _pressureChar = maybe(Protocol.pressureUuid); // optional
      _humidityChar = maybe(Protocol.humidityUuid); // optional
      _motionChar = maybe(Protocol.motionUuid); // optional

      // Initial values
      skinTemp = Protocol.decodeTemp(await _tempChar!.read());
      final sp = Protocol.decodeTemp(await _targetChar!.read());
      if (!sp.isNaN) {
        target = sp.clamp(Protocol.minTemp, Protocol.maxTemp).toDouble();
      }
      final m = await _modeChar!.read();
      mode = m.isEmpty ? CastMode.off : CastMode.fromByte(m[0]);
      status = CastStatus.decode(await _statusChar!.read());
      if (_pressureChar != null) {
        pressure = Protocol.decodePressure(await _pressureChar!.read());
      }
      if (_humidityChar != null) {
        humidity = Protocol.decodeHumidity(await _humidityChar!.read());
      }
      if (_motionChar != null) {
        _applyMotion(await _motionChar!.read());
      }

      // Live updates
      await _tempChar!.setNotifyValue(true);
      _subs.add(_tempChar!.onValueReceived.listen((v) {
        skinTemp = Protocol.decodeTemp(v);
        notifyListeners();
      }));
      await _statusChar!.setNotifyValue(true);
      _subs.add(_statusChar!.onValueReceived.listen((v) {
        status = CastStatus.decode(v);
        if (status.shutOff) mode = CastMode.off; // firmware has already shut off
        notifyListeners();
      }));
      if (_pressureChar != null) {
        await _pressureChar!.setNotifyValue(true);
        _subs.add(_pressureChar!.onValueReceived.listen((v) {
          pressure = Protocol.decodePressure(v);
          notifyListeners();
        }));
      }
      if (_humidityChar != null) {
        await _humidityChar!.setNotifyValue(true);
        _subs.add(_humidityChar!.onValueReceived.listen((v) {
          humidity = Protocol.decodeHumidity(v);
          notifyListeners();
        }));
      }
      if (_motionChar != null) {
        await _motionChar!.setNotifyValue(true);
        _subs.add(_motionChar!.onValueReceived.listen((v) {
          _applyMotion(v);
          notifyListeners();
        }));
      }

      state = LinkState.connected;
      notifyListeners();
    } catch (e) {
      await d.disconnect();
      _fail('Could not connect: $e');
    }
  }

  Future<void> disconnect() async {
    if (demo) {
      _reset();
      notifyListeners();
      return;
    }
    // Ask the cast to switch off before leaving.
    try {
      await stop();
    } catch (_) {}
    await device?.disconnect();
    _reset();
    notifyListeners();
  }

  // ---------- Commands ----------

  /// Cooling temperature. Takes effect straight away, even while running.
  Future<void> setTarget(double celsius) async {
    target = celsius.clamp(Protocol.minTemp, Protocol.maxTemp).toDouble();
    notifyListeners();
    await _write(_targetChar, Protocol.encodeTemp(target));
  }

  /// Start cooling.
  Future<void> start() async {
    if (status.sensorFault) return;
    if (demo) {
      // Pressing Start again acknowledges an earlier cutoff.
      status = CastStatus(status.flags & ~(0x01 | 0x02 | 0x10), status.battery);
      final t = skinTemp ?? 0;
      _demoCooling = t > target + Protocol.coolBand;
    }
    await _setMode(CastMode.cool);
  }

  /// Immediately switch cooling off.
  Future<void> stop() => _setMode(CastMode.off);

  Future<void> _setMode(CastMode m) async {
    mode = m;
    notifyListeners();
    await _write(_modeChar, [m.code]);
  }

  Future<void> _write(BluetoothCharacteristic? c, List<int> value) async {
    if (c == null) return;
    try {
      await c.write(value, withoutResponse: false);
    } catch (e) {
      error = 'Command failed: $e';
      notifyListeners();
    }
  }

  // ---------- Helpers ----------

  void _applyMotion(List<int> bytes) {
    final (angle, level) = Protocol.decodeMotion(bytes);
    elevation = angle.isNaN ? null : angle;
    activity = level < 0 ? null : level;
  }

  void _fail(String msg) {
    error = msg;
    state = LinkState.idle;
    notifyListeners();
  }

  void _reset() {
    for (final s in _subs) {
      s.cancel();
    }
    _subs.clear();
    _connSub?.cancel();
    _demoTimer?.cancel();
    _demoTimer = null;
    demo = false;
    _demoCooling = false;
    _tempChar = _modeChar = _statusChar = null;
    _targetChar = _pressureChar = _humidityChar = _motionChar = null;
    _demoHumidityOverride = null;
    device = null;
    skinTemp = null;
    pressure = null;
    humidity = null;
    elevation = null;
    activity = null;
    mode = CastMode.off;
    status = CastStatus.empty;
    state = LinkState.idle;
  }

  @override
  void dispose() {
    _scanSub?.cancel();
    _reset();
    super.dispose();
  }
}
