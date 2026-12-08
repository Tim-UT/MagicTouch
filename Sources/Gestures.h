#pragma once

#include <math.h>
#include "PressGate.h"
#include "TrackpadContacts.h"

typedef enum {
    GestureNone,
    GesturePress,
    GestureLeft,
    GestureRight,
    GestureUp,
    GestureDown
} Gesture;

typedef enum {
    GestureCommitAtB,
    GestureCommitAtA,
    GestureCommitOnLift
} GestureCommitTiming;

static inline GestureCommitTiming gesture_commit_timing(long value) {
    return value == GestureCommitAtA || value == GestureCommitOnLift ? (GestureCommitTiming)value : GestureCommitAtB;
}

typedef struct {
    double beganAt;
    bool pending;
} GestureState;

#define GESTURE_INITIAL ((GestureState){0})

static inline Gesture gesture_direction(float x, float y) {
    if (x == 0 && y == 0) return GestureNone;
    return fabsf(x) >= fabsf(y) ? (x < 0 ? GestureLeft : GestureRight) : (y < 0 ? GestureDown : GestureUp);
}

static inline bool gesture_step(GestureState *state, TrackpadFrame frame, PressStage stage,
                                bool start, GestureCommitTiming timing) {
    if (stage == StageMultiple || frame.fingers < 0 || frame.fingers > 1) {
        state->pending = false;
        return false;
    }
    if (start && !state->pending && frame.fingers == 1) {
        *state = (GestureState){.beganAt = frame.time, .pending = true};
        return false;
    }
    if (!state->pending) return false;
    if (frame.fingers == 1 && (timing == GestureCommitOnLift || stage == StageC ||
        (timing == GestureCommitAtA && stage == StageB))) return false;

    state->pending = false;
    return true;
}
