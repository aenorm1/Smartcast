# Smartcast app

Flutter app (Android + iPhone) that controls a 3D-printed cooling cast over Bluetooth Low Energy.
Target hardware: Arduino Nano 33 BLE, one 5 V Peltier module on a logic-level MOSFET (cooling only),
5 V fan, SHT40 temperature sensor, deformation pressure sensor, Molicel P28A 18650 cell.

## Features
- Scans for casts advertising the Smartcast BLE service and connects
- Live skin-temperature readout (color-coded)
- Patient-friendly overview at the top: green/amber/red summary with a "cast check" beside it showing status words only (no numbers) for pressure, moisture,
  limb position and movement; tap an item for a plain-language explanation of what it means and what to do
- "Cooling now" / "Resting — your skin is warming up naturally" indicator
- "When to get help" section listing warning signs
- Cooling temperature: one target (slider and ±0.5 °C buttons), 18–35 °C; the cast cools whenever skin is warmer than it
- Fault banners (over/under temp, sensor fault, low battery, session limit, high pressure)
- Battery level
- Red STOP button: switches the cast off and locks the rest of the screen; it then becomes a green START button
- Mock cast for testing without hardware: with `useMockCast = true` in `lib/config.dart`, "Search for cast" finds
  "Smartcast (mock)", which connects like a real cast and simulates readings; the bug menu simulates faults
- Sends "Off" before disconnecting

## Everyday use (Windows)
- New version: download the zip to Downloads (don't unzip it), double-click `update.cmd` in the project folder.
- Run in Chrome: double-click `run.cmd`. While it runs, press `R` to restart with new code, `q` to quit.
- Run on an Android phone (needed for real Bluetooth): set `useMockCast = false` in `lib/config.dart`, plug the phone in with USB debugging on, then `flutter run`.

## Bluetooth permissions (first-time setup)

### Android — `android/app/src/main/AndroidManifest.xml`
Add inside `<manifest>`, above `<application>`:
```xml
<uses-permission android:name="android.permission.BLUETOOTH_SCAN"
    android:usesPermissionFlags="neverForLocation" />
<uses-permission android:name="android.permission.BLUETOOTH_CONNECT" />
<uses-permission android:name="android.permission.BLUETOOTH" android:maxSdkVersion="30" />
<uses-permission android:name="android.permission.BLUETOOTH_ADMIN" android:maxSdkVersion="30" />
<uses-permission android:name="android.permission.ACCESS_FINE_LOCATION" android:maxSdkVersion="30" />
```
In `android/app/build.gradle`, set `minSdkVersion 21` or higher.

### iPhone — `ios/Runner/Info.plist` (building for iPhone needs a Mac)
```xml
<key>NSBluetoothAlwaysUsageDescription</key>
<string>Smartcast uses Bluetooth to control your cast's temperature.</string>
```

## Bluetooth spec the firmware must implement

Arduino Nano 33 BLE: use the **ArduinoBLE** library.

Service UUID: `a1c30001-5c2b-4d7e-9f41-6a2b8d0e7c10` (advertise it).
Every characteristic UUID is the same as the service's except the 4th–8th hex digits shown below
(for example skin temp is `a1c30002-5c2b-4d7e-9f41-6a2b8d0e7c10`).

| Characteristic | UUID starts | Properties | Format |
|---|---|---|---|
| Skin temp | `a1c30002` | read, notify | int16 little-endian, tenths of °C (345 = 34.5 °C) |
| Mode | `a1c30004` | read, write | uint8: 0 Off, 2 Cool (1 and 3 are not used) |
| Status | `a1c30005` | read, notify | byte 0 fault flags, byte 1 battery % (0–100) |
| Cooling temperature | `a1c30006` | read, write | int16 LE, tenths of °C |
| Pressure | `a1c30007` | read, notify | uint16 LE, hundredths of a pound (152 = 1.52 lb). Optional: the app hides it if missing |
| Humidity | `a1c30008` | read, notify | uint16 LE, tenths of % RH from the SHT40 (583 = 58.3 %). Optional |
| Motion | `a1c30009` | read, notify | 3 bytes: limb angle int16 LE in tenths of a degree from horizontal (positive = far end of the cast raised, e.g. hand/foot higher than elbow/knee), then movement level uint8 0–100. Optional |

Motion comes from the Nano 33 BLE's built-in IMU (Arduino_LSM9DS1 library, or Arduino_BMI270_BMM150 on Rev2 boards).
- Angle: tilt of the cast's long axis from the accelerometer; pick the axis to match how the board is mounted in the cast, and smooth over ~1 s.
- Movement level: e.g. average gyroscope magnitude over the last few seconds, scaled so resting ≈ 0–10 and steady movement ≈ 40+.

Fault flags (status byte 0):
| Bit | Meaning | Firmware action |
|---|---|---|
| `0x01` | too hot | switch cooling off |
| `0x02` | too cold | switch cooling off |
| `0x04` | temperature sensor fault | switch cooling off |
| `0x08` | low battery | warn only |
| `0x10` | session time limit reached | switch cooling off |
| `0x20` | pressure above alert level | warn only |
| `0x40` | Peltier is on right now | not a fault — lets the app show "Cooling now" vs "Resting" |

Send skin temp, status, pressure, humidity and motion notifications about once a second.

Behaviour (the cast can only cool):
- **Cool:** Peltier on when skin is more than 0.3 °C above the cooling temperature, off once skin is back down to it.
- **Off:** Peltier off (sent by the app's STOP button). The fan can keep running briefly to clear heat from the hot side.
- Run the fan whenever the Peltier runs.

## Safety rules the firmware must enforce (not the app)
The app's temperature range is for convenience only. A bug, an old app version or another BLE tool could send anything, so the cast itself must:
- Clamp the received cooling temperature to 18–35 °C and ignore malformed values.
- Cut power and set the matching flag if skin drops below ~15 °C or rises above ~41 °C.
- Treat a missing or non-responding SHT40 as a sensor fault and switch off.
- Switch to Off when the Bluetooth connection drops.
- Use a watchdog and a maximum session time (e.g. 20–30 min), then switch off.
- Cap Peltier PWM so its current stays within 1.5 A (5 V across its 2.5 Ω is ~2 A at full duty), e.g. max ~70–75% duty.
- Hardware, independent of the microcontroller: thermal cutoff at the skin side in series with the Peltier, battery protection board and fuse, flyback diode across the fan, MOSFET gate pull-downs.
- Nano 33 BLE pins accept 3.3 V max: scale the pressure sensor and battery-voltage readings so they never exceed 3.3 V.
- The Peltier's hot side needs a heatsink of at least its own size (30 × 30 mm) with the fan across it, and must never touch skin.

## App icon
- Source art: `assets/icon/icon.svg` (editable), rendered to `assets/icon/icon.png` (1024 × 1024) and
  `assets/icon/icon_foreground.png` (Android adaptive-icon foreground, transparent background).
- `update.cmd` runs `dart run flutter_launcher_icons`, which creates every iPhone, Android and web size from these,
  and sets the name under the icon to "Smartcast".
