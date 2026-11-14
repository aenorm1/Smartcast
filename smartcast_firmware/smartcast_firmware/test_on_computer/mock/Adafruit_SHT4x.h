#pragma once
#include "Arduino.h"
#include "Wire.h"
struct sensors_event_t { float temperature; float relative_humidity; };
enum { SHT4X_HIGH_PRECISION = 0, SHT4X_NO_HEATER = 0 };
namespace mock { extern bool shtPresent, shtWorks; extern float shtTemp, shtHum; }
struct Adafruit_SHT4x {
  bool begin(TwoWire*) { return mock::shtPresent; }
  void setPrecision(int) {}
  void setHeater(int) {}
  bool getEvent(sensors_event_t* h, sensors_event_t* t) {
    if (!mock::shtWorks) return false;
    t->temperature = mock::shtTemp; h->relative_humidity = mock::shtHum; return true;
  }
};
