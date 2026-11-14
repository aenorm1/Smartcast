import 'package:flutter_test/flutter_test.dart';
import 'package:smartcast/protocol.dart';

void main() {
  test('temperature round-trips', () {
    expect(Protocol.decodeTemp(Protocol.encodeTemp(34.5)), 34.5);
  });

  test('cooling temperature is clamped to the allowed range', () {
    expect(Protocol.decodeTemp(Protocol.encodeTemp(55)), Protocol.maxTemp);
    expect(Protocol.decodeTemp(Protocol.encodeTemp(5)), Protocol.minTemp);
  });

  test('status flags decode', () {
    final s = CastStatus.decode([0x05, 80]);
    expect(s.overTemp, true);
    expect(s.sensorFault, true);
    expect(s.battery, 80);
  });

  test('pressure round-trips', () {
    expect(Protocol.decodePressure(Protocol.encodePressure(1.52)), 1.52);
  });

  test('high-pressure flag is a warning, not a shut-off', () {
    final s = CastStatus.decode([0x20, 50]);
    expect(s.pressureHigh, true);
    expect(s.shutOff, false);
  });

  test('humidity round-trips', () {
    expect(Protocol.decodeHumidity(Protocol.encodeHumidity(58.3)), 58.3);
  });

  test('motion round-trips, including negative angles', () {
    final (angle, level) =
        Protocol.decodeMotion(Protocol.encodeMotion(-22.5, 37));
    expect(angle, -22.5);
    expect(level, 37);
    expect(Protocol.elevationLabel(angle), 'Lowered');
    expect(Protocol.activityLabel(level), 'Some movement');
  });

  test('cooling-active bit is not treated as a fault', () {
    final s = CastStatus.decode([0x40, 90]);
    expect(s.coolingActive, true);
    expect(s.hasFault, false);
  });

  test('only Off and Cool modes are accepted', () {
    expect(CastMode.fromByte(2), CastMode.cool);
    expect(CastMode.fromByte(1), CastMode.off); // old heat code
    expect(CastMode.fromByte(3), CastMode.off); // old Maintain code
  });
}
