// BLE protocol shared between the app and the cast's firmware
// (Arduino Nano 33 BLE). The firmware MUST use the same UUIDs and byte
// formats (see README.md).

import 'dart:typed_data';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';

class Protocol {
  // Custom 128-bit UUIDs. The firmware must advertise serviceUuid.
  static final serviceUuid = Guid('a1c30001-5c2b-4d7e-9f41-6a2b8d0e7c10');
  static final tempUuid = Guid('a1c30002-5c2b-4d7e-9f41-6a2b8d0e7c10'); // read + notify
  // a1c30003 was the old lower/upper limits characteristic; no longer used.
  static final modeUuid = Guid('a1c30004-5c2b-4d7e-9f41-6a2b8d0e7c10'); // read + write
  static final statusUuid = Guid('a1c30005-5c2b-4d7e-9f41-6a2b8d0e7c10'); // read + notify
  static final targetUuid = Guid('a1c30006-5c2b-4d7e-9f41-6a2b8d0e7c10'); // read + write
  static final pressureUuid = Guid('a1c30007-5c2b-4d7e-9f41-6a2b8d0e7c10'); // read + notify
  static final humidityUuid = Guid('a1c30008-5c2b-4d7e-9f41-6a2b8d0e7c10'); // read + notify
  static final motionUuid = Guid('a1c30009-5c2b-4d7e-9f41-6a2b8d0e7c10'); // read + notify

  /// Humidity at or above this (% RH) shows a moisture warning in the app.
  static const double humidityWarn = 85.0;

  /// Limb angle (degrees from horizontal) beyond which it counts as raised/lowered.
  static const double elevationBand = 15.0;

  // Allowed range for the cooling temperature at the skin, in °C.
  // The firmware enforces the same (or tighter) bounds itself — the app's
  // bounds are a convenience, not the safety layer.
  static const double minTemp = 18.0;
  static const double maxTemp = 35.0;
  static const double defaultTarget = 30.0;
  static const double coolBand = 0.3; // °C above the target before cooling starts

  /// A temperature is a signed 16-bit little-endian integer in tenths of °C
  /// (e.g. 345 = 34.5 °C).
  static double decodeTemp(List<int> bytes) {
    if (bytes.length < 2) return double.nan;
    return ByteData.sublistView(Uint8List.fromList(bytes))
            .getInt16(0, Endian.little) /
        10.0;
  }

  static List<int> encodeTemp(double celsius) {
    final clamped = celsius.clamp(minTemp, maxTemp);
    final data = ByteData(2)..setInt16(0, (clamped * 10).round(), Endian.little);
    return data.buffer.asUint8List();
  }

  /// Pressure is an unsigned 16-bit little-endian integer in hundredths of a
  /// pound (e.g. 152 = 1.52 lb). The sensor's range is about 0.2–10 lb.
  static double decodePressure(List<int> bytes) {
    if (bytes.length < 2) return double.nan;
    return ByteData.sublistView(Uint8List.fromList(bytes))
            .getUint16(0, Endian.little) /
        100.0;
  }

  static List<int> encodePressure(double lb) {
    final data = ByteData(2)
      ..setUint16(0, (lb * 100).round().clamp(0, 65535), Endian.little);
    return data.buffer.asUint8List();
  }

  /// Humidity is an unsigned 16-bit little-endian integer in tenths of % RH
  /// (e.g. 583 = 58.3 %).
  static double decodeHumidity(List<int> bytes) {
    if (bytes.length < 2) return double.nan;
    return ByteData.sublistView(Uint8List.fromList(bytes))
            .getUint16(0, Endian.little) /
        10.0;
  }

  static List<int> encodeHumidity(double percent) {
    final data = ByteData(2)
      ..setUint16(0, (percent * 10).round().clamp(0, 1000), Endian.little);
    return data.buffer.asUint8List();
  }

  /// Motion is 3 bytes: limb angle (int16 LE, tenths of a degree from
  /// horizontal; positive = far end of the cast raised) then movement level
  /// (uint8, 0 = still … 100 = very active).
  static (double, int) decodeMotion(List<int> bytes) {
    if (bytes.length < 3) return (double.nan, -1);
    final bd = ByteData.sublistView(Uint8List.fromList(bytes));
    return (bd.getInt16(0, Endian.little) / 10.0, bd.getUint8(2));
  }

  static List<int> encodeMotion(double degrees, int activity) {
    final data = ByteData(3)
      ..setInt16(0, (degrees.clamp(-90, 90) * 10).round(), Endian.little)
      ..setUint8(2, activity.clamp(0, 100));
    return data.buffer.asUint8List();
  }

  static String elevationLabel(double degrees) {
    if (degrees >= elevationBand) return 'Raised';
    if (degrees <= -elevationBand) return 'Lowered';
    return 'Level';
  }

  static String activityLabel(int level) {
    if (level < 10) return 'Still';
    if (level < 40) return 'Some movement';
    return 'Active';
  }

}

/// The cast can only cool (one MOSFET, no H-bridge).
/// Codes 1 (heat) and 3 (old Maintain) are no longer used.
enum CastMode {
  off(0, 'Off'),
  cool(2, 'Cool'); // cools to the target temperature

  const CastMode(this.code, this.label);
  final int code;
  final String label;

  static CastMode fromByte(int b) =>
      CastMode.values.firstWhere((m) => m.code == b, orElse: () => CastMode.off);
}

/// Status characteristic: byte 0 = fault flags, byte 1 = battery percent.
class CastStatus {
  const CastStatus(this.flags, this.battery);

  static const empty = CastStatus(0, 0);

  final int flags;
  final int battery;

  bool get overTemp => (flags & 0x01) != 0; // too hot (e.g. fan/heatsink failure)
  bool get underTemp => (flags & 0x02) != 0; // firmware cut power: too cold
  bool get sensorFault => (flags & 0x04) != 0; // temperature sensor not responding
  bool get lowBattery => (flags & 0x08) != 0;
  bool get sessionLimit => (flags & 0x10) != 0; // max run time reached, switched off
  bool get pressureHigh => (flags & 0x20) != 0; // pressure above the firmware's alert level
  bool get coolingActive => (flags & 0x40) != 0; // Peltier is on right now (not a fault)

  bool get hasFault => (flags & 0x3F) != 0;

  /// Faults after which the firmware has switched cooling off.
  bool get shutOff => overTemp || underTemp || sensorFault || sessionLimit;

  List<String> get messages => [
        if (overTemp) 'Too hot — the cast switched cooling off. Check the fan and heatsink.',
        if (underTemp) 'Too cold — the cast switched cooling off.',
        if (sensorFault) 'Temperature sensor fault — cooling disabled.',
        if (lowBattery) 'Battery low.',
        if (sessionLimit) 'Session time limit reached — the cast switched itself off.',
        if (pressureHigh)
          'Pressure inside the cast is high — this can be a sign of swelling. '
              'Check the limb and contact a clinician if it persists.',
      ];

  static CastStatus decode(List<int> bytes) => CastStatus(
        bytes.isNotEmpty ? bytes[0] : 0,
        bytes.length > 1 ? bytes[1] : 0,
      );
}
