#include "TrackpadContacts.h"
#include <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>
#include <stddef.h>
#include <pthread.h>
#include <stdio.h>

// This private contact layout was checked on the hardware listed in RESEARCH.md.
// Offsets 32 and 36 are normalized coordinates. Offset 52 is the force reading.
typedef struct {
    int frame;
    double timestamp;
    int identifier;
    int state;
    int fingerID;
    int handID;
    float normalizedVector[4];
    float size;
    float forceCandidate;
    float angle, majorAxis, minorAxis;
    float absoluteVector[4];
    int reserved2, reserved3;
    float density;
} Contact;

_Static_assert(sizeof(Contact) == 96 && offsetof(Contact, state) == 20 && offsetof(Contact, normalizedVector) == 32 && offsetof(Contact, forceCandidate) == 52, "Unexpected contact layout");

typedef void (*FrameCallback)(void *, Contact *, int, double, int);
static CFArrayRef devices;
static void *device;
static void (*unregister_frame)(void *, FrameCallback);
static OSStatus (*stop_device)(void *);
static TrackpadFrameHandler handle_frame;
static void *handler_context;
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;

static void frame_received(void *sender, Contact *contacts, int count, double time, int frame) {
    (void)frame;
    TrackpadFrame sample = {.fingers = -1, .time = time};
    if (count >= 0 && count <= TrackpadMaxContacts && (count == 0 || contacts != NULL)) {
        sample.fingers = 0;
        for (int i = 0; i < count; ++i) {
            const int state = contacts[i].state;
            if (state < 0 || state > 7) {
                sample.fingers = -1;
                break;
            }
            if (state == 3 || state == 4) {
                sample.force = contacts[i].forceCandidate;
                sample.x = contacts[i].normalizedVector[0];
                sample.y = contacts[i].normalizedVector[1];
                sample.contacts[sample.fingers++] = (TrackpadContact){sample.x, sample.y, sample.force, contacts[i].identifier};
            }
        }
    }
    pthread_mutex_lock(&lock);
    if (handle_frame && sender == device) {
        handle_frame(sample, handler_context);
    }
    pthread_mutex_unlock(&lock);
}

int trackpad_start(TrackpadFrameHandler handler, void *context) {
    if (devices) return 0;
    static void *library;
    if (!library) {
        library = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport",
                         RTLD_NOW | RTLD_LOCAL);
    }
    if (!library) return 0;

    CFArrayRef (*create_list)(void) = dlsym(library, "MTDeviceCreateList");
    void (*register_frame)(void *, FrameCallback) = dlsym(library, "MTRegisterContactFrameCallback");
    unregister_frame = dlsym(library, "MTUnregisterContactFrameCallback");
    OSStatus (*start_device)(void *, int) = dlsym(library, "MTDeviceStart");
    stop_device = dlsym(library, "MTDeviceStop");
    if (!create_list || !register_frame || !unregister_frame || !start_device || !stop_device) return 0;

    devices = create_list();
    // With multiple devices, Quartz pressure has no confirmed device identity.
    if (!devices || CFArrayGetCount(devices) != 1) {
        if (devices) CFRelease(devices);
        devices = NULL;
        return 0;
    }
    pthread_mutex_lock(&lock);
    device = (void *)CFArrayGetValueAtIndex(devices, 0);
    handle_frame = handler;
    handler_context = context;
    pthread_mutex_unlock(&lock);
    register_frame(device, frame_received);
    if (start_device(device, 0) != noErr) {
        trackpad_stop();
        return 0;
    }
    return 1;
}

void trackpad_stop(void) {
    if (!devices) return;
    pthread_mutex_lock(&lock);
    handle_frame = NULL;
    handler_context = NULL;
    pthread_mutex_unlock(&lock);
    stop_device(device);
    unregister_frame(device, frame_received);
    CFRelease(devices);
    devices = NULL;
}
