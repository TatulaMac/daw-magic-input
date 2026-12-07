// Minimal runtime bridge to the private MultitouchSupport.framework.
//
// The struct layout below is the one documented by community reverse
// engineering (it is NOT an Apple-published API). The spike verifies it on the
// owner's macOS version: sizeof(MTTouch) must be 96 and normalized positions
// must stay within 0...1 while touching.
#ifndef CMULTITOUCH_H
#define CMULTITOUCH_H

#include <stdbool.h>
#include <stdint.h>
#include <CoreFoundation/CoreFoundation.h>

typedef struct { float x, y; } MTPoint;
typedef struct { MTPoint position; MTPoint velocity; } MTVector;

typedef struct {
    int32_t frame;
    double timestamp;      // seconds, mach-absolute-based
    int32_t identifier;    // stable id of this finger while it stays down
    int32_t state;         // 1..7: not tracking, start in range, hover, make touch, touching, break touch, linger, out of range
    int32_t fingerId;
    int32_t handId;
    MTVector normalized;   // position 0...1, origin bottom-left
    float zTotal;          // contact size / approximate pressure
    float force;           // was "unknown1": pressing force per finger, Force Touch devices
                           // (0 … ≈1000 on the Magic Trackpad; measured 2026-12-05, see CLAUDE.md)
    float angle;
    float majorAxis;
    float minorAxis;
    MTVector absolute;     // millimetres
    int32_t unknown2[2];
    float zDensity;
} MTTouch;

typedef void *MTDeviceRef;
typedef void (*MTFrameCallback)(MTDeviceRef device, const MTTouch *touches,
                                int32_t count, double timestamp, int32_t frame);

/// Loads the framework. Returns NULL on success, or a static error message.
const char *mt_load(void);

/// Size of MTTouch as compiled; must be 96.
size_t mt_touch_size(void);

/// Returns a retained array of MTDeviceRef (CFTypeRef), or NULL.
CFArrayRef mt_device_list(void) CF_RETURNS_RETAINED;

bool mt_device_is_builtin(MTDeviceRef device);
int32_t mt_device_family_id(MTDeviceRef device);
uint64_t mt_device_id(MTDeviceRef device);
/// Physical sensor size in 1/100 mm; returns false if unavailable.
bool mt_device_dimensions(MTDeviceRef device, int32_t *width, int32_t *height);

void mt_device_start(MTDeviceRef device, MTFrameCallback callback);
void mt_device_stop(MTDeviceRef device, MTFrameCallback callback);

#endif
