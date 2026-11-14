/*
  Smartcast firmware
  Board: Arduino Nano 33 BLE Rev2   (Tools > Board > Arduino Mbed OS Nano Boards > Arduino Nano 33 BLE)

  Talks to the Smartcast phone app over Bluetooth LE and controls the cooling.
  Wiring follows the team's "Pin-by-Pin Connection Guide":
    D3  -> DRV8838 ENABLE   (PWM: Peltier power)
    D4  -> DRV8838 PHASE    (LOW = cooling; this firmware never sets it HIGH)
    D5  -> DRV8838 nSLEEP   (HIGH = driver on)
    D6  -> IRLB8721 gate    (PWM: fan)
    A0  -> FSR + 10 kOhm pull-down (pressure)
    A4/A5 (SDA/SCL) -> SHT40 temperature + humidity
    Built-in IMU (BMI270/BMM150 on Rev2) -> limb position + movement

  Required libraries (Tools > Manage Libraries):
    ArduinoBLE, Adafruit SHT4x Library, Arduino_BMI270_BMM150

  Everything the app relies on (UUIDs, byte formats, flags, limits) is in the
  "MUST MATCH THE APP" section. Change those only together with the app.
*/

#include <ArduinoBLE.h>
#include <Wire.h>
#include <Adafruit_SHT4x.h>

// ============================================================================
// Build options
// ============================================================================
#ifndef ENABLE_THERMAL_OUTPUT
#define ENABLE_THERMAL_OUTPUT 1   // 0 = never power the Peltier or fan (bench-test BLE + sensors safely)
#endif
#ifndef SIMULATE_SENSORS
#define SIMULATE_SENSORS      0   // 1 = no SHT40/FSR needed: fake readings that respond to cooling (bare-Nano test)
#endif
#ifndef USE_IMU
#define USE_IMU               1   // 0 = no limb position / movement
#endif
#ifndef USE_BATTERY_SENSE
#define USE_BATTERY_SENSE     0   // 1 = once a battery voltage divider is wired to A1 (see README)
#endif
#ifndef DEBUG_SERIAL
#define DEBUG_SERIAL          1   // 1 = print status to the Serial Monitor every 2 s
#endif

// The built-in LED is on whenever the Peltier is (or, with outputs disabled, would be) powered.

#if USE_IMU
  #include <Arduino_BMI270_BMM150.h>   // Nano 33 BLE Rev2. (Original Nano 33 BLE: use <Arduino_LSM9DS1.h>)
#endif

// ============================================================================
// Pins (team's pin-by-pin guide)
// ============================================================================
const int PIN_PELTIER_EN = 3;    // DRV8838 ENABLE (PWM)
const int PIN_PELTIER_PH = 4;    // DRV8838 PHASE  (LOW = cooling)
const int PIN_DRV_SLEEP  = 5;    // DRV8838 nSLEEP (HIGH = enabled)
const int PIN_FAN        = 6;    // IRLB8721 MOSFET gate (PWM)
const int PIN_FSR        = A0;   // FSR to 3.3 V, 10 k to GND
const int PIN_BATTERY    = A1;   // optional: battery + -> 100k -> A1 -> 100k -> GND

// ============================================================================
// MUST MATCH THE APP (lib/protocol.dart)
// ============================================================================
#define SC_UUID(n) "a1c3000" n "-5c2b-4d7e-9f41-6a2b8d0e7c10"

const uint8_t MODE_OFF  = 0;
const uint8_t MODE_COOL = 2;     // 1, 3 and 4 are not used

const uint8_t FLAG_OVER_TEMP     = 0x01;  // too hot: cooling switched off
const uint8_t FLAG_UNDER_TEMP    = 0x02;  // too cold: cooling switched off
const uint8_t FLAG_SENSOR_FAULT  = 0x04;  // temperature sensor not responding
const uint8_t FLAG_LOW_BATTERY   = 0x08;  // warning only
const uint8_t FLAG_SESSION_LIMIT = 0x10;  // max run time reached: switched off
const uint8_t FLAG_PRESSURE_HIGH = 0x20;  // warning only (possible swelling)
const uint8_t FLAG_COOLING_NOW   = 0x40;  // Peltier is on right now (not a fault)

const float MIN_TARGET_C     = 18.0f;    // app slider range
const float MAX_TARGET_C     = 35.0f;
const float DEFAULT_TARGET_C = 30.0f;
const float COOL_BAND_C      = 0.3f;     // start cooling when skin > target + 0.3 °C; stop at target

// ============================================================================
// Safety settings (enforced here, whatever the app sends)
// ============================================================================
const float SKIN_MAX_C               = 41.0f;   // above: cut power, FLAG_OVER_TEMP
const float SKIN_MIN_C               = 15.0f;   // below: cut power, FLAG_UNDER_TEMP
const unsigned long MAX_SESSION_MS   = 30UL * 60UL * 1000UL;  // 30 min of cooling, then off
const float MAX_PELTIER_DUTY         = 0.70f;   // caps average Peltier current (5 V / 2.5 ohm = 2 A at 100 %)
const float DUTY_RAMP_PER_STEP       = 0.05f;   // soft start: +5 % every 100 ms
const unsigned long FAN_RUNON_MS     = 30000;   // keep fan on 30 s after the Peltier stops
const int   SENSOR_FAIL_LIMIT        = 3;       // failed SHT40 reads in a row -> sensor fault
const uint32_t WATCHDOG_SECONDS      = 4;       // reset (outputs off) if the code hangs

// Pressure alert: compared with the wearer's own baseline
const unsigned long PRESSURE_BASELINE_MS = 60000;  // average over the first minute after power-up
const float PRESSURE_ALERT_RISE_LB       = 1.5f;   // alert when this much above baseline...
const unsigned long PRESSURE_ALERT_HOLD_MS = 60000; // ...for a full minute

// FSR calibration: CALIBRATE WITH KNOWN WEIGHTS (see README). Placeholder values.
const float FSR_VCC                 = 3.3f;
const float FSR_PULLDOWN_OHMS       = 10000.0f;
const float FSR_LB_PER_MICROSIEMENS = 0.02f;   // pounds per microsiemens of FSR conductance
const float FSR_MIN_VOLTS           = 0.05f;   // below this: no contact (0 lb)

// IMU: which accelerometer axis runs along the cast, and which way is "toward the hand"
const int   CAST_AXIS      = 0;      // 0 = X, 1 = Y, 2 = Z
const float CAST_AXIS_SIGN = 1.0f;   // flip to -1 if "raised" reads as "lowered"
const float ACTIVITY_PER_DPS = 1.0f; // movement level = average rotation speed (deg/s) x this

// Battery (only with USE_BATTERY_SENSE)
const float BATTERY_DIVIDER  = 2.0f;   // 100k/100k
const float BATTERY_EMPTY_V  = 3.3f;
const float BATTERY_FULL_V   = 4.2f;
const int   BATTERY_LOW_PCT  = 15;

// ============================================================================
// Bluetooth service + characteristics
// ============================================================================
BLEService        castService(SC_UUID("1"));
BLECharacteristic tempChar    (SC_UUID("2"), BLERead | BLENotify, 2);  // int16 LE, 0.1 °C
BLECharacteristic modeChar    (SC_UUID("4"), BLERead | BLEWrite,  1);  // uint8
BLECharacteristic statusChar  (SC_UUID("5"), BLERead | BLENotify, 2);  // flags, battery %
BLECharacteristic targetChar  (SC_UUID("6"), BLERead | BLEWrite,  2);  // int16 LE, 0.1 °C
BLECharacteristic pressureChar(SC_UUID("7"), BLERead | BLENotify, 2);  // uint16 LE, 0.01 lb
BLECharacteristic humidityChar(SC_UUID("8"), BLERead | BLENotify, 2);  // uint16 LE, 0.1 % RH
BLECharacteristic motionChar  (SC_UUID("9"), BLERead | BLENotify, 3);  // int16 LE 0.1°, uint8 0-100

// ============================================================================
// State
// ============================================================================
Adafruit_SHT4x sht4;
bool shtPresent = false;

uint8_t mode = MODE_OFF;
float targetC = DEFAULT_TARGET_C;
uint8_t latched = 0;            // OVER_TEMP | UNDER_TEMP | SESSION_LIMIT (cleared by the next Start)

float skinC = NAN;
float humidityPct = NAN;
bool  sensorOk = false;
int   sensorFails = 0;

float pressureLb = 0.0f;
float pressureBaseline = -1.0f;
double baselineSum = 0; unsigned long baselineCount = 0;
bool  pressureHigh = false;
unsigned long pressureAboveSince = 0;

float limbAngle = 0.0f;
float gyroAvgDps = 0.0f;
bool  imuOk = false;

int  batteryPct = 0;            // 0 = unknown: the app hides the battery icon
bool lowBattery = false;

bool  coolingOn = false;        // thermostat decision
float duty = 0.0f;              // actual Peltier duty 0..1
unsigned long sessionStart = 0;
unsigned long fanUntil = 0;

unsigned long tControl = 0, tSensors = 0, tPressure = 0, tPublish = 0, tDebug = 0;

// ============================================================================
// Little-endian helpers
// ============================================================================
void putI16(uint8_t* b, int16_t v)  { b[0] = (uint8_t)(v & 0xFF); b[1] = (uint8_t)((v >> 8) & 0xFF); }
void putU16(uint8_t* b, uint16_t v) { b[0] = (uint8_t)(v & 0xFF); b[1] = (uint8_t)(v >> 8); }
int16_t getI16(const uint8_t* b)    { return (int16_t)((uint16_t)b[0] | ((uint16_t)b[1] << 8)); }

// ============================================================================
// Outputs
// ============================================================================
void outputsOff() {
  analogWrite(PIN_PELTIER_EN, 0);
  digitalWrite(PIN_PELTIER_PH, LOW);
  digitalWrite(PIN_DRV_SLEEP, LOW);
  duty = 0.0f;
}

void applyOutputs(bool wantPeltier) {
  const unsigned long now = millis();
  if (wantPeltier) {
    duty = min(MAX_PELTIER_DUTY, duty + DUTY_RAMP_PER_STEP);   // soft start
    fanUntil = now + FAN_RUNON_MS;
  } else {
    duty = 0.0f;                                                // off immediately, no ramp
  }
  const bool fanOn = wantPeltier || (long)(fanUntil - now) > 0;
#if ENABLE_THERMAL_OUTPUT
  if (duty > 0.0f) {
    digitalWrite(PIN_PELTIER_PH, LOW);                          // cooling direction only
    digitalWrite(PIN_DRV_SLEEP, HIGH);
    analogWrite(PIN_PELTIER_EN, (int)(duty * 255.0f + 0.5f));
  } else {
    analogWrite(PIN_PELTIER_EN, 0);
    digitalWrite(PIN_PELTIER_PH, LOW);
    digitalWrite(PIN_DRV_SLEEP, LOW);
  }
  analogWrite(PIN_FAN, fanOn ? 255 : 0);
#else
  (void)fanOn;
  analogWrite(PIN_PELTIER_EN, 0);
  digitalWrite(PIN_DRV_SLEEP, LOW);
  analogWrite(PIN_FAN, 0);
#endif
  digitalWrite(LED_BUILTIN, duty > 0.0f ? HIGH : LOW);
}

// ============================================================================
// Mode changes
// ============================================================================
void publishMode() { uint8_t m = mode; modeChar.writeValue(&m, 1); }

void switchOff() {
  mode = MODE_OFF;
  coolingOn = false;
  applyOutputs(false);
  publishMode();
}

void startCooling() {
  latched &= ~(FLAG_OVER_TEMP | FLAG_UNDER_TEMP | FLAG_SESSION_LIMIT);   // pressing Start acknowledges
  if (!sensorOk) { switchOff(); return; }                                  // never cool blind
  mode = MODE_COOL;
  sessionStart = millis();
  coolingOn = skinC > targetC + COOL_BAND_C;
  publishMode();
}

// ============================================================================
// Bluetooth events
// ============================================================================
void onModeWritten(BLEDevice, BLECharacteristic c) {
  if (c.valueLength() < 1) return;
  const uint8_t m = c.value()[0];
  if (m == MODE_COOL) startCooling(); else switchOff();   // anything else, including 1/3/4, means off
}

void onTargetWritten(BLEDevice, BLECharacteristic c) {
  if (c.valueLength() >= 2) {
    const float t = getI16(c.value()) / 10.0f;
    if (!isnan(t)) targetC = constrain(t, MIN_TARGET_C, MAX_TARGET_C);
  }
  uint8_t b[2]; putI16(b, (int16_t)lroundf(targetC * 10.0f));
  targetChar.writeValue(b, 2);                              // echo the value actually in use
}

void onDisconnected(BLEDevice) {
  switchOff();                                              // never keep cooling without the app
  BLE.advertise();
}

// ============================================================================
// Sensors
// ============================================================================
#if SIMULATE_SENSORS
float simSkin = 33.0f;   // fake skin: cools while the Peltier is on, drifts back to 33 °C otherwise
#endif

void readSkinSensor() {
#if SIMULATE_SENSORS
  if (duty > 0.0f) simSkin -= 0.25f * (duty / MAX_PELTIER_DUTY);
  else             simSkin += (33.0f - simSkin) * 0.05f;
  skinC = simSkin;
  humidityPct = 55.0f + 3.0f * sinf(millis() / 20000.0f);
  sensorFails = 0; sensorOk = true;
  return;
#endif
  sensors_event_t hum, temp;
  bool ok = shtPresent && sht4.getEvent(&hum, &temp);
  if (ok) {
    const float t = temp.temperature, h = hum.relative_humidity;
    ok = !isnan(t) && !isnan(h) && t > -10.0f && t < 70.0f && h >= 0.0f && h <= 100.0f;
    if (ok) { skinC = t; humidityPct = h; }
  }
  if (ok) { sensorFails = 0; sensorOk = true; }
  else if (++sensorFails >= SENSOR_FAIL_LIMIT) { sensorOk = false; }
}

void readPressure() {
  long sum = 0;
  for (int i = 0; i < 8; i++) sum += analogRead(PIN_FSR);
  const float v = (sum / 8.0f) * FSR_VCC / 4095.0f;
  float lb = 0.0f;
#if SIMULATE_SENSORS
  (void)v;
  lb = 1.5f + 0.1f * sinf(millis() / 7000.0f);
  pressureLb = lb;
  if (false)
#endif
  if (v > FSR_MIN_VOLTS && v < FSR_VCC - 0.01f) {
    const float rFsr = FSR_PULLDOWN_OHMS * (FSR_VCC - v) / v;     // ohms
    lb = (1.0e6f / rFsr) * FSR_LB_PER_MICROSIEMENS;
  } else if (v >= FSR_VCC - 0.01f) {
    lb = 10.0f;                                                    // sensor's top of range
  }
  pressureLb = 0.8f * pressureLb + 0.2f * constrain(lb, 0.0f, 10.0f);

  const unsigned long now = millis();
  if (pressureBaseline < 0) {                                     // learn the wearer's normal
    baselineSum += pressureLb; baselineCount++;
    if (now > PRESSURE_BASELINE_MS && baselineCount > 0) pressureBaseline = baselineSum / baselineCount;
    return;
  }
  const float limit = pressureBaseline + PRESSURE_ALERT_RISE_LB;
  if (pressureLb > limit) {
    if (pressureAboveSince == 0) pressureAboveSince = now;
    if (now - pressureAboveSince >= PRESSURE_ALERT_HOLD_MS) pressureHigh = true;
  } else {
    pressureAboveSince = 0;
    if (pressureLb < pressureBaseline + PRESSURE_ALERT_RISE_LB * 0.7f) pressureHigh = false;
  }
}

void readImu() {
#if USE_IMU
  if (!imuOk) return;
  float a[3], g[3];
  if (IMU.accelerationAvailable() && IMU.readAcceleration(a[0], a[1], a[2])) {
    const float along = a[CAST_AXIS] * CAST_AXIS_SIGN;
    const float o1 = a[(CAST_AXIS + 1) % 3], o2 = a[(CAST_AXIS + 2) % 3];
    const float angle = atan2f(along, sqrtf(o1 * o1 + o2 * o2)) * 180.0f / PI;
    limbAngle = 0.9f * limbAngle + 0.1f * angle;
  }
  if (IMU.gyroscopeAvailable() && IMU.readGyroscope(g[0], g[1], g[2])) {
    const float dps = sqrtf(g[0] * g[0] + g[1] * g[1] + g[2] * g[2]);
    gyroAvgDps = 0.98f * gyroAvgDps + 0.02f * dps;
  }
#endif
}

void readBattery() {
#if USE_BATTERY_SENSE
  const float v = analogRead(PIN_BATTERY) * 3.3f / 4095.0f * BATTERY_DIVIDER;
  const float pct = (v - BATTERY_EMPTY_V) / (BATTERY_FULL_V - BATTERY_EMPTY_V) * 100.0f;
  batteryPct = constrain((int)lroundf(pct), 1, 100);
  lowBattery = batteryPct <= BATTERY_LOW_PCT;
#endif
}

// ============================================================================
// Thermostat + safety (every 100 ms)
// ============================================================================
void controlStep() {
  bool wantPeltier = false;
  if (mode == MODE_COOL) {
    const unsigned long now = millis();
    if (!sensorOk)                           { switchOff(); }                                  // FLAG_SENSOR_FAULT shows via sensorOk
    else if (skinC > SKIN_MAX_C)             { latched |= FLAG_OVER_TEMP;     switchOff(); }
    else if (skinC < SKIN_MIN_C)             { latched |= FLAG_UNDER_TEMP;    switchOff(); }
    else if (now - sessionStart > MAX_SESSION_MS) { latched |= FLAG_SESSION_LIMIT; switchOff(); }
    else {
      if (skinC > targetC + COOL_BAND_C) coolingOn = true;
      else if (skinC <= targetC)         coolingOn = false;
      wantPeltier = coolingOn;
    }
  }
  applyOutputs(wantPeltier);
}

// ============================================================================
// Publish to the app (every 1 s)
// ============================================================================
uint8_t currentFlags() {
  uint8_t f = latched;
  if (!sensorOk)    f |= FLAG_SENSOR_FAULT;
  if (lowBattery)   f |= FLAG_LOW_BATTERY;
  if (pressureHigh) f |= FLAG_PRESSURE_HIGH;
  if (duty > 0.0f)  f |= FLAG_COOLING_NOW;
  return f;
}

void publishAll() {
  uint8_t b[3];
  putI16(b, isnan(skinC) ? 0 : (int16_t)lroundf(skinC * 10.0f));                  tempChar.writeValue(b, 2);
  b[0] = currentFlags(); b[1] = (uint8_t)batteryPct;                              statusChar.writeValue(b, 2);
  putU16(b, (uint16_t)lroundf(constrain(pressureLb, 0.0f, 600.0f) * 100.0f));     pressureChar.writeValue(b, 2);
  putU16(b, isnan(humidityPct) ? 0 : (uint16_t)lroundf(humidityPct * 10.0f));     humidityChar.writeValue(b, 2);
#if USE_IMU
  if (imuOk) {
    putI16(b, (int16_t)lroundf(constrain(limbAngle, -90.0f, 90.0f) * 10.0f));
    b[2] = (uint8_t)constrain((int)lroundf(gyroAvgDps * ACTIVITY_PER_DPS), 0, 100);
    motionChar.writeValue(b, 3);
  }
#endif
}

// ============================================================================
// Watchdog (nRF52840): if loop() stops running, the board resets and boots with outputs off
// ============================================================================
void watchdogStart() {
  NRF_WDT->CONFIG = (WDT_CONFIG_SLEEP_Run << WDT_CONFIG_SLEEP_Pos) | (WDT_CONFIG_HALT_Pause << WDT_CONFIG_HALT_Pos);
  NRF_WDT->CRV = WATCHDOG_SECONDS * 32768UL;
  NRF_WDT->RREN = WDT_RREN_RR0_Enabled << WDT_RREN_RR0_Pos;
  NRF_WDT->TASKS_START = 1;
}
void watchdogFeed() { NRF_WDT->RR[0] = WDT_RR_RR_Reload; }

// ============================================================================
// Setup + loop
// ============================================================================
void setup() {
  // Outputs safe before anything else
  pinMode(PIN_PELTIER_EN, OUTPUT); pinMode(PIN_PELTIER_PH, OUTPUT);
  pinMode(PIN_DRV_SLEEP, OUTPUT);  pinMode(PIN_FAN, OUTPUT);
  pinMode(LED_BUILTIN, OUTPUT);
  outputsOff(); analogWrite(PIN_FAN, 0); digitalWrite(LED_BUILTIN, LOW);

  analogReadResolution(12);
#if DEBUG_SERIAL
  Serial.begin(115200);              // does not wait for a computer
#endif

  Wire.begin();
  shtPresent = sht4.begin(&Wire);
  if (shtPresent) { sht4.setPrecision(SHT4X_HIGH_PRECISION); sht4.setHeater(SHT4X_NO_HEATER); }
  for (int i = 0; i < SENSOR_FAIL_LIMIT && !sensorOk; i++) readSkinSensor();

#if USE_IMU
  imuOk = IMU.begin();
#endif

  if (!BLE.begin()) {
    // No Bluetooth: stay safely off and blink the LED
    pinMode(LED_BUILTIN, OUTPUT);
    while (true) { digitalWrite(LED_BUILTIN, !digitalRead(LED_BUILTIN)); delay(200); }
  }
  BLE.setLocalName("Smartcast");
  BLE.setDeviceName("Smartcast");
  BLE.setAdvertisedService(castService);
  castService.addCharacteristic(tempChar);
  castService.addCharacteristic(modeChar);
  castService.addCharacteristic(statusChar);
  castService.addCharacteristic(targetChar);
  castService.addCharacteristic(pressureChar);
  castService.addCharacteristic(humidityChar);
#if USE_IMU
  if (imuOk) castService.addCharacteristic(motionChar);   // the app hides limb position/movement if absent
#endif
  BLE.addService(castService);

  modeChar.setEventHandler(BLEWritten, onModeWritten);
  targetChar.setEventHandler(BLEWritten, onTargetWritten);
  BLE.setEventHandler(BLEDisconnected, onDisconnected);

  // Initial values so the app's first reads are valid
  publishMode();
  { uint8_t b[2]; putI16(b, (int16_t)lroundf(targetC * 10.0f)); targetChar.writeValue(b, 2); }
  readPressure(); readBattery(); publishAll();

  BLE.advertise();
  watchdogStart();
}

void loop() {
  watchdogFeed();
  BLE.poll();

  const unsigned long now = millis();
  readImu();
  if (now - tSensors  >= 1000) { tSensors  = now; readSkinSensor(); readBattery(); }
  if (now - tPressure >= 100)  { tPressure = now; readPressure(); }
  if (now - tControl  >= 100)  { tControl  = now; controlStep(); }
  if (now - tPublish  >= 1000) { tPublish  = now; publishAll(); }

#if DEBUG_SERIAL
  if (now - tDebug >= 2000) {
    tDebug = now;
    Serial.print("mode=");      Serial.print(mode);
    Serial.print(" skin=");     Serial.print(skinC, 1);
    Serial.print("C target=");  Serial.print(targetC, 1);
    Serial.print(" duty=");     Serial.print(duty, 2);
    Serial.print(" RH=");       Serial.print(humidityPct, 1);
    Serial.print(" lb=");       Serial.print(pressureLb, 2);
    Serial.print(" base=");     Serial.print(pressureBaseline, 2);
    Serial.print(" angle=");    Serial.print(limbAngle, 1);
    Serial.print(" move=");     Serial.print(gyroAvgDps, 1);
    Serial.print(" flags=0x");  Serial.println(currentFlags(), HEX);
  }
#endif
}
