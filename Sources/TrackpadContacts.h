#pragma once

enum { TrackpadMaxContacts = 16 };

typedef struct {
    float x;
    float y;
    float force;
    int identifier;
} TrackpadContact;

typedef struct {
    int fingers;
    float force;
    float x;
    float y;
    double time;
    TrackpadContact contacts[TrackpadMaxContacts];
} TrackpadFrame;

typedef void (*TrackpadFrameHandler)(TrackpadFrame frame, void *context);

int trackpad_start(TrackpadFrameHandler handler, void *context);
void trackpad_stop(void);
