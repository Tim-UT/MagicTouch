#import "DragFilter.h"
#include <stdatomic.h>
#include <math.h>
#import <Carbon/Carbon.h>

enum { ButtonDown = 1, WheelCapture = 2, CaptureUntilLift = 4 };

static unsigned heldCapture(unsigned state) {
    return state & CaptureUntilLift ? WheelCapture | CaptureUntilLift : 0;
}

@implementation DragFilter {
    atomic_uint _state;
    atomic_bool _available;
    CFMachPortRef _tap;
    CFRunLoopSourceRef _source;
    CGEventRef _deferredDown;
    BOOL _dropLeftUp;
    BOOL _dropEscapeUp;
    BOOL _contextMenu;
    BOOL _contextMoved;
    CGPoint _contextAnchor;
    CGPoint _contextPoint;
    pid_t _contextPID;
}

// Hammerspoon 1 unwraps Quartz gesture events to inspect AppKit pressure stages.
static const CGEventType QuartzGesture = (CGEventType)NSEventTypeGesture;

static void releaseDeferredDown(DragFilter *filter, CGEventTapProxy proxy) {
    if (!filter->_deferredDown) return;
    CGEventTapPostEvent(proxy, filter->_deferredDown);
    CFRelease(filter->_deferredDown);
    filter->_deferredDown = NULL;
}

static CGEventRef contextMove(DragFilter *filter, CGEventRef event) {
    CGPoint p = CGEventGetLocation(event);
    filter->_contextPoint = p;
    if (hypot(p.x - filter->_contextAnchor.x, p.y - filter->_contextAnchor.y) >= 2)
        filter->_contextMoved = YES;
    CGEventSetType(event, kCGEventRightMouseDragged);
    CGEventSetIntegerValueField(event, kCGMouseEventButtonNumber, kCGMouseButtonRight);
    CGEventSetIntegerValueField(event, kCGMouseEventClickState, 1);
    return event;
}

static CGEventRef contextButton(CGEventType type, CGPoint point, CGEventFlags flags) {
    CGEventRef event = CGEventCreateMouseEvent(NULL, type, point, kCGMouseButtonRight);
    if (event) {
        CGEventSetFlags(event, flags);
        CGEventSetIntegerValueField(event, kCGMouseEventClickState, 1);
    }
    return event;
}

static CGEventRef filterMouse(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *context) {
    DragFilter *filter = (__bridge DragFilter *)context;
    if (type == QuartzGesture) {
        @autoreleasepool {
            NSEvent *pressure = [NSEvent eventWithCGEvent:event];
            if (pressure.type == NSEventTypePressure) {
                if (filter.pressureChanged) filter.pressureChanged(pressure);
                if (filter->_contextMenu && pressure.stage == 2) return NULL;
            }
        }
        return event;
    }
    switch (type) {
        case kCGEventKeyDown:
            if (CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode) == kVK_Escape) {
                if (filter->_dropEscapeUp) return NULL;
                if (!CGEventGetIntegerValueField(event, kCGKeyboardEventAutorepeat) &&
                    filter.cancelWheel && filter.cancelWheel()) {
                    filter->_dropEscapeUp = YES;
                    return NULL;
                }
            }
            break;
        case kCGEventKeyUp:
            if (filter->_dropEscapeUp && CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode) == kVK_Escape) {
                filter->_dropEscapeUp = NO;
                return NULL;
            }
            break;
        case kCGEventLeftMouseDown:
            atomic_store(&filter->_state, ButtonDown | heldCapture(atomic_load(&filter->_state)));
            if (filter->_contextMenu) {
                filter->_dropLeftUp = YES;
                return NULL;
            }
            if (filter.available && filter.shouldDeferClick && filter.shouldDeferClick()) {
                releaseDeferredDown(filter, proxy);
                filter->_deferredDown = CGEventCreateCopy(event);
                if (filter->_deferredDown) return NULL;
            }
            break;
        case kCGEventLeftMouseUp: {
            releaseDeferredDown(filter, proxy);
            atomic_store(&filter->_state, heldCapture(atomic_load(&filter->_state)));
            BOOL drop = filter->_dropLeftUp;
            filter->_dropLeftUp = NO;
            if (filter.buttonReleased) filter.buttonReleased();
            if (drop) return NULL;
            break;
        }
        case kCGEventLeftMouseDragged: {
            if (!filter.available) break;
            if (filter->_contextMenu) return contextMove(filter, event);
            if (filter->_dropLeftUp) return NULL;
            releaseDeferredDown(filter, proxy);
            if (atomic_load(&filter->_state) & WheelCapture) {
                // Keep moving the system pointer without delivering a left drag.
                CGEventSetType(event, kCGEventMouseMoved);
                CGEventSetIntegerValueField(event, kCGMouseEventClickState, 0);
                CGEventSetDoubleValueField(event, kCGMouseEventPressure, 0);
                if (filter.pointerMoved) filter.pointerMoved(CGEventGetLocation(event));
            }
            break;
        }
        case kCGEventMouseMoved:
            if (filter->_contextMenu) return contextMove(filter, event);
            if (filter.pointerMoved) filter.pointerMoved(CGEventGetLocation(event));
            break;
        case kCGEventTapDisabledByTimeout:
        case kCGEventTapDisabledByUserInput:
            atomic_store(&filter->_state, 0);
            releaseDeferredDown(filter, proxy);
            filter->_dropLeftUp = NO;
            filter->_dropEscapeUp = NO;
            if (filter.interrupted) filter.interrupted();
            if (filter->_tap) CGEventTapEnable(filter->_tap, true);
            break;
        default:
            break;
    }
    return event;
}

- (instancetype)init {
    if ((self = [super init])) {
        atomic_init(&_state, 0);
        atomic_init(&_available, false);
    }
    return self;
}

- (BOOL)available { return atomic_load(&_available); }
- (BOOL)observingPressure { return _tap != NULL; }

- (void)start {
    [self startWithFiltering:AXIsProcessTrusted()];
}

- (void)startObservingPressure {
    [self startWithFiltering:NO];
}

- (void)startWithFiltering:(BOOL)canFilter {
    if (_tap) {
        if (!canFilter || self.available) return;
        [self stop];
    }
    CGEventMask mask = CGEventMaskBit(kCGEventLeftMouseUp) | CGEventMaskBit(QuartzGesture);
    if (canFilter) mask |= CGEventMaskBit(kCGEventLeftMouseDown) | CGEventMaskBit(kCGEventLeftMouseDragged) |
        CGEventMaskBit(kCGEventKeyDown) | CGEventMaskBit(kCGEventKeyUp) | CGEventMaskBit(kCGEventMouseMoved);
    _tap = CGEventTapCreate(kCGSessionEventTap, kCGHeadInsertEventTap,
                            canFilter ? kCGEventTapOptionDefault : kCGEventTapOptionListenOnly,
                            mask, filterMouse, (__bridge void *)self);
    if (!_tap) return;
    _source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, _tap, 0);
    if (!_source) {
        CFMachPortInvalidate(_tap);
        CFRelease(_tap);
        _tap = NULL;
        return;
    }
    CFRunLoopAddSource(CFRunLoopGetMain(), _source, kCFRunLoopCommonModes);
    CGEventTapEnable(_tap, true);
    atomic_store(&_available, canFilter);
}

- (DragClaim)claimUntilLift:(BOOL)holdAcrossClicks {
    if (!self.available) return DragFilterUnavailable;
    atomic_fetch_or(&_state, WheelCapture | (holdAcrossClicks ? CaptureUntilLift : 0));
    return DragClaimed;
}

- (DragClaim)beginContextMenu {
    if (!self.available || !CGPreflightPostEventAccess()) return DragFilterUnavailable;
    if (!_deferredDown || _contextMenu) return DragAlreadyStarted;
    CGPoint anchor = CGEventGetLocation(_deferredDown);
    CGEventRef rightDown = contextButton(kCGEventRightMouseDown, anchor, CGEventGetFlags(_deferredDown));
    if (!rightDown) return DragFilterUnavailable;
    CFRelease(_deferredDown);
    _deferredDown = NULL;
    _dropLeftUp = YES;
    _contextMenu = YES;
    _contextMoved = NO;
    _contextAnchor = _contextPoint = anchor;
    _contextPID = NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
    CGEventPost(kCGHIDEventTap, rightDown);
    CFRelease(rightDown);
    return DragClaimed;
}

- (void)finishContextMenu:(BOOL)commit {
    if (!_contextMenu) return;
    _contextMenu = NO;
    BOOL sameApp = _contextPID == NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
    BOOL select = commit && sameApp && _contextMoved;
    if (!select && sameApp && _contextPID > 0) {
        // End native tracking before releasing the synthetic button over a menu item.
        CGEventRef down = CGEventCreateKeyboardEvent(NULL, kVK_Escape, true);
        CGEventRef up = CGEventCreateKeyboardEvent(NULL, kVK_Escape, false);
        if (down && up) {
            CGEventSetFlags(down, 0);
            CGEventSetFlags(up, 0);
            CGEventPostToPid(_contextPID, down);
            CGEventPostToPid(_contextPID, up);
        }
        if (down) CFRelease(down);
        if (up) CFRelease(up);
    }
    CGPoint point = select ? _contextPoint : _contextAnchor;
    CGEventRef rightUp = contextButton(kCGEventRightMouseUp, point, 0);
    if (rightUp) {
        CGEventPost(kCGHIDEventTap, rightUp);
        CFRelease(rightUp);
    }
}

- (void)endContactCapture {
    unsigned state = atomic_load(&_state);
    do {
        unsigned clear = CaptureUntilLift | ((state & ButtonDown) ? 0 : WheelCapture);
        if (atomic_compare_exchange_weak(&_state, &state, state & ~clear)) return;
    } while (true);
}

- (void)stop {
    [self finishContextMenu:NO];
    if (_deferredDown) {
        CFRelease(_deferredDown);
        _deferredDown = NULL;
    }
    _dropLeftUp = NO;
    _dropEscapeUp = NO;
    atomic_store(&_available, false);
    atomic_store(&_state, 0);
    if (_source) {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), _source, kCFRunLoopCommonModes);
        CFRelease(_source);
        _source = NULL;
    }
    if (_tap) {
        CFMachPortInvalidate(_tap);
        CFRelease(_tap);
        _tap = NULL;
    }
}
@end
