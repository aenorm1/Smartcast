// Runs the real Smartcast firmware on a computer with pretend hardware.
// The test plays the phone app (Start, Stop, temperature, disconnect) and the
// sensors (skin temperature, pressure), and checks what the firmware does.
//
// Build + run (Mac/Linux, or Windows with MinGW/WSL):
//   g++ -std=c++17 -I mock firmware_test.cpp -o firmware_test && ./firmware_test

#include "mock/Arduino.h"
#include "mock/ArduinoBLE.h"
#include "mock/Wire.h"
#include "mock/Arduino_BMI270_BMM150.h"
#include "mock/Adafruit_SHT4x.h"

// ---- pretend hardware state ----
namespace mock {
  unsigned long now_ms = 0;
  std::map<int, int> digital, pwm, analogIn;
  int phaseHighCount = 0;
  bool shtPresent = true, shtWorks = true;
  float shtTemp = 33.0f, shtHum = 55.0f;
  float accel[3] = {0, 0, 1}, gyro[3] = {0, 0, 0};
}
MockSerial Serial; TwoWire Wire; MockIMU IMU; MockBLE BLE; NRF_WDT_Type mockWdt;

// ---- the firmware itself ----
#include "../smartcast_firmware.ino"

// ---- test helpers ----
static int passed = 0, failed = 0;
static void check(bool ok, const char* what) {
  printf("  %s  %s\n", ok ? "PASS" : "FAIL", what);
  (ok ? passed : failed)++;
}
static void run(unsigned long ms) {            // let time pass, running loop() every 10 ms
  for (unsigned long t = 0; t < ms; t += 10) { mock::now_ms += 10; loop(); }
}
static uint8_t flags()      { return statusChar.value()[0]; }
static float   tempSent()   { return getI16(tempChar.value()) / 10.0f; }
static float   targetSent() { return getI16(targetChar.value()) / 10.0f; }
static uint8_t modeSent()   { return modeChar.value()[0]; }
static bool    peltierOn()  { return mock::pwm[PIN_PELTIER_EN] > 0 && mock::digital[PIN_DRV_SLEEP] == HIGH; }
static bool    fanOn()      { return mock::pwm[PIN_FAN] > 0; }
static void appSetTarget(float c) { uint8_t b[2]; putI16(b, (int16_t)lroundf(c * 10)); targetChar.appWrites({b[0], b[1]}); }
static void appStart() { modeChar.appWrites({MODE_COOL}); }
static void appStop()  { modeChar.appWrites({MODE_OFF}); }
static int fsrRawFor(float lb) {               // inverse of the firmware's FSR maths
  const float g = lb / FSR_LB_PER_MICROSIEMENS, r = 1e6f / g;
  return (int)lroundf(FSR_VCC * FSR_PULLDOWN_OHMS / (r + FSR_PULLDOWN_OHMS) / FSR_VCC * 4095.0f);
}

int main() {
  printf("Smartcast firmware test (no hardware)\n\n");
  mock::analogIn[PIN_FSR] = fsrRawFor(1.5f);

  printf("1. Power-up\n");
  setup();
  check(!peltierOn() && !fanOn(), "Peltier and fan start OFF");
  check(BLE.advertising && BLE.name == "Smartcast", "advertises as \"Smartcast\"");
  check(BLE.advertisedService == "a1c30001-5c2b-4d7e-9f41-6a2b8d0e7c10", "advertises the service UUID the app scans for");
  check(modeSent() == MODE_OFF, "mode reads Off");
  check(fabsf(targetSent() - 30.0f) < 0.01f, "cooling temperature reads 30.0 C (app default)");
  check(mockWdt.TASKS_START == 1, "watchdog started");
  run(1100);
  check(fabsf(tempSent() - 33.0f) < 0.05f, "skin temperature 33.0 C sent to the app");
  check(mockWdt.RR[0] == WDT_RR_RR_Reload, "watchdog is being fed");

  printf("\n2. App sets 31 C and presses START COOLING (skin 33 C)\n");
  appSetTarget(31.0f);
  appStart();
  run(300);
  check(peltierOn() && fanOn(), "Peltier and fan switch ON");
  check(mock::digital[PIN_PELTIER_PH] == LOW, "PHASE is LOW (cooling direction)");
  check(mock::pwm[PIN_PELTIER_EN] < (int)(MAX_PELTIER_DUTY * 255), "soft start: power ramps up gradually");
  run(2000);
  check(mock::pwm[PIN_PELTIER_EN] == (int)(MAX_PELTIER_DUTY * 255 + 0.5f), "power levels off at the 70 % cap");
  check(flags() & FLAG_COOLING_NOW, "app is told \"Cooling now\"");
  check(modeSent() == MODE_COOL, "mode reads Cool");

  printf("\n3. Skin reaches the target, then warms back up\n");
  mock::shtTemp = 31.0f; run(1200);
  check(!peltierOn(), "reaches 31.0 C -> Peltier OFF (resting)");
  check(fanOn(), "fan keeps running to clear the heat");
  check(!(flags() & FLAG_COOLING_NOW), "app is told \"Resting\"");
  mock::shtTemp = 31.2f; run(1200);
  check(!peltierOn(), "31.2 C (within 0.3 C) -> stays resting");
  run(30000);
  check(!fanOn(), "fan stops 30 s after the Peltier");
  mock::shtTemp = 31.4f; run(1200);
  check(peltierOn(), "31.4 C (more than 0.3 C above) -> cooling again");

  printf("\n4. Bad values from the app\n");
  appSetTarget(50.0f);
  check(fabsf(targetSent() - 35.0f) < 0.01f, "50 C is clamped to 35 C");
  appSetTarget(5.0f);
  check(fabsf(targetSent() - 18.0f) < 0.01f, "5 C is clamped to 18 C");
  modeChar.appWrites({1});
  run(200);
  check(!peltierOn() && modeSent() == MODE_OFF, "unknown mode 1 (old 'heat') switches OFF");
  check(mock::phaseHighCount == 0, "PHASE was never driven HIGH (never heats)");

  printf("\n5. STOP and disconnect\n");
  appSetTarget(30.0f); mock::shtTemp = 33.0f; appStart(); run(500);
  appStop(); run(20);
  check(!peltierOn(), "STOP switches the Peltier off immediately");
  appStart(); run(500);
  BLE.appDisconnects(); run(20);
  check(!peltierOn() && modeSent() == MODE_OFF, "phone disconnects -> cooling OFF");
  check(BLE.advertising, "keeps advertising so the app can reconnect");

  printf("\n6. Safety limits\n");
  appStart(); run(500);
  mock::shtTemp = 42.0f; run(1200);
  check(!peltierOn() && (flags() & FLAG_OVER_TEMP), "skin 42 C -> OFF and \"Too hot\" warning");
  appStart(); run(1200);
  check(!peltierOn() && (flags() & FLAG_OVER_TEMP), "START again while still 42 C -> stays OFF");
  mock::shtTemp = 33.0f; run(1200); appStart(); run(1200);
  check(peltierOn() && !(flags() & FLAG_OVER_TEMP), "back to 33 C + START -> warning cleared, cooling");
  mock::shtTemp = 14.0f; run(1200);
  check(!peltierOn() && (flags() & FLAG_UNDER_TEMP), "skin 14 C -> OFF and \"Too cold\" warning");

  printf("\n7. Temperature sensor failure\n");
  mock::shtTemp = 33.0f; run(1200); appStart(); run(1200);
  mock::shtWorks = false; run(3500);
  check(!peltierOn() && (flags() & FLAG_SENSOR_FAULT), "SHT40 stops answering -> OFF and \"Sensor fault\"");
  appStart(); run(500);
  check(!peltierOn(), "START refused while the sensor is faulty (never cools blind)");
  mock::shtWorks = true; run(1200);
  check(!(flags() & FLAG_SENSOR_FAULT), "sensor answers again -> fault clears");

  printf("\n8. Session time limit\n");
  mock::shtTemp = 33.0f; appStart(); run(1200);
  run(MAX_SESSION_MS + 2000);
  check(!peltierOn() && (flags() & FLAG_SESSION_LIMIT), "after 30 min of cooling -> OFF and \"Time limit\"");

  printf("\n9. Pressure (possible swelling)\n");
  check(pressureBaseline > 1.3f && pressureBaseline < 1.7f, "baseline learned (~1.5 lb)");
  mock::analogIn[PIN_FSR] = fsrRawFor(3.5f); run(30000);
  check(!(flags() & FLAG_PRESSURE_HIGH), "+2 lb for 30 s -> no warning yet");
  run(32000);
  check(flags() & FLAG_PRESSURE_HIGH, "+2 lb for over a minute -> \"Pressure high\"");
  mock::analogIn[PIN_FSR] = fsrRawFor(1.5f); run(3000);
  check(!(flags() & FLAG_PRESSURE_HIGH), "back to normal -> warning clears");
  const float sent = (pressureChar.value()[0] | (pressureChar.value()[1] << 8)) / 100.0f;
  check(fabsf(sent - 1.5f) < 0.15f, "pressure sent to the app in pounds (~1.5 lb)");

  printf("\n10. Limb position and movement\n");
  mock::accel[0] = 0.5f; mock::accel[1] = 0; mock::accel[2] = 0.866f; run(2000);
  const float ang = getI16(motionChar.value()) / 10.0f;
  check(ang > 25 && ang < 35, "cast tilted 30 degrees up -> angle ~30 (\"Raised\")");
  mock::gyro[0] = 60; run(3000);
  check(motionChar.value()[2] >= 40, "steady arm movement -> movement level \"Active\"");

  printf("\n%d passed, %d failed\n", passed, failed);
  return failed ? 1 : 0;
}
