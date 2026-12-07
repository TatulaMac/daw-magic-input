#include "CMultitouch.h"
#include <dlfcn.h>
#include <stddef.h>

#define MT_PATH "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"

static CFMutableArrayRef (*p_MTDeviceCreateList)(void);
static bool (*p_MTDeviceIsBuiltIn)(MTDeviceRef);
static int32_t (*p_MTDeviceGetFamilyID)(MTDeviceRef, int32_t *);
static int32_t (*p_MTDeviceGetDeviceID)(MTDeviceRef, uint64_t *);
static int32_t (*p_MTDeviceGetSensorSurfaceDimensions)(MTDeviceRef, int32_t *, int32_t *);
static void (*p_MTRegisterContactFrameCallback)(MTDeviceRef, MTFrameCallback);
static void (*p_MTUnregisterContactFrameCallback)(MTDeviceRef, MTFrameCallback);
static int32_t (*p_MTDeviceStart)(MTDeviceRef, int32_t);
static int32_t (*p_MTDeviceStop)(MTDeviceRef);

_Static_assert(sizeof(MTTouch) == 96, "MTTouch layout changed");

const char *mt_load(void) {
    void *h = dlopen(MT_PATH, RTLD_NOW);
    if (!h) return "dlopen of MultitouchSupport failed";
#define SYM(name) p_##name = dlsym(h, #name)
    SYM(MTDeviceCreateList);
    SYM(MTDeviceIsBuiltIn);
    SYM(MTDeviceGetFamilyID);
    SYM(MTDeviceGetDeviceID);
    SYM(MTDeviceGetSensorSurfaceDimensions);
    SYM(MTRegisterContactFrameCallback);
    SYM(MTUnregisterContactFrameCallback);
    SYM(MTDeviceStart);
    SYM(MTDeviceStop);
#undef SYM
    if (!p_MTDeviceCreateList || !p_MTRegisterContactFrameCallback || !p_MTDeviceStart)
        return "required MultitouchSupport symbol missing";
    return NULL;
}

size_t mt_touch_size(void) { return sizeof(MTTouch); }

CFArrayRef mt_device_list(void) { return p_MTDeviceCreateList ? p_MTDeviceCreateList() : NULL; }

bool mt_device_is_builtin(MTDeviceRef d) { return p_MTDeviceIsBuiltIn ? p_MTDeviceIsBuiltIn(d) : false; }

int32_t mt_device_family_id(MTDeviceRef d) {
    int32_t v = -1;
    if (p_MTDeviceGetFamilyID) p_MTDeviceGetFamilyID(d, &v);
    return v;
}

uint64_t mt_device_id(MTDeviceRef d) {
    uint64_t v = 0;
    if (p_MTDeviceGetDeviceID) p_MTDeviceGetDeviceID(d, &v);
    return v;
}

bool mt_device_dimensions(MTDeviceRef d, int32_t *w, int32_t *h) {
    *w = 0; *h = 0;
    if (!p_MTDeviceGetSensorSurfaceDimensions) return false;
    p_MTDeviceGetSensorSurfaceDimensions(d, w, h);
    return *w > 0 && *h > 0;
}

void mt_device_start(MTDeviceRef d, MTFrameCallback cb) {
    p_MTRegisterContactFrameCallback(d, cb);
    p_MTDeviceStart(d, 0);
}

void mt_device_stop(MTDeviceRef d, MTFrameCallback cb) {
    if (p_MTUnregisterContactFrameCallback) p_MTUnregisterContactFrameCallback(d, cb);
    if (p_MTDeviceStop) p_MTDeviceStop(d);
}
