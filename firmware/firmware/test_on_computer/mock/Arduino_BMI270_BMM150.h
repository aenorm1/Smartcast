#pragma once
namespace mock { extern float accel[3], gyro[3]; }
struct MockIMU {
  int begin() { return 1; }
  int accelerationAvailable() { return 1; }
  int readAcceleration(float& x, float& y, float& z) { x = mock::accel[0]; y = mock::accel[1]; z = mock::accel[2]; return 1; }
  int gyroscopeAvailable() { return 1; }
  int readGyroscope(float& x, float& y, float& z) { x = mock::gyro[0]; y = mock::gyro[1]; z = mock::gyro[2]; return 1; }
};
extern MockIMU IMU;
