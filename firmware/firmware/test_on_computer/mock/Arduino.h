// Minimal stand-ins for the Arduino API so the firmware can run on a computer.
#pragma once
#include <cstdint>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <map>
#include <string>
#include <functional>
using std::isnan;

#define HIGH 1
#define LOW 0
#define OUTPUT 1
#define INPUT 0
#define LED_BUILTIN 13
#define A0 14
#define A1 15
#ifndef PI
#define PI 3.14159265358979f
#endif
#define HEX 16

template <class T, class U> auto min(T a, U b) -> decltype(a < b ? a : b) { return a < b ? a : b; }
template <class T, class U> auto max(T a, U b) -> decltype(a > b ? a : b) { return a > b ? a : b; }
#define constrain(x, lo, hi) ((x) < (lo) ? (lo) : ((x) > (hi) ? (hi) : (x)))

namespace mock {
  extern unsigned long now_ms;
  extern std::map<int, int> digital, pwm, analogIn;
  extern int strayWrites;             // writes to any output other than D3, D9 and the LED
}
inline unsigned long millis() { return mock::now_ms; }
inline void delay(unsigned long ms) { mock::now_ms += ms; }
inline void pinMode(int, int) {}
inline void digitalWrite(int pin, int v) { mock::digital[pin] = v; if (pin != 3 && pin != 9 && pin != LED_BUILTIN) mock::strayWrites++; }
inline int  digitalRead(int pin) { return mock::digital[pin]; }
inline void analogWrite(int pin, int v) { mock::pwm[pin] = v; if (pin != 3 && pin != 9) mock::strayWrites++; }
inline int  analogRead(int pin) { return mock::analogIn[pin]; }
inline void analogReadResolution(int) {}

struct MockSerial {
  void begin(long) {}
  template <class T> void print(T) {}
  template <class T> void print(T, int) {}
  template <class T> void println(T) {}
  template <class T> void println(T, int) {}
};
extern MockSerial Serial;

// nRF52 watchdog registers
struct NRF_WDT_Type { uint32_t CONFIG, CRV, RREN, TASKS_START, RR[8]; };
extern NRF_WDT_Type mockWdt;
#define NRF_WDT (&mockWdt)
#define WDT_CONFIG_SLEEP_Run 1
#define WDT_CONFIG_SLEEP_Pos 0
#define WDT_CONFIG_HALT_Pause 0
#define WDT_CONFIG_HALT_Pos 3
#define WDT_RREN_RR0_Enabled 1
#define WDT_RREN_RR0_Pos 0
#define WDT_RR_RR_Reload 0x6E524635UL
