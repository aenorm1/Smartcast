# Smartcast

A 3D-printed PETG cast with built-in cooling that the patient controls from a phone app.
A detachable electronics module measures skin temperature, moisture, pressure and limb position, and cools the
skin with a Peltier module to the temperature the patient sets.

> **Confidential.** This repository is private and is shared for evaluation only. It contains unpublished work
> that may be the subject of a patent application. Please don't copy, share or reuse any part of it.

## What's in this repository

| Folder | What it is | Runs on |
|---|---|---|
| [`app/`](app) | Smartcast phone app (Flutter) | Android and iPhone; also Chrome, with a mock cast for testing |
| [`firmware/`](firmware) | Firmware for the cast's electronics module (Arduino) | Arduino Nano 33 BLE Rev2 |

Each folder has its own README with setup steps and details.

## How it works

```
 Phone app  ──Bluetooth LE──►  Arduino Nano 33 BLE Rev2  ──►  DRV8838 driver ──► Peltier (cools the skin)
 (app/)                         (firmware/)                ──►  MOSFET ──► fan (cools the Peltier's hot side)
                                       ▲
                SHT40 temperature + humidity · FSR pressure sensor · built-in IMU (tilt, movement)
```

1. The patient opens the app and taps **Search for cast**.
2. They set a **cooling temperature** (18–35 °C) and tap **START COOLING**.
3. The firmware switches the Peltier on whenever skin is more than 0.3 °C above that target and off when it gets
   back down, and runs the fan to carry the heat away.
4. About once a second, the cast reports skin temperature, moisture, pressure, limb position, movement and battery.
   The app turns these into plain words such as "Normal" or "Check", plus warnings when something needs attention.

## Hardware

- Arduino Nano 33 BLE Rev2 (Bluetooth and control)
- 5 V Peltier module (2.5 Ω) driven by a DRV8838 H-bridge
- 5 V fan switched by an IRLB8721 MOSFET
- Adafruit SHT40 temperature and humidity sensor
- Alpha MF01A force-sensitive resistor (pressure)
- Molicel P28A 18650 cell, Adafruit charger, Pololu 5 V regulator
- Detachable electronics module, so it can be reused when the 3D-printed shell is replaced

## Safety

Safety is enforced by the firmware on the cast, not by the app, so a phone bug or lost connection can't cause harm:

- outputs off at power-up and whenever the phone disconnects
- target temperature clamped to 18–35 °C, whatever is sent
- cooling cut off if skin goes above 41 °C or below 15 °C, or if the temperature sensor stops responding
- 30-minute session limit
- Peltier power capped at 70 % with a soft start
- hardware watchdog
- heating is never used

A hardware thermal cut-off and battery protection are recommended on top of this. See the firmware README.

## Try it without hardware

- **App:** with `useMockCast = true` in `app/lib/config.dart`, the app connects to a simulated cast in Chrome.
  On Windows, double-click `app/run.cmd`. Details are in [`app/README.md`](app/README.md).
- **Firmware:** `firmware/test_on_computer/` runs the real firmware code on a computer against simulated sensors
  and checks 42 behaviours, including the thermostat and every safety rule. Details are in
  [`firmware/README.md`](firmware/README.md).

## Project status

Working prototype software:
- the app is complete with a mock-cast mode
- the firmware passes all 42 computer tests

Next steps are bench testing on the assembled module and calibrating the pressure sensor.

---
Copyright © 2026 the Smartcast team. All rights reserved. No license is granted to copy, modify or distribute this
software or the design it describes.
