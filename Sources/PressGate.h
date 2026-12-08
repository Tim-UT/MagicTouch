#pragma once

#include <stdbool.h>

#define DEFAULT_C_THRESHOLD 240.0f
#define B_THRESHOLD 74.0f
#define DEFAULT_C_RELEASE 275.0f

typedef enum {
    StageIdle,
    StageA,
    StageB,
    StageC,
    StageMultiple
} PressStage;

typedef struct {
    double releasedAt;
    unsigned strongFrames;
    unsigned releaseFrames;
    bool requiresLift;
    PressStage stage;
} PressGate;

#define PRESS_GATE_INITIAL ((PressGate){.releasedAt = -1, .requiresLift = true})

static inline float press_default_release(float threshold) {
    return threshold - 25 < DEFAULT_C_RELEASE ? threshold - 25 : DEFAULT_C_RELEASE;
}

static inline bool press_gate_step_with_release(PressGate *gate, int fingers, float force, float threshold,
                                                float releaseThreshold, double time) {
    if (fingers == 0) {
        if (gate->releasedAt < 0) gate->releasedAt = time;
        gate->strongFrames = 0;
        gate->releaseFrames = 0;
        gate->stage = StageIdle;
        return false;
    }
    if (gate->releasedAt >= 0 && time - gate->releasedAt >= 0.035) {
        gate->requiresLift = false;
    }
    gate->releasedAt = -1;
    if (fingers != 1 || !(force >= 0 && force <= 10000)) {
        gate->requiresLift = true;
        gate->strongFrames = 0;
        gate->releaseFrames = 0;
        gate->stage = StageMultiple;
        return false;
    }

    PressStage previous = gate->stage;
    if (previous == StageC) {
        if (force >= releaseThreshold) {
            gate->releaseFrames = 0;
            return false;
        }
        if (++gate->releaseFrames < 2) return false;
    }
    gate->releaseFrames = 0;

    if (force >= threshold) {
        // Keep the previous stage during confirmation so a jump from A
        // cannot produce an intermediate B solely from the C debounce.
        if (++gate->strongFrames < 2) return false;
        gate->stage = StageC;
        gate->strongFrames = 0;
        return previous == StageB && !gate->requiresLift;
    }

    gate->strongFrames = 0;
    bool wasPressed = previous == StageB || previous == StageC;
    gate->stage = force >= (wasPressed ? B_THRESHOLD - 12 : B_THRESHOLD) ? StageB : StageA;
    return false;
}


static inline bool press_gate_step(PressGate *gate, int fingers, float force, float threshold, double time) {
    return press_gate_step_with_release(gate, fingers, force, threshold, threshold - 30, time);
}
