// Pretend Bluetooth: the test plays the role of the phone app.
#pragma once
#include "Arduino.h"
#include <vector>
enum { BLERead = 0x02, BLEWrite = 0x08, BLENotify = 0x10 };
enum BLEDeviceEvent { BLEConnected = 0, BLEDisconnected = 1 };
enum BLECharacteristicEvent { BLEWritten = 2 };
struct BLEDevice {};
struct BLECharacteristic;
typedef void (*BLECharacteristicEventHandler)(BLEDevice, BLECharacteristic);
typedef void (*BLEDeviceEventHandler)(BLEDevice);

struct BLECharacteristic {
  struct Data { std::string uuid; std::vector<uint8_t> value; BLECharacteristicEventHandler onWrite = nullptr; };
  Data* d;
  BLECharacteristic(const char* uuid, int, int size) : d(new Data) { d->uuid = uuid; d->value.assign(size, 0); }
  bool writeValue(const uint8_t* v, int len) { d->value.assign(v, v + len); return true; }
  const uint8_t* value() const { return d->value.data(); }
  int valueLength() const { return (int)d->value.size(); }
  void setEventHandler(int, BLECharacteristicEventHandler h) { d->onWrite = h; }
  // test helper: the "app" writes bytes, then the firmware's handler runs
  void appWrites(std::vector<uint8_t> bytes) { d->value = bytes; if (d->onWrite) d->onWrite(BLEDevice(), *this); }
};

struct BLEService {
  std::string uuid; std::vector<BLECharacteristic> chars;
  explicit BLEService(const char* u) : uuid(u) {}
  void addCharacteristic(BLECharacteristic& c) { chars.push_back(c); }
};

struct MockBLE {
  std::string name; std::string advertisedService; bool advertising = false;
  BLEDeviceEventHandler onDisconnect = nullptr;
  int begin() { return 1; }
  void setLocalName(const char* n) { name = n; }
  void setDeviceName(const char*) {}
  void setAdvertisedService(BLEService& s) { advertisedService = s.uuid; }
  void addService(BLEService&) {}
  void setEventHandler(int ev, BLEDeviceEventHandler h) { if (ev == BLEDisconnected) onDisconnect = h; }
  int advertise() { advertising = true; return 1; }
  void poll() {}
  void appDisconnects() { if (onDisconnect) onDisconnect(BLEDevice()); }
};
extern MockBLE BLE;
