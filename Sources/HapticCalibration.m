#import "Localization.h"
#import <AppKit/AppKit.h>
#import "PressGate.h"
#import "TrackpadContacts.h"

typedef struct {
    int fingers;
    float force;
    double deviceTime;
    double uptime;
} ForceSample;

@interface PressureTarget : NSView
@end

@implementation PressureTarget
- (BOOL)acceptsFirstResponder { return YES; }

- (void)mouseDown:(NSEvent *)event {
    [self.window makeFirstResponder:self];
}
@end

@interface HapticCalibration : NSObject <NSApplicationDelegate, NSWindowDelegate>
- (void)sample:(ForceSample)sample;
@end

@implementation HapticCalibration {
    NSWindow *_window;
    PressureTarget *_target;
    NSTextField *_live;
    NSTextField *_counts;
    NSTextField *_lastEvent;
    NSSegmentedControl *_pace;
    NSString *_path;
    FILE *_file;
    id _monitor;
    PressGate _gate;
    ForceSample _previous;
    double _speed;
    double _lastDisplay;
    NSInteger _nativeStage;
    NSUInteger _nativeCount;
    NSUInteger _feltCount;
    NSUInteger _absentCount;
    NSUInteger _softwareCount;
    BOOL _connected;
}

static void receive_frame(TrackpadFrame frame, void *context) {
    ForceSample sample = {frame.fingers, frame.force, frame.time, NSProcessInfo.processInfo.systemUptime};
    HapticCalibration *calibration = (__bridge HapticCalibration *)context;
    dispatch_async(dispatch_get_main_queue(), ^{ [calibration sample:sample]; });
}

- (void)writeEvent:(const char *)kind time:(double)time deviceTime:(double)deviceTime
           fingers:(int)fingers force:(float)force nativeStage:(NSInteger)nativeStage nativePressure:(float)nativePressure {
    if (!_file) return;
    const char *pacing[] = {"fast", "medium", "slow"};
    fprintf(_file, "%s,%s,%.6f,%.6f,%d,%.3f,%.1f,%ld,%.4f\n", kind, pacing[_pace.selectedSegment],
            time, deviceTime, fingers, force, _speed, (long)nativeStage, nativePressure);
    if (strcmp(kind, "frame")) fflush(_file);
}

- (void)refreshCounts {
    _counts.stringValue = [NSString stringWithFormat:L(@"System C: %lu    Estimated C: %lu    Felt: %lu    Not felt: %lu"),
        (unsigned long)_nativeCount, (unsigned long)_softwareCount, (unsigned long)_feltCount,
        (unsigned long)_absentCount];
}

- (NSEvent *)handleEvent:(NSEvent *)event {
    if (!_connected || (event.window != _window &&
        !(event.type == NSEventTypePressure && _window.isKeyWindow))) return event;
    if (event.type == NSEventTypePressure) {
        [self writeEvent:"native_pressure" time:event.timestamp deviceTime:0 fingers:-1
                   force:0 nativeStage:event.stage nativePressure:event.pressure];
        if (event.stage == 2 && _nativeStage != 2) {
            _nativeCount++;
            _lastEvent.stringValue = L(@"Received a system C event.");
            [self refreshCounts];
        }
        _nativeStage = event.stage;
    } else if (event.type == NSEventTypeLeftMouseUp) {
        _nativeStage = 0;
    } else if (event.type == NSEventTypeKeyDown &&
               (event.keyCode == 49 || event.keyCode == 36)) {
        if (event.isARepeat) return nil;
        BOOL felt = event.keyCode == 49;
        if (felt) _feltCount++;
        else _absentCount++;
        [self writeEvent:felt ? "felt" : "not_felt" time:event.timestamp deviceTime:0 fingers:-1
                   force:0 nativeStage:_nativeStage nativePressure:0];
        _lastEvent.stringValue = felt ? L(@"Recorded: C felt") : L(@"Recorded: only B felt");
        [self refreshCounts];
        return nil;
    }
    return event;
}

- (NSTextField *)label:(NSString *)text frame:(NSRect)frame parent:(NSView *)parent {
    NSTextField *label = [NSTextField labelWithString:text];
    label.frame = frame;
    [parent addSubview:label];
    return label;
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    NSString *directory = [NSUserDefaults.standardUserDefaults stringForKey:@"outputDirectory"] ?: NSTemporaryDirectory();
    NSString *name = [NSString stringWithFormat:@"haptic-calibration-%@.csv", NSUUID.UUID.UUIDString];
    _path = [directory stringByAppendingPathComponent:name];
    _file = fopen(_path.fileSystemRepresentation, "w");
    if (_file) {
        fputs("event,pace,host_uptime_s,device_time_s,fingers,force,force_rate_per_s,native_stage,native_pressure\n", _file);
        fflush(_file);
    }
    _gate = PRESS_GATE_INITIAL;

    _window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 650, 395)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
        backing:NSBackingStoreBuffered defer:NO];
    _window.title = L(@"MagicTouch Haptic Calibration");
    _window.delegate = self;
    _window.releasedWhenClosed = NO;
    NSView *content = _window.contentView;
    [self label:L(@"Press speed") frame:NSMakeRect(24, 346, 112, 22) parent:content];
    _pace = [NSSegmentedControl segmentedControlWithLabels:@[L(@"Fast"), L(@"Medium"), L(@"Slow")]
        trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(paceChanged)];
    _pace.frame = NSMakeRect(135, 345, 175, 26);
    _pace.selectedSegment = 0;
    [content addSubview:_pace];
    NSButton *show = [NSButton buttonWithTitle:L(@"Show CSV") target:self action:@selector(showFile)];
    show.frame = NSMakeRect(519, 342, 108, 30);
    [content addSubview:show];

    _target = [[PressureTarget alloc] initWithFrame:NSMakeRect(24, 120, 603, 211)];
    _target.wantsLayer = YES;
    _target.layer.backgroundColor = NSColor.controlBackgroundColor.CGColor;
    _target.layer.cornerRadius = 8;
    _target.pressureConfiguration = [[NSPressureConfiguration alloc] initWithPressureBehavior:NSPressureBehaviorPrimaryDeepClick];
    [content addSubview:_target];
    NSTextField *headline = [self label:L(@"Press with one finger, moving from A through B to C") frame:NSMakeRect(22, 148, 555, 31) parent:_target];
    headline.font = [NSFont systemFontOfSize:22 weight:NSFontWeightSemibold];
    _live = [self label:L(@"Waiting for contact") frame:NSMakeRect(23, 111, 555, 24) parent:_target];
    _live.font = [NSFont monospacedDigitSystemFontOfSize:16 weight:NSFontWeightRegular];
    [self label:L(@"A: light touch · B: first click · C: second click")
          frame:NSMakeRect(23, 54, 555, 22) parent:_target];
    [self label:L(@"Press Space if you felt C. If you only felt B, lift and press Return.")
          frame:NSMakeRect(23, 25, 555, 22) parent:_target];

    _counts = [self label:@"" frame:NSMakeRect(24, 76, 602, 24) parent:content];
    _lastEvent = [self label:L(@"No marks yet") frame:NSMakeRect(24, 31, 602, 23) parent:content];
    [self refreshCounts];

    __weak HapticCalibration *weakSelf = self;
    _monitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskPressure | NSEventMaskKeyDown | NSEventMaskLeftMouseUp
        handler:^NSEvent *(NSEvent *event) {
            HapticCalibration *app = weakSelf;
            return app ? [app handleEvent:event] : event;
        }];
    _connected = _file && trackpad_start(receive_frame, (__bridge void *)self) == 1;
    if (!_connected) _live.stringValue = _file ? L(@"Trackpad unavailable") : L(@"Could not create the log file");
    printf("calibration ready=%d file=%s\n", _connected, _path.fileSystemRepresentation);
    fflush(stdout);
    [_window center];
    [_window makeKeyAndOrderFront:nil];
    [_window makeFirstResponder:_target];
    [NSApp activate];
}

- (void)paceChanged {
    [self writeEvent:"pace_selected" time:NSProcessInfo.processInfo.systemUptime deviceTime:0
             fingers:-1 force:0 nativeStage:-1 nativePressure:0];
}

- (void)showFile {
    if (_file) {
        fflush(_file);
        [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[[NSURL fileURLWithPath:_path]]];
    }
}

- (void)sample:(ForceSample)sample {
    if (!_connected) return;
    BOOL active = _window.isKeyWindow;
    double dt = sample.deviceTime - _previous.deviceTime;
    if (sample.fingers == 1 && _previous.fingers == 1 && dt > 0 && dt < 0.1) {
        const double instant = (sample.force - _previous.force) / dt;
        const double blend = dt / (0.025 + dt);
        _speed += blend * (instant - _speed);
    } else {
        _speed = 0;
    }
    BOOL trigger = press_gate_step(&_gate, sample.fingers, sample.force, DEFAULT_C_THRESHOLD, sample.deviceTime);
    if (active && (sample.fingers != 0 || _previous.fingers != 0)) {
        [self writeEvent:"frame" time:sample.uptime deviceTime:sample.deviceTime fingers:sample.fingers
                   force:sample.force nativeStage:-1 nativePressure:0];
    }
    if (active && trigger) {
        _softwareCount++;
        [self writeEvent:"software_c" time:sample.uptime deviceTime:sample.deviceTime fingers:sample.fingers
                   force:sample.force nativeStage:-1 nativePressure:0];
        [self refreshCounts];
    }
    _previous = sample;
    if (!active || sample.uptime - _lastDisplay < 0.045) return;
    _lastDisplay = sample.uptime;
    _live.stringValue = sample.fingers == 1
        ? [NSString stringWithFormat:L(@"Force %.0f     Rate %+.0f / sec"), sample.force, _speed]
        : (sample.fingers == 0 ? L(@"Waiting for contact") : L(@"Use one finger"));
}

- (void)windowWillClose:(NSNotification *)notification { [NSApp terminate:nil]; }

- (void)applicationWillTerminate:(NSNotification *)notification {
    _connected = NO;
    if (_monitor) [NSEvent removeMonitor:_monitor];
    trackpad_stop();
    if (_file) fclose(_file);
}
@end

int main(void) {
    @autoreleasepool {
        NSApplication *app = NSApplication.sharedApplication;
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];
        HapticCalibration *delegate = [HapticCalibration new];
        app.delegate = delegate;
        [app run];
    }
}
