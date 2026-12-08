#import "Localization.h"
#import <AppKit/AppKit.h>
#import "Actions.h"
#import "ControlPanel.h"
#import "Scenes.h"
#import "DragFilter.h"
#import "GestureWheel.h"
#import "PressureMap.h"
#import <Carbon/Carbon.h>
#include <stdatomic.h>
#include <os/lock.h>

static NSString *stageName(PressStage stage) {
    return @[L(@"No contact"), L(@"A · Touch"), L(@"B · Click"), L(@"C · Force Click"), L(@"Multiple fingers or invalid frame")][stage];
}

@interface StageTestView : NSView
@end

@implementation StageTestView
- (void)mouseDown:(NSEvent *)event {}
- (void)mouseDragged:(NSEvent *)event {}
- (void)mouseUp:(NSEvent *)event {}
@end

@interface MagicTouch : NSObject <NSApplicationDelegate, NSWindowDelegate>
@end

@implementation MagicTouch {
    NSStatusItem *_item;
    NSMenuItem *_status;
    NSMenuItem *_permissionStatus;
    NSMenuItem *_toggle;
    ControlPanel *_panel;
    ActionRunner *_runner;
    NSDictionary *_scenes;
    NSDictionary<NSString *, NSString *> *_applicationScenes;
    NSString *_activeScene;
    BOOL _alternate;
    NSDictionary *_gestureBindings;
    GestureContext *_context;
    GestureContext *_pendingRelease;
    Gesture _pendingReleaseGesture;
    NSDictionary *_pendingReleaseAction;
    GestureState _gesture;
    GestureCommitTiming _commitTiming;
    BOOL _nativeMenuMode;
    BOOL _hasTranslationAction;
    DragFilter *_dragFilter;
    GestureWheel *_wheel;
    atomic_bool _canClaim;
    atomic_bool _streamFrames;
    os_unfair_lock _frameLock;
    TrackpadFrame _latestFrame;
    NSInteger _nativeStage;
    PressStage _reportedStage;
    BOOL _requiresLift;
    float _nativePressure;
    float _stageTransition;
    CGFloat _wheelCenterRadius;
    CGFloat _wheelScreenTop;
    Gesture _wheelSelection;
    double _lastReadoutTime;
    atomic_uint _generation;
    BOOL _listening;
    BOOL _suspended;
    BOOL _testing;
    BOOL _trace;

    NSWindow *_testWindow;
    NSTextField *_testStage;
    NSTextField *_testReadout;
    NSTextField *_testStatus;
    NSTextField *_testSceneLabel;
    NSButton *_testClear;
    NSPopUpButton *_testScene;
    NSTextView *_historyView;
    NSMutableArray<NSString *> *_history;
    NSUInteger _received;
    BOOL _receivedDown;
    BOOL _consumeTestEscapeUp;
    id _testMonitor;
    id _localPressureMonitor;
    NSTask *_calibration;
    NSWindow *_pressureWindow;
    PressureMap *_pressureMap;
    NSTimer *_pressureTimer;
    NSMutableData *_pressureFrames;
    NSMutableData *_pressureStages;
    NSTimeInterval _pressureRecordStart;
    PressureRecording *_lastPressureRecording;
}

static void receiveFrame(TrackpadFrame frame, void *context) {
    MagicTouch *app = (__bridge MagicTouch *)context;
    os_unfair_lock_lock(&app->_frameLock);
    BOOL changed = frame.fingers != app->_latestFrame.fingers;
    app->_latestFrame = frame;
    if (app->_pressureFrames) {
        PressureRecordedFrame sample = {
            NSProcessInfo.processInfo.systemUptime - app->_pressureRecordStart, frame
        };
        [app->_pressureFrames appendBytes:&sample length:sizeof(sample)];
    }
    os_unfair_lock_unlock(&app->_frameLock);
    if (!changed && !atomic_load_explicit(&app->_streamFrames, memory_order_relaxed)) return;

    unsigned generation = atomic_load_explicit(&app->_generation, memory_order_relaxed);
    dispatch_async(dispatch_get_main_queue(), ^{
        if (app->_listening && generation == atomic_load_explicit(&app->_generation, memory_order_relaxed)) {
            [app contactChanged:frame];
        }
    });
}

- (TrackpadFrame)latestFrame {
    os_unfair_lock_lock(&_frameLock);
    TrackpadFrame frame = _latestFrame;
    os_unfair_lock_unlock(&_frameLock);
    return frame;
}

- (PressStage)stageForFrame:(TrackpadFrame)frame {
    if (frame.fingers == 0) return StageIdle;
    if (frame.fingers != 1 || _requiresLift) return StageMultiple;
    if (_nativeStage == 2) return StageC;
    return _nativeStage == 1 ? StageB : StageA;
}

- (void)updateStage:(TrackpadFrame)frame edge:(BOOL)edge claim:(DragClaim)claim {
    PressStage stage = [self stageForFrame:frame];
    BOOL change = stage != _reportedStage;
    BOOL display = _testing && frame.time - _lastReadoutTime >= 0.045;
    if (display) _lastReadoutTime = frame.time;
    _reportedStage = stage;
    if (change || edge || display || _gesture.pending || _pendingRelease) {
        [self processFrame:frame stage:stage edge:edge claim:claim transition:change];
    }
    atomic_store(&_streamFrames, _testing || _gesture.pending);
}

- (void)contactChanged:(TrackpadFrame)queuedFrame {
    if (!atomic_load(&_canClaim)) return;
    TrackpadFrame frame = [self latestFrame];
    // Keep multi-touch cancellation even if a subsequent frame has already arrived.
    if (queuedFrame.fingers != 1 && queuedFrame.fingers != 0) {
        _requiresLift = YES;
        [self updateStage:queuedFrame edge:NO claim:DragFilterUnavailable];
        return;
    }
    if (_gesture.pending && _commitTiming == GestureCommitOnLift &&
        queuedFrame.fingers == 0 && queuedFrame.time >= _gesture.beganAt) frame = queuedFrame;
    if (_nativeStage == 2 && frame.fingers == 0 && _commitTiming != GestureCommitOnLift) return;
    if (frame.fingers == 0) {
        _requiresLift = NO;
        [_dragFilter endContactCapture];
    }
    [self updateStage:frame edge:NO claim:DragFilterUnavailable];
}

- (void)nativeStageChanged:(NSInteger)stage {
    [self nativeStageChanged:stage animateRipple:YES];
}

- (void)nativeStageChanged:(NSInteger)stage animateRipple:(BOOL)animate {
    if (stage == _nativeStage || stage < 0 || stage > 2) return;
    NSInteger previous = _nativeStage;
    _nativeStage = stage;
    if (animate && _pressureFrames) {
        PressureRecordedStage event = {NSProcessInfo.processInfo.systemUptime - _pressureRecordStart, previous, stage};
        [_pressureStages appendBytes:&event length:sizeof(event)];
    }
    BOOL canClaim = atomic_load(&_canClaim);
    BOOL showRipple = animate && _listening && _pressureTimer && !_pressureWindow.isMiniaturized;
    if (!canClaim && !showRipple) return;
    TrackpadFrame frame = [self latestFrame];
    if (showRipple) [_pressureMap animateStageFrom:previous to:stage frame:frame];
    if (!canClaim) return;
    BOOL edge = previous == 1 && stage == 2 && frame.fingers == 1 && !_requiresLift && !_gesture.pending &&
        (_testing || _dragFilter.available);
    DragClaim claim = DragFilterUnavailable;
    if (edge) {
        claim = _nativeMenuMode && !_testing ? [_dragFilter beginContextMenu] :
            [_dragFilter claimUntilLift:_commitTiming == GestureCommitOnLift];
    }
    if (_trace) {
        fprintf(stdout, "native %ld->%ld fingers=%d edge=%d claim=%d\n",
            (long)previous, (long)stage, frame.fingers, edge, claim);
        fflush(stdout);
    }
    if (frame.fingers == 0 && stage == 0) _requiresLift = NO;
    [self updateStage:frame edge:edge claim:claim];
}

- (void)pressureChanged:(NSEvent *)event {
    if (_trace && event.stage != _nativeStage && atomic_load(&_canClaim)) {
        fprintf(stdout, "pressure source=%s stage=%ld age_ms=%.1f\n", _dragFilter.observingPressure ? "tap" : "window",
            (long)event.stage, 1000 * (NSProcessInfo.processInfo.systemUptime - event.timestamp));
    }
    if (_testing) {
        _nativePressure = event.pressure;
        _stageTransition = event.stageTransition;
    }
    [self nativeStageChanged:event.stage];
}

- (void)wheelPointerMoved:(CGPoint)location {
    if (!_gesture.pending || (_nativeMenuMode && !_testing)) return;
    Gesture selection = [_wheel updateCursor:NSMakePoint(location.x, _wheelScreenTop - location.y)];
    if (_trace && selection != _wheelSelection) {
        fprintf(stdout, "wheel selection=%s native=%ld\n", GestureKey(selection).UTF8String, (long)_nativeStage);
        fflush(stdout);
    }
    _wheelSelection = selection;
}

- (BOOL)cancelWheel {
    if (!_gesture.pending || (_nativeMenuMode && !_testing)) return NO;
    _gesture = GESTURE_INITIAL;
    _requiresLift = [self latestFrame].fingers != 0;
    atomic_store(&_streamFrames, _testing);
    [_dragFilter endContactCapture];
    [_wheel hide];
    _gestureBindings = nil;
    _context = nil;
    _pendingRelease = nil;
    _pendingReleaseAction = nil;
    if (_testing) {
        _testStatus.stringValue = L(@"Wheel cancelled");
        [self history:L(@"Wheel cancelled")];
    }
    if (_trace) {
        puts("wheel cancelled");
        fflush(stdout);
    }
    return YES;
}

- (void)resetNativeStage {
    _gesture = GESTURE_INITIAL;
    [_dragFilter finishContextMenu:NO];
    _context = nil;
    _pendingRelease = nil;
    _pendingReleaseAction = nil;
    [_wheel hide];
    [self nativeStageChanged:0 animateRipple:NO];
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    atomic_init(&_generation, 0);
    atomic_init(&_canClaim, false);
    atomic_init(&_streamFrames, false);
    _frameLock = OS_UNFAIR_LOCK_INIT;
    _dragFilter = [DragFilter new];
    __weak MagicTouch *weakSelf = self;
    _dragFilter.pressureChanged = ^(NSEvent *event) { [weakSelf pressureChanged:event]; };
    _dragFilter.pointerMoved = ^(CGPoint location) { [weakSelf wheelPointerMoved:location]; };
    _dragFilter.buttonReleased = ^{
        [weakSelf nativeStageChanged:0];
        [weakSelf finishPendingRelease];
    };
    _dragFilter.interrupted = ^{ [weakSelf resetNativeStage]; };
    _dragFilter.cancelWheel = ^BOOL{ return [weakSelf cancelWheel]; };
    _localPressureMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskPressure | NSEventMaskLeftMouseUp
        handler:^NSEvent *(NSEvent *event) {
            MagicTouch *app = weakSelf;
            if (!app || app->_dragFilter.observingPressure) return event;
            BOOL testWindow = app->_testing && app->_testWindow.isKeyWindow;
            BOOL pressureWindow = app->_pressureTimer && app->_pressureWindow.isKeyWindow;
            if (testWindow || pressureWindow) {
                if (event.type == NSEventTypePressure) [app pressureChanged:event];
                else [app nativeStageChanged:0];
            }
            return event;
        }];
    _wheel = [GestureWheel new];
    _runner = [ActionRunner new];
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if (![defaults boolForKey:@"didMigrateShortcut"]) {
        NSMutableDictionary *legacy = [NSMutableDictionary dictionary];
        for (NSString *domain in @[@"local.trackpad.ForceShortcut", @"local.trackpad.ForceShortcut.ShortcutDelivery",
            @"local.trackpad.ForceShortcut.ControlPanel", @"local.trackpad.ForceShortcut.Wheel",
            @"local.trackpad.ForceShortcut.WheelRelease", @"local.trackpad.ForceShortcut.NativeStage"]) {
            [legacy addEntriesFromDictionary:[defaults persistentDomainForName:domain] ?: @{}];
        }
        for (NSString *key in @[
            @"shortcutName", @"keyCode", @"modifiers", @"enabled", @"bindings", @"sceneBindings", @"dragDistance",
            @"nativeContextMenuMode", @"gestureCommitTiming", @"interfaceLanguage", @"applicationScenes", @"finderMenuCollection",
            @"pressurePalette", @"pressureDensity", @"pressureAngle", @"pressurePrimaryView", @"pressureCameraBelow",
            @"pressureRipples", @"pressureAxes", @"pressureTemporalSmoothing", @"pressurePreviewDelay",
            @"pressureRadiusPercent", @"pressureBackground"
        ]) {
            if (![defaults objectForKey:key] && legacy[key]) [defaults setObject:legacy[key] forKey:key];
        }
        [defaults setBool:YES forKey:@"didMigrateShortcut"];
    }
    [defaults registerDefaults:@{@"dragDistance": @0.08}];
    _item = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    [self rebuildStatusMenu];

    NSNotificationCenter *center = NSWorkspace.sharedWorkspace.notificationCenter;
    [center addObserver:self selector:@selector(suspend:) name:NSWorkspaceWillSleepNotification object:nil];
    [center addObserver:self selector:@selector(resume:) name:NSWorkspaceDidWakeNotification object:nil];
    [center addObserver:self selector:@selector(suspend:) name:NSWorkspaceSessionDidResignActiveNotification object:nil];
    [center addObserver:self selector:@selector(resume:) name:NSWorkspaceSessionDidBecomeActiveNotification object:nil];
    NSNotificationCenter *windows = NSNotificationCenter.defaultCenter;
    [windows addObserver:self selector:@selector(windowFocusChanged:) name:NSWindowDidBecomeKeyNotification object:nil];
    [windows addObserver:self selector:@selector(windowFocusChanged:) name:NSWindowDidResignKeyNotification object:nil];
    NSArray *args = NSProcessInfo.processInfo.arguments;
    _trace = [args containsObject:@"--trace-stages"];
    [self refreshSettings];
    if ([args containsObject:@"--pressure-map"]) [self openPressureMap];
    else if ([args containsObject:@"--stage-test"]) [self openTest];
    else if ([args containsObject:@"--panel"] || !AXIsProcessTrusted() || !CGPreflightPostEventAccess()) [self openPanel];
}

- (void)rebuildStatusMenu {
    NSImage *icon = [NSImage imageNamed:@"StatusIconTemplate"];
    icon.template = YES;
    _item.button.image = icon;
    _item.button.imagePosition = icon ? NSImageOnly : NSNoImage;
    _item.button.title = icon ? @"" : L(@"MagicTouch");
    _item.button.toolTip = L(@"MagicTouch");
    _item.button.accessibilityLabel = L(@"MagicTouch");
    NSMenu *menu = [NSMenu new];
    menu.autoenablesItems = NO;
    _status = [self add:L(@"Paused") action:NULL menu:menu];
    _status.enabled = NO;
    _permissionStatus = [self add:@"" action:@selector(requestAccess) menu:menu];
    _permissionStatus.enabled = YES;
    [self add:L(@"Control Panel…") action:@selector(openPanel) menu:menu];
    [self add:L(@"Pressure Map…") action:@selector(openPressureMap) menu:menu];
    _toggle = [self add:L(@"Enable") action:@selector(toggle) menu:menu];
    [menu addItem:NSMenuItem.separatorItem];
    NSMenuItem *quit = [self add:L(@"Quit") action:@selector(terminate:) menu:menu];
    quit.target = NSApp;
    quit.keyEquivalent = @"q";
    _item.menu = menu;
}

- (NSMenuItem *)add:(NSString *)title action:(SEL)action menu:(NSMenu *)menu {
    NSMenuItem *item = [menu addItemWithTitle:title action:action keyEquivalent:@""];
    item.target = self;
    return item;
}

- (void)stop {
    if (_pressureFrames) [self finishPressureRecording];
    _listening = NO;
    atomic_store(&_canClaim, false);
    atomic_store(&_streamFrames, false);
    atomic_fetch_add_explicit(&_generation, 1, memory_order_relaxed);
    trackpad_stop();
    [_dragFilter stop];
    [_pressureMap resetRipples];
    [_wheel hide];
    [_runner cancelShortcuts];
}

- (void)refreshSettings {
    [self stop];
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    _scenes = LoadScenes(defaults);
    _commitTiming = gesture_commit_timing([defaults integerForKey:@"gestureCommitTiming"]);
    _nativeMenuMode = [defaults boolForKey:@"nativeContextMenuMode"];
    __weak MagicTouch *weakSelf = self;
    if (_nativeMenuMode && !_testing) {
        _dragFilter.shouldDeferClick = ^BOOL{
            MagicTouch *app = weakSelf;
            if (!app || !atomic_load(&app->_canClaim)) return NO;
            TrackpadFrame frame = [app latestFrame];
            return frame.fingers == 1 && !app->_requiresLift;
        };
    } else {
        _dragFilter.shouldDeferClick = nil;
    }
    _hasTranslationAction = NO;
    for (NSDictionary *bindings in _scenes.allValues) {
        if ([[bindings.allValues valueForKey:@"type"] containsObject:@"translate"]) {
            _hasTranslationAction = YES;
            break;
        }
    }
    _applicationScenes = LoadApplicationScenes(defaults);
    if (_testScene) PopulateScenePicker(_testScene, _applicationScenes);
    _wheelCenterRadius = WheelCenterRadius([defaults doubleForKey:@"dragDistance"]);
    _context = nil;
    _gestureBindings = nil;
    _activeScene = nil;
    _pendingRelease = nil;
    _pendingReleaseAction = nil;
    os_unfair_lock_lock(&_frameLock);
    _latestFrame = (TrackpadFrame){0};
    os_unfair_lock_unlock(&_frameLock);
    _nativeStage = 0;
    _reportedStage = StageIdle;
    _requiresLift = NO;
    _nativePressure = 0;
    _stageTransition = 0;
    _gesture = GESTURE_INITIAL;
    _lastReadoutTime = 0;
    BOOL enabled = [defaults boolForKey:@"enabled"];
    _toggle.title = enabled ? L(@"Pause") : L(@"Enable");
    if (!_suspended && !_calibration.isRunning && (enabled || _testing || _pressureTimer)) {
        if (enabled || _testing) [_dragFilter start];
        else [_dragFilter startObservingPressure];
        _listening = trackpad_start(receiveFrame, (__bridge void *)self) == 1;
    }
    if (_testing) {
        _testStage.stringValue = _listening ? L(@"No contact") : L(@"Trackpad unavailable");
        _testReadout.stringValue = L(@"Stage source · macOS trackpad events");
    }
    [self windowFocusChanged:nil];
    [self updatePressureMap];
    [_panel reload];
    if (_trace) {
        fprintf(stdout, "listener=%d testing=%d dragFilter=%d pressureTap=%d source=native commit=%d contextMenu=%d\n",
            _listening, _testing, _dragFilter.available, _dragFilter.observingPressure, _commitTiming, _nativeMenuMode && !_testing);
        fflush(stdout);
    }
}

- (void)windowFocusChanged:(NSNotification *)notification {
    BOOL settingsFocused = NSApp.isActive && NSApp.keyWindow != nil && !_wheel.ownsKeyboardFocus;
    BOOL gesturesEnabled = [NSUserDefaults.standardUserDefaults boolForKey:@"enabled"];
    BOOL allowed = _listening && (_testing ? _testWindow.isKeyWindow : gesturesEnabled && !settingsFocused);
    atomic_store(&_canClaim, allowed);
    atomic_store(&_streamFrames, allowed && (_testing || _gesture.pending));
    if (!allowed) {
        _gesture = GESTURE_INITIAL;
        [_dragFilter finishContextMenu:NO];
        [_dragFilter endContactCapture];
        _context = nil;
        _pendingRelease = nil;
        _pendingReleaseAction = nil;
        [_wheel hide];
    }
    [self updateAccessStatus];
}

- (void)processFrame:(TrackpadFrame)frame stage:(PressStage)stage
                edge:(BOOL)edge claim:(DragClaim)claim transition:(BOOL)change {
    if (!_testing && !atomic_load(&_canClaim)) {
        _gesture = GESTURE_INITIAL;
        _context = nil;
        _pendingRelease = nil;
        _pendingReleaseAction = nil;
        return;
    }
    BOOL wasPending = _gesture.pending;
    if (_nativeMenuMode && !_testing) {
        BOOL start = edge && claim == DragClaimed;
        BOOL commit = gesture_step(&_gesture, frame, stage, start, _commitTiming);
        if (wasPending && !_gesture.pending) {
            [_dragFilter finishContextMenu:commit];
            [_dragFilter endContactCapture];
        }
        if (_trace && (start || (wasPending && !_gesture.pending))) {
            fprintf(stdout, "context-menu=%s native=%ld fingers=%d\n",
                start ? "opened" : (commit ? "released" : "cancelled"),
                (long)_nativeStage, frame.fingers);
            fflush(stdout);
        }
        return;
    }
    if (frame.fingers == 1 && (!_context || (edge && !wasPending && !_testing &&
        _context.pid != NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier))) {
        BOOL checkText = !_testing && ([_scenes[@"text"] count] || [_scenes[@"option:text"] count]);
        _context = [GestureContext captureText:checkText rememberSelection:_hasTranslationAction && !_testing];
        if (_testing) _activeScene = _testScene.selectedItem.representedObject ?: SceneKey(SceneDefault);
        else if (_context.applicationID && _applicationScenes[_context.applicationID])
            _activeScene = ApplicationSceneKey(_context.applicationID);
        else _activeScene = SceneKey(_context.scene);
    }

    BOOL startWheel = edge && (_testing || claim == DragClaimed);
    if (startWheel) {
        _alternate = (CGEventSourceFlagsState(kCGEventSourceStateCombinedSessionState) & kCGEventFlagMaskAlternate) != 0;
        _gestureBindings = BindingsForScene(_scenes, _activeScene, _alternate);
        _wheelScreenTop = NSMaxY(NSScreen.screens.firstObject.frame);
        _wheelSelection = GesturePress;
        [_wheel showBindings:_gestureBindings alternate:_alternate timing:_commitTiming
            centerRadius:_wheelCenterRadius at:NSEvent.mouseLocation preferActiveAppearance:!_testing];
        if (_trace) {
            NSRunningApplication *foreground = NSWorkspace.sharedWorkspace.frontmostApplication;
            fprintf(stdout, "wheel key=%d foreground=%d target=%d\n",
                _wheel.ownsKeyboardFocus, foreground.processIdentifier, _context.pid);
            fflush(stdout);
        }
        if (!_testing && claim == DragClaimed && _context.scene == SceneFinder) {
            NSArray *actions = [BindingsForScene(_scenes, _activeScene, NO).allValues
                arrayByAddingObjectsFromArray:BindingsForScene(_scenes, _activeScene, YES).allValues];
            for (NSDictionary *action in actions) {
                if ([action[@"type"] isEqualToString:@"airdrop"]) {
                    [_context captureFinderSelection];
                    break;
                }
            }
        }
    } else if (wasPending && frame.fingers >= 0 && frame.fingers <= 1) {
        BOOL alternate = (CGEventSourceFlagsState(kCGEventSourceStateCombinedSessionState) & kCGEventFlagMaskAlternate) != 0;
        if (alternate != _alternate) {
            _alternate = alternate;
            _gestureBindings = BindingsForScene(_scenes, _activeScene, _alternate);
            [_wheel updateBindings:_gestureBindings alternate:_alternate];
            if (_testing) [self history:_alternate ? L(@"Switched to the Option wheel") : L(@"Switched to the standard wheel")];
        }
    }
    BOOL commit = gesture_step(&_gesture, frame, stage, startWheel, _commitTiming);
    Gesture result = GestureNone;
    // A local Stage Test can run without an active event tap.
    if ((_gesture.pending || commit) && !_dragFilter.available)
        _wheelSelection = [_wheel updateCursor:NSEvent.mouseLocation];
    if (commit) result = _wheelSelection;
    if (!_gesture.pending && wasPending) {
        [_dragFilter endContactCapture];
        [_wheel hide];
    }

    if (_testing) {
        _testStage.stringValue = stageName(stage);
        _testReadout.stringValue = [NSString stringWithFormat:L(@"System stage %ld · Pressure %.3f · Transition %+.3f · Fingers %d"),
            (long)_nativeStage, _nativePressure, _stageTransition, MAX(0, frame.fingers)];
        if (change) [self history:[NSString stringWithFormat:@"%@%@", stageName(stage), edge ? L(@" · System B → C") : @""]];
        if (_trace && (change || result != GestureNone)) {
            fprintf(stdout, "stage=%d native=%ld x=%.4f y=%.4f edge=%d dragClaim=%d choice=%s pending=%d\n",
                stage, (long)_nativeStage, frame.x, frame.y, edge, claim, GestureKey(result).UTF8String, _gesture.pending);
            fflush(stdout);
        }
    }
    if (result != GestureNone && (!_testing || _testWindow.isKeyWindow)) {
        NSDictionary *action = _gestureBindings[GestureKey(result)];
        NSString *type = action[@"type"];
        // Synthetic clicks must follow the physical click release.
        if (!_testing && ([@[@"finderMenu", @"mouseClick", @"advancedClick"] containsObject:type] ||
            (result != GesturePress && [type isEqualToString:@"airdrop"]))) {
            _pendingRelease = _context;
            _pendingReleaseGesture = result;
            _pendingReleaseAction = action;
        } else {
            [self runAction:action gesture:result context:_context];
        }
    }
    if (frame.fingers == 0) [self finishPendingRelease];
    else if (frame.fingers != 1) {
        _pendingRelease = nil;
        _pendingReleaseAction = nil;
    }
    if (frame.fingers != 1) _context = nil;
}

- (void)finishPendingRelease {
    if (!_pendingRelease) return;
    GestureContext *context = _pendingRelease;
    Gesture gesture = _pendingReleaseGesture;
    NSDictionary *action = _pendingReleaseAction;
    _pendingRelease = nil;
    _pendingReleaseAction = nil;
    unsigned generation = atomic_load_explicit(&_generation, memory_order_relaxed);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 80 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        if (generation != atomic_load_explicit(&self->_generation, memory_order_relaxed)) return;
        [self runAction:action gesture:gesture context:context];
    });
}
- (void)runAction:(NSDictionary *)action gesture:(Gesture)gesture context:(GestureContext *)context {
    NSString *gestureLabel = GestureName(gesture);
    if (!action || [action[@"type"] isEqualToString:@"disabled"]) {
        if (_testing) {
            NSString *entry = action ? [NSString stringWithFormat:@"%@ → %@", gestureLabel, ActionTitle(action)] :
                [NSString stringWithFormat:L(@"%@ · Unassigned"), gestureLabel];
            [self history:entry];
        }
        return;
    }
    BOOL testing = _testing;
    NSString *type = action[@"type"];
    BOOL emitsKeys = [@[@"keys", @"copy", @"preview"] containsObject:type];
    if (testing) [self history:[NSString stringWithFormat:@"%@ → %@", gestureLabel, ActionTitle(action)]];
    [_runner perform:action context:context test:testing completion:^(NSString *error) {
        if (error) {
            if (testing && self->_testing) self->_testStatus.stringValue = error;
            else self->_status.title = error;
        } else if (testing && self->_testing && !emitsKeys) {
            self->_testStatus.stringValue = [NSString stringWithFormat:L(@"Recognized %@. This action was simulated."), ActionTitle(action)];
        } else if (!testing && !self->_testing) {
            self->_status.title = [NSString stringWithFormat:L(@"Last action · %@"), gestureLabel];
        }
        if (self->_trace) {
            fprintf(stdout, "action=%s kind=%s test=%d result=%s\n",
                    GestureKey(gesture).UTF8String, type.UTF8String, testing, error ? "error" : "submitted");
            fflush(stdout);
        }
    }];
}

- (void)toggle {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults setBool:![defaults boolForKey:@"enabled"] forKey:@"enabled"];
    [self refreshSettings];
}

- (void)openPanel {
    if (!_panel) {
        _panel = [ControlPanel new];
        __weak MagicTouch *app = self;
        _panel.settingsChanged = ^{ [app refreshSettings]; };
        _panel.languageChanged = ^{
            // Finish handling the popup before replacing its window.
            dispatch_async(dispatch_get_main_queue(), ^{ [app applyLanguage]; });
        };
        _panel.openStageTest = ^{ [app openTest]; };
        _panel.openCalibration = ^{ [app openCalibration]; };
        _panel.openPressureMap = ^{ [app openPressureMap]; };
        _panel.requestAccess = ^{ [app requestAccess]; };
        _panel.recheckAccess = ^{ [app refreshSettings]; };
    }
    [_panel reload];
    [_panel showWindow:nil];
    [_panel.window makeKeyAndOrderFront:nil];
    [NSApp activate];
    [self updateAccessStatus];
}

- (void)applyLanguage {
    NSPoint origin = _panel.window.frame.origin;
    [_panel close];
    _panel = nil;
    [self rebuildStatusMenu];
    if (_testWindow) {
        _testWindow.title = L(@"MagicTouch Stage Test");
        _testSceneLabel.stringValue = L(@"Test scene");
        _testClear.title = L(@"Clear History");
        _testStatus.stringValue = L(@"Shortcuts stay in this window. Other actions are simulated.");
    }
    if (_pressureWindow) {
        _pressureWindow.title = L(@"MagicTouch Pressure Map");
        _pressureMap = [self makePressureMap:_pressureWindow.contentView.bounds];
        _pressureWindow.contentView = _pressureMap;
    }
    [self refreshSettings];
    [self openPanel];
    [_panel.window setFrameOrigin:origin];
}

- (void)updateAccessStatus {
    BOOL accessibility = AXIsProcessTrusted();
    BOOL posting = CGPreflightPostEventAccess();
    NSString *permission = [NSString stringWithFormat:L(@"Accessibility %@ · Event posting %@"),
        accessibility ? L(@"Allowed") : L(@"Not allowed"), posting ? L(@"Allowed") : L(@"Not allowed")];
    NSString *state;
    if (_calibration.isRunning) state = L(@"Calibration is using the trackpad. Close it to resume gestures.");
    else if (_suspended) state = L(@"Paused");
    else if (_testing) state = L(@"Stage Test is open. Close it to resume global gestures.");
    else if (![NSUserDefaults.standardUserDefaults boolForKey:@"enabled"]) state = L(@"Gestures are disabled");
    else if (!accessibility) state = L(@"Allow this copy in Accessibility, then recheck access.");
    else if (!_listening) state = L(@"Trackpad unavailable");
    else if (!_dragFilter.available) state = L(@"Global event interception could not start. Recheck access.");
    else if (_nativeMenuMode && !posting) state = L(@"3D Touch Mode requires permission to post events.");
    else if (!atomic_load(&_canClaim)) state = L(@"Switch to another app to use gestures, or open Stage Test.");
    else state = _nativeMenuMode ? L(@"3D Touch Mode enabled") : L(@"Global gestures enabled");
    _status.title = state;
    _permissionStatus.title = permission;
    [_panel showAccessStatus:permission ready:accessibility && posting gestureStatus:state];
}

- (void)requestAccess {
    if (!AXIsProcessTrusted()) {
        NSDictionary *options = @{(__bridge NSString *)kAXTrustedCheckOptionPrompt: @YES};
        AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)options);
    } else if (!CGPreflightPostEventAccess()) {
        CGRequestPostEventAccess();
    }
    [NSWorkspace.sharedWorkspace openURL:
        [NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"]];
}

- (void)applicationDidBecomeActive:(NSNotification *)notification {
    if (_listening && (_testing || [NSUserDefaults.standardUserDefaults boolForKey:@"enabled"])) [_dragFilter start];
    else if (_listening && _pressureTimer) [_dragFilter startObservingPressure];
    [self windowFocusChanged:nil];
}

- (void)applicationDidResignActive:(NSNotification *)notification {
    [self windowFocusChanged:nil];
}

- (BOOL)applicationShouldHandleReopen:(NSApplication *)application hasVisibleWindows:(BOOL)visible {
    if (!visible) [self openPanel];
    return YES;
}

- (void)suspend:(NSNotification *)notification { _suspended = YES; [self refreshSettings]; }
- (void)resume:(NSNotification *)notification { _suspended = NO; [self refreshSettings]; }

- (PressureMap *)makePressureMap:(NSRect)frame {
    PressureMap *map = [[PressureMap alloc] initWithFrame:frame];
    __weak MagicTouch *weakSelf = self;
    map.recordAction = ^{ [weakSelf togglePressureRecording]; };
    map.recording = _lastPressureRecording;
    return map;
}

- (void)togglePressureRecording {
    if (_pressureFrames) {
        [self finishPressureRecording];
        return;
    }
    if (!_listening) return;
    _pressureStages = [NSMutableData data];
    os_unfair_lock_lock(&_frameLock);
    _pressureRecordStart = NSProcessInfo.processInfo.systemUptime;
    PressureRecordedFrame initial = {0, _latestFrame};
    _pressureFrames = [NSMutableData dataWithBytes:&initial length:sizeof(initial)];
    os_unfair_lock_unlock(&_frameLock);
    [_pressureMap updateRecordingActive:YES available:YES];
}

- (void)finishPressureRecording {
    os_unfair_lock_lock(&_frameLock);
    NSTimeInterval duration = NSProcessInfo.processInfo.systemUptime - _pressureRecordStart;
    NSData *frames = _pressureFrames;
    _pressureFrames = nil;
    os_unfair_lock_unlock(&_frameLock);
    _lastPressureRecording = [[PressureRecording alloc] initWithFrames:frames stages:_pressureStages duration:duration];
    _pressureStages = nil;
    _pressureMap.recording = _lastPressureRecording;
    [_pressureMap updateRecordingActive:NO available:_listening];
}

- (void)openPressureMap {
    if (!_pressureWindow) {
        NSScreen *screen = NSScreen.mainScreen;
        NSSize available = screen.visibleFrame.size;
        CGFloat width = available.width > 0 ? MIN(1000, available.width - 48) : 1000;
        CGFloat height = available.height > 0 ? MIN(640, available.height - 64) : 640;
        NSRect frame = NSMakeRect(0, 0, MAX(650, width), MAX(470, height));
        _pressureWindow = [[NSWindow alloc] initWithContentRect:frame
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable |
                      NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
        _pressureWindow.title = L(@"MagicTouch Pressure Map");
        _pressureWindow.releasedWhenClosed = NO;
        _pressureWindow.contentMinSize = NSMakeSize(650, 470);
        _pressureWindow.delegate = self;
        _pressureMap = [self makePressureMap:frame];
        _pressureWindow.contentView = _pressureMap;
        [_pressureWindow center];
    }
    [_pressureWindow deminiaturize:nil];
    [_pressureWindow makeKeyAndOrderFront:nil];
    [NSApp activate];
    if (!_pressureTimer) {
        __weak MagicTouch *weakSelf = self;
        _pressureTimer = [NSTimer timerWithTimeInterval:1.0 / 30 repeats:YES block:^(NSTimer *timer) {
            [weakSelf updatePressureMap];
        }];
        _pressureTimer.tolerance = 0.003;
        [NSRunLoop.mainRunLoop addTimer:_pressureTimer forMode:NSRunLoopCommonModes];
        if (!_listening && !_suspended && !_calibration.isRunning) [self refreshSettings];
    }
    [self updatePressureMap];
}

- (void)updatePressureMap {
    if (!_pressureTimer || _pressureWindow.isMiniaturized) return;
    NSString *message = nil;
    if (_calibration.isRunning) message = L(@"Calibration is using the trackpad.");
    else if (_suspended) message = L(@"Trackpad sampling is paused.");
    else if (!_listening) message = L(@"Trackpad unavailable");
    [_pressureMap showFrame:[self latestFrame] unavailable:message];
    [_pressureMap updateRecordingActive:_pressureFrames != nil available:_listening];
}

- (void)openCalibration {
    if (_calibration.isRunning) {
        [[NSRunningApplication runningApplicationWithProcessIdentifier:_calibration.processIdentifier]
            activateWithOptions:0];
        return;
    }
    NSURL *tool = [NSBundle.mainBundle.bundleURL URLByAppendingPathComponent:@"Contents/Helpers/haptic-calibration"];
    NSString *folder = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/MagicTouch"];
    NSError *error;
    if (![NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:&error]) {
        _status.title = error.localizedDescription;
        return;
    }
    NSTask *task = [NSTask new];
    task.executableURL = tool;
    task.arguments = @[@"-outputDirectory", folder, @"-interfaceLanguage", CurrentInterfaceLanguage()];
    __weak MagicTouch *weakSelf = self;
    task.terminationHandler = ^(NSTask *finished) {
        dispatch_async(dispatch_get_main_queue(), ^{
            MagicTouch *app = weakSelf;
            if (!app || app->_calibration != finished) return;
            app->_calibration = nil;
            [app refreshSettings];
        });
    };
    if ([task launchAndReturnError:&error]) {
        _calibration = task;
        [self refreshSettings];
    } else {
        _status.title = error.localizedDescription;
    }
}

- (NSTextField *)testLabel:(NSString *)text frame:(NSRect)frame {
    NSTextField *label = [NSTextField labelWithString:text];
    label.frame = frame;
    [_testWindow.contentView addSubview:label];
    return label;
}

- (void)openTest {
    if (_calibration.isRunning) {
        [[NSRunningApplication runningApplicationWithProcessIdentifier:_calibration.processIdentifier] activateWithOptions:0];
        return;
    }
    if (!_testWindow) {
        _testWindow = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,610,455)
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
        _testWindow.title = L(@"MagicTouch Stage Test");
        _testWindow.releasedWhenClosed = NO;
        _testWindow.delegate = self;
        _testWindow.contentView = [[StageTestView alloc] initWithFrame:_testWindow.contentView.bounds];
        _testWindow.contentView.pressureConfiguration =
            [[NSPressureConfiguration alloc] initWithPressureBehavior:NSPressureBehaviorPrimaryDeepClick];
        _testStage = [self testLabel:L(@"No contact") frame:NSMakeRect(24,377,552,41)];
        _testStage.font = [NSFont systemFontOfSize:29 weight:NSFontWeightSemibold];
        _testReadout = [self testLabel:@"" frame:NSMakeRect(24,345,552,25)];
        _testStatus = [self testLabel:L(@"Shortcuts stay in this window. Other actions are simulated.") frame:NSMakeRect(24,308,552,26)];
        _testSceneLabel = [self testLabel:L(@"Test scene") frame:NSMakeRect(24,264,75,24)];
        _testScene = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(101,262,205,29) pullsDown:NO];
        PopulateScenePicker(_testScene, _applicationScenes);
        _testScene.target = self;
        _testScene.action = @selector(refreshSettings);
        [_testWindow.contentView addSubview:_testScene];
        _testClear = [NSButton buttonWithTitle:L(@"Clear History") target:self action:@selector(clearHistory)];
        _testClear.frame = NSMakeRect(469,260,118,32);
        [_testWindow.contentView addSubview:_testClear];

        NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(24,23,562,224)];
        scroll.borderType = NSBezelBorder;
        scroll.hasVerticalScroller = YES;
        _historyView = [[NSTextView alloc] initWithFrame:scroll.contentView.bounds];
        _historyView.editable = NO;
        _historyView.font = [NSFont monospacedSystemFontOfSize:13 weight:NSFontWeightRegular];
        scroll.documentView = _historyView;
        [_testWindow.contentView addSubview:scroll];
        _history = [NSMutableArray array];
        [_testWindow center];
        __weak MagicTouch *app = self;
        _testMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown | NSEventMaskKeyUp
            handler:^NSEvent *(NSEvent *event) { return app ? [app receiveTestEvent:event] : event; }];
    }
    if (!_testing) {
        [self stop];
        _testing = YES;
        [self refreshSettings];
    }
    [_testWindow makeKeyAndOrderFront:nil];
    [NSApp activate];
}

- (NSEvent *)receiveTestEvent:(NSEvent *)event {
    if (event.keyCode == kVK_Escape && _consumeTestEscapeUp) {
        if (event.type == NSEventTypeKeyUp) _consumeTestEscapeUp = NO;
        return nil;
    }
    if (_testing && event.window == _testWindow && event.type == NSEventTypeKeyDown &&
        event.keyCode == kVK_Escape && !event.isARepeat && [self cancelWheel]) {
        _consumeTestEscapeUp = YES;
        return nil;
    }
    if (!_testing || event.window != _testWindow || !event.CGEvent ||
        CGEventGetIntegerValueField(event.CGEvent, kCGEventSourceUserData) != ShortcutTestTag) return event;
    if (event.type == NSEventTypeKeyDown) {
        _receivedDown = YES;
    } else if (_receivedDown) {
        _receivedDown = NO;
        _testStatus.stringValue = [NSString stringWithFormat:L(@"Received %lu key down/up pairs"), (unsigned long)++_received];
        [self history:[NSString stringWithFormat:L(@"Received %@"), ShortcutChordTitle(event.keyCode, event.modifierFlags, event.charactersIgnoringModifiers)]];
    }
    return nil;
}

- (void)history:(NSString *)line {
    [_history addObject:line];
    if (_history.count > 150) [_history removeObjectAtIndex:0];
    _historyView.string = [_history componentsJoinedByString:@"\n"];
    [_historyView scrollRangeToVisible:NSMakeRange(_historyView.string.length, 0)];
}

- (void)clearHistory {
    [_history removeAllObjects];
    _historyView.string = @"";
    _received = 0;
}

- (void)windowWillClose:(NSNotification *)notification {
    if (notification.object == _pressureWindow) {
        if (_pressureFrames) [self finishPressureRecording];
        [_pressureTimer invalidate];
        _pressureTimer = nil;
        [_pressureMap resetRipples];
        if (!_testing && ![NSUserDefaults.standardUserDefaults boolForKey:@"enabled"]) [self refreshSettings];
        return;
    }
    if (notification.object != _testWindow) return;
    [self stop];
    _testing = NO;
    [self refreshSettings];
}

- (void)applicationWillTerminate:(NSNotification *)notification {
    [_pressureTimer invalidate];
    if (_testMonitor) [NSEvent removeMonitor:_testMonitor];
    if (_localPressureMonitor) [NSEvent removeMonitor:_localPressureMonitor];
    [self stop];
}
@end

int main(void) {
    @autoreleasepool {
        NSApplication *app = NSApplication.sharedApplication;
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        MagicTouch *delegate = [MagicTouch new];
        app.delegate = delegate;
        [app run];
    }
}
