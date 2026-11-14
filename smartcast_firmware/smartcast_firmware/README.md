# Smartcast firmware

Firmware for the **Arduino Nano 33 BLE Rev2** in the Smartcast electronics module. It talks to the Smartcast phone app over Bluetooth LE and controls the Peltier cooling.

## Which parts need firmware?

**Only the Arduino Nano 33 BLE Rev2.** It is the only programmable part in the final design.

| Part | Needs firmware? | How the Nano uses it |
|---|---|---|
| Arduino Nano 33 BLE Rev2 | **Yes, this sketch** | Bluetooth, control, safety |
| Adafruit SHT40 (temp + humidity) | No | Read over I²C (A4/A5) |
| Alpha MF01A FSR (pressure) | No | Analog voltage on A0 |
| DRV8838 H-bridge (Peltier) | No | Pins D3 (ENABLE), D4 (PHASE), D5 (nSLEEP) |
| IRLB8721 MOSFET + fan | No | PWM on D6 |
| Built-in IMU (BMI270/BMM150) | No | Read by the sketch |
| Pololu regulator, Adafruit charger, 18650 cell | No | Power only |
| HM-10 (earlier lists only) | Not used | The Nano has Bluetooth built in |

## Setup (Arduino IDE)

1. **Boards Manager:** install **Arduino Mbed OS Nano Boards**. Select **Arduino Nano 33 BLE**; the Rev2 uses the same board entry.
2. **Library Manager:** install **ArduinoBLE**, **Adafruit SHT4x Library** (it also installs Adafruit BusIO and Adafruit Unified Sensor) and **Arduino_BMI270_BMM150**.
   - On an *original* (non-Rev2) Nano 33 BLE, install **Arduino_LSM9DS1** instead and change the IMU `#include` line at the top of the sketch.
3. Open `smartcast_firmware.ino`, then click **Verify** and **Upload**.
   - If the upload can't find the board, double-tap the reset button and try again.
4. Open the **Serial Monitor** at 115200 baud. A status line prints every 2 seconds.

## Bench test first (no Peltier power)

At the top of the sketch, set `#define ENABLE_THERMAL_OUTPUT 0` and upload. The Peltier and fan then never switch on, so you can safely check:

- [ ] The app (with `useMockCast = false`) finds **"Smartcast"** and connects.
- [ ] Skin temperature, moisture and pressure update about once a second.
- [ ] Pressing the FSR raises the pressure reading.
- [ ] Tilting the board changes limb position, and shaking it changes movement.
- [ ] Changing the cooling temperature in the app shows `target=` changing in the Serial Monitor.
- [ ] Unplugging the SHT40 shows the app's "Temperature sensor fault" banner within about 3 seconds, and START is disabled.

Then set `ENABLE_THERMAL_OUTPUT` back to `1`. **Test the cooling on a water bottle or the bench, not on skin:**

- [ ] After START COOLING, the fan runs and the Peltier's **skin side gets cold**. If it gets *warm*, swap the two Peltier wires on the DRV8838 OUT1/OUT2 terminals. Don't change PHASE in code.
- [ ] Cooling switches off once the temperature reaches the target, and comes back on 0.3 °C above it.
- [ ] STOP switches the Peltier off immediately, and the fan stops about 30 seconds later.
- [ ] Closing the app or turning off the phone's Bluetooth switches cooling off.
- [ ] Warming the SHT40 above 41 °C (by hand or with a hair dryer at a distance) cuts power and shows "Too hot".

## Testing without any hardware

### 1. Check that it compiles for the real board (2 minutes)
Install the board package and libraries from **Setup**, open the sketch, and click **Verify** (✓) in the Arduino IDE.
No Nano needs to be plugged in. This catches typos and library problems on the real Nano 33 BLE toolchain.

### 2. Run the firmware on your computer (`test_on_computer/`)
`firmware_test.cpp` runs the real firmware code against pretend hardware. It plays the phone app (Start, Stop,
temperature changes, disconnecting) and the sensors (skin temperature, pressure, tilt), and checks 42 behaviours:
power-up state, the thermostat, the 70 % power cap, the fan run-on, clamping bad values, never heating, STOP and
disconnect, too hot / too cold, sensor failure, the 30-minute limit, the pressure warning, and limb position/movement.

- **Windows:** install a C++ compiler once: install **MSYS2** (msys2.org), open "MSYS2 UCRT64", run
  `pacman -S mingw-w64-ucrt-x86_64-gcc`, and add `C:\msys64\ucrt64\bin` to your PATH. Then double-click
  `test_on_computer\run_tests.cmd`.
- **Mac:** run `xcode-select --install` once, then in Terminal: `bash test_on_computer/run_tests.command`.

Every line should say **PASS**, ending with `42 passed, 0 failed`. Run it again after every change to the sketch.

Limits: the pretend libraries behave like the real ones but are not them, so this checks the firmware's *logic*;
step 1 checks it builds for the board, and the real Bluetooth link needs a Nano.

### 3. Later, with just a bare Nano (no prototype)
Set `#define SIMULATE_SENSORS 1` and `#define ENABLE_THERMAL_OUTPUT 0`, upload, and connect with the app
(`useMockCast = false`). The Nano fakes skin temperature, moisture and pressure; the fake temperature drops while
"cooling", and the Nano's orange LED shows when the Peltier would be on. Tilt the board to see limb position change.
Set both back before using real sensors.

## How it matches the app

| App feature | Firmware behavior |
|---|---|
| START COOLING / STOP | Mode 2 = cool, 0 = off. Any other value means off. |
| Cooling temperature, 18–35 °C | Clamped to 18–35 °C, whatever is sent. Cools when skin is more than 0.3 °C above the target and stops at the target. |
| Skin temperature, moisture | SHT40, sent once a second |
| Pressure in cast | FSR in pounds; "High" after 1 minute at 1.5 lb above the wearer's own first-minute baseline |
| Limb position, movement | IMU tilt along the cast and average rotation speed |
| "Cooling now" / "Resting" | Status bit 0x40 is set while the Peltier is powered |
| Battery % | Shown only once battery sensing is wired (see below). Otherwise the app hides it. |

## Safety built in (enforced on the Nano, not just the app)

- **Outputs start off** at every power-up and reset.
- **Cooling stops** when the phone disconnects, on STOP, and after **30 minutes** of cooling (flag "Session time limit").
- **Skin above 41 °C or below 15 °C** cuts power, and a warning is shown until the next START.
- **SHT40 not responding** means no cooling ("sensor fault"). It never cools blind.
- **Peltier power is capped at 70%** with a soft start. 5 V across the 2.5 Ω Peltier is about 2 A at full power.
- **A watchdog** resets the board (outputs off) if the code ever freezes for 4 seconds.
- **Heating is never used.** PHASE always stays LOW, because the app is cooling-only.

## Settings to adjust

All settings are near the top of the sketch.

- **FSR calibration, required.** The current `FSR_LB_PER_MICROSIEMENS` is a placeholder. To calibrate:
  1. Place known weights (for example 1, 2, 5 and 10 lb) on the sensor.
  2. Note the Serial Monitor's `lb=` value for each.
  3. Scale the constant so the readings match the weights. FSRs are only roughly linear, so expect ±10–20%.
- **`CAST_AXIS` / `CAST_AXIS_SIGN`:** set these to match how the Nano is mounted, so that raising the hand reads as positive.
- **`MAX_SESSION_MS`, `SKIN_MAX_C`, `SKIN_MIN_C`, `MAX_PELTIER_DUTY`:** change these only after bench testing.

## Hardware notes for the electrical team

1. **DRV8838 current.** The DRV8838 is rated for about **1.8 A**, but the Peltier draws about **2 A** whenever PWM is on. The 70% cap lowers the *average*, not the peak in each pulse. If the driver gets hot or its overcurrent protection keeps tripping, add a small power resistor in series with the Peltier (around 0.5 Ω, 2 W+), or move to a higher-current driver.
2. **Battery % (optional).** Wire a 100 kΩ + 100 kΩ divider: battery + → 100k → **A1** → 100k → GND. Then set `#define USE_BATTERY_SENSE 1`. This keeps A1 under 3.3 V.
3. **Hardware thermal cutoff.** The pin guide has none. A thermal fuse or bimetal switch (around 42–43 °C) in series with the Peltier supply protects the skin even if the Nano or the MOSFET/driver fails "on". Software can't cover a hardware failure.
4. **18650 protection.** Use a protected cell or add a 1-cell protection board and a fuse.
5. **Detachable module.** When the module is clicked off, the Nano is no longer connected to the sensors, Peltier or fan. Make sure the connector can't short when the shell is wet.
6. **Regulator.** The pin guide lists the Pololu **U3V40F5**, while the parts list has the **S13V25F5**. Either works for 5 V from a single cell. Use whichever you bought, and check that it holds 5 V (above the Nano's 4.5 V VIN minimum) when the Peltier switches on.
