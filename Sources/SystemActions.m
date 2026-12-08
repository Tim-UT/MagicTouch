#import "SystemActions.h"
#import "Actions.h"
#import "Localization.h"
#import "MenuActions.h"
#import <IOKit/IOKitLib.h>
#import <IOKit/hidsystem/IOHIDLib.h>
#import <IOKit/hidsystem/IOHIDShared.h>
#import <IOKit/hidsystem/ev_keymap.h>
#import <math.h>

NSArray<NSDictionary *> *SystemActionPresets(void) {
    return @[
        @{@"type": @"horizontalScroll", @"title": @"Scroll Left", @"delta": @120},
        @{@"type": @"horizontalScroll", @"title": @"Scroll Right", @"delta": @(-120)},
        @{@"type": @"mouseClick", @"title": @"Middle Click", @"button": @(kCGMouseButtonCenter)},
        @{@"type": @"advancedClick", @"title": @"Advanced Click…"},
        @{@"type": @"pointerSpeed", @"title": @"Set Mouse Pointer Speed…"},
        @{@"type": @"mediaKey", @"title": @"Volume Up", @"key": @(NX_KEYTYPE_SOUND_UP)},
        @{@"type": @"mediaKey", @"title": @"Volume Down", @"key": @(NX_KEYTYPE_SOUND_DOWN)},
        @{@"type": @"mediaKey", @"title": @"Mute or Unmute", @"key": @(NX_KEYTYPE_MUTE)},
        @{@"type": @"mediaKey", @"title": @"Play or Pause", @"key": @(NX_KEYTYPE_PLAY)},
        @{@"type": @"mediaKey", @"title": @"Next Track", @"key": @(NX_KEYTYPE_FAST)},
        @{@"type": @"mediaKey", @"title": @"Previous Track", @"key": @(NX_KEYTYPE_REWIND)},
        @{@"type": @"systemApp", @"title": @"Calculator", @"bundles": @[@"com.apple.calculator"]},
        @{@"type": @"systemApp", @"title": @"Apps / Launchpad", @"bundles": @[@"com.apple.apps.launcher", @"com.apple.launchpad"]},
        @{@"type": @"dictation", @"title": @"Start Dictation"},
        @{@"type": @"openFile", @"title": @"Open File…"},
        @{@"type": @"openFolder", @"title": @"Open Folder…"},
        @{@"type": @"openURL", @"title": @"Open Web Page…"},
        @{@"type": @"runShortcut", @"title": @"Run Apple Shortcut…"},
        @{@"type": @"runShortcut", @"title": @"Do Not Disturb via Shortcut…"},
        @{@"type": @"record", @"title": @"Record a Keystroke Sequence"},
        @{@"type": @"app", @"title": @"Open App"},
        @{@"type": @"maximize", @"title": @"Maximize Window"},
        @{@"type": @"tileLeft", @"title": @"Tile Window Left"},
        @{@"type": @"tileRight", @"title": @"Tile Window Right"},
        @{@"type": @"disabled", @"title": @"Do Nothing"},
    ];
}

BOOL SystemActionNeedsSettings(NSString *type) {
    return [@[@"advancedClick", @"pointerSpeed", @"openFile", @"openFolder", @"openURL", @"runShortcut"] containsObject:type];
}

NSURL *SystemActionWebURL(NSString *value) {
    if (!value.length) return nil;
    NSURLComponents *parts = [NSURLComponents componentsWithString:value];
    return [@[@"https", @"http"] containsObject:parts.scheme.lowercaseString ?: @""] && parts.host.length ? parts.URL : nil;
}

static NSEvent *MediaKeyEvent(int key, BOOL down) {
    // Auxiliary control events pack the key ID above the key-down or key-up state.
    NSInteger data = (key << 16) | ((down ? NX_KEYDOWN : NX_KEYUP) << 8);
    return [NSEvent otherEventWithType:NSEventTypeSystemDefined location:NSZeroPoint modifierFlags:0
        timestamp:0 windowNumber:0 context:nil subtype:NX_SUBTYPE_AUX_CONTROL_BUTTONS data1:data data2:-1];
}

static NSString *PostPointerAction(NSDictionary *action) {
    CGEventRef position = CGEventCreate(NULL);
    if (!position) return L(@"Could not read the pointer position");
    CGPoint point = CGEventGetLocation(position);
    CFRelease(position);

    if ([action[@"type"] isEqualToString:@"horizontalScroll"]) {
        CGEventRef scroll = CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitPixel, 2, 0, [action[@"delta"] intValue]);
        if (!scroll) return L(@"Could not create the mouse event");
        CGEventSetLocation(scroll, point);
        CGEventSetFlags(scroll, 0);
        CGEventPost(kCGHIDEventTap, scroll);
        CFRelease(scroll);
        return nil;
    }

    NSInteger button = [action[@"button"] integerValue];
    if (button < kCGMouseButtonLeft || button > kCGMouseButtonCenter) return L(@"Choose a mouse button");
    const CGEventType downTypes[] = {kCGEventLeftMouseDown, kCGEventRightMouseDown, kCGEventOtherMouseDown};
    const CGEventType upTypes[] = {kCGEventLeftMouseUp, kCGEventRightMouseUp, kCGEventOtherMouseUp};
    CGEventRef down = CGEventCreateMouseEvent(NULL, downTypes[button], point, (CGMouseButton)button);
    CGEventRef up = CGEventCreateMouseEvent(NULL, upTypes[button], point, (CGMouseButton)button);
    BOOL ready = down && up;
    if (ready) {
        CGEventFlags flags = [action[@"flags"] unsignedLongLongValue] & ShortcutModifiers;
        CGEventSetFlags(down, flags);
        CGEventSetFlags(up, flags);
        CGEventSetIntegerValueField(down, kCGMouseEventClickState, 1);
        CGEventSetIntegerValueField(up, kCGMouseEventClickState, 1);
        CGEventPost(kCGHIDEventTap, down);
        CGEventPost(kCGHIDEventTap, up);
    }
    if (down) CFRelease(down);
    if (up) CFRelease(up);
    return ready ? nil : L(@"Could not create the mouse event");
}

static NSString *SetPointerSpeed(NSNumber *speed) {
    double value = speed.doubleValue;
    if (!speed || !isfinite(value) || value < 0 || value > 3) return L(@"Choose a mouse pointer speed");
    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"));
    if (!service) return L(@"Mouse pointer speed is unavailable");
    io_connect_t connection = IO_OBJECT_NULL;
    kern_return_t status = IOServiceOpen(service, mach_task_self(), kIOHIDParamConnectType, &connection);
    IOObjectRelease(service);
    if (status == KERN_SUCCESS) {
        status = IOHIDSetMouseAcceleration(connection, value);
        IOServiceClose(connection);
    }
    return status == KERN_SUCCESS ? nil : L(@"Mouse pointer speed is unavailable");
}

BOOL RunSystemAction(NSDictionary *action, BOOL test, void (^completion)(NSString *)) {
    NSString *type = action[@"type"];
    if (![@[@"horizontalScroll", @"mouseClick", @"advancedClick", @"mediaKey", @"pointerSpeed",
           @"systemApp", @"dictation", @"openFile", @"openFolder", @"openURL", @"runShortcut"] containsObject:type]) return NO;
    if (test) { completion(nil); return YES; }

    if ([@[@"horizontalScroll", @"mouseClick", @"advancedClick", @"mediaKey"] containsObject:type]) {
        if (!CGPreflightPostEventAccess()) { completion(L(@"macOS has not allowed shortcut delivery")); return YES; }
        if ([type isEqualToString:@"mediaKey"]) {
            int key = [action[@"key"] intValue];
            NSEvent *down = MediaKeyEvent(key, YES);
            NSEvent *up = MediaKeyEvent(key, NO);
            if (down.CGEvent && up.CGEvent) {
                CGEventPost(kCGHIDEventTap, down.CGEvent);
                CGEventPost(kCGHIDEventTap, up.CGEvent);
                completion(nil);
            } else completion(L(@"Could not create the media key event"));
        } else completion(PostPointerAction(action));
    } else if ([type isEqualToString:@"pointerSpeed"]) {
        completion(SetPointerSpeed(action[@"speed"]));
    } else if ([type isEqualToString:@"dictation"]) {
        RunDictation(NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier, completion);
    } else if ([type isEqualToString:@"runShortcut"]) {
        NSString *name = action[@"shortcutName"];
        if (!name.length) { completion(L(@"Enter the name of a shortcut")); return YES; }
        NSTask *task = [NSTask new];
        task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/shortcuts"];
        task.arguments = @[@"run", @"--", name];
        task.standardInput = NSFileHandle.fileHandleWithNullDevice;
        task.standardOutput = NSFileHandle.fileHandleWithNullDevice;
        task.standardError = NSFileHandle.fileHandleWithNullDevice;
        task.terminationHandler = ^(NSTask *finished) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(finished.terminationStatus == 0 ? nil : L(@"Could not run the shortcut. Check its name and permissions in Shortcuts."));
            });
        };
        NSError *error;
        if (![task launchAndReturnError:&error]) completion(error.localizedDescription);
    } else {
        NSURL *url = nil;
        if ([type isEqualToString:@"systemApp"]) {
            for (NSString *bundle in action[@"bundles"]) {
                url = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:bundle];
                if (url) break;
            }
        } else if ([type isEqualToString:@"openURL"]) {
            url = SystemActionWebURL(action[@"url"]);
        } else {
            NSString *path = action[@"resource"];
            BOOL directory = NO;
            if (path.length && [NSFileManager.defaultManager fileExistsAtPath:path isDirectory:&directory] &&
                directory == [type isEqualToString:@"openFolder"])
                url = [NSURL fileURLWithPath:path isDirectory:directory];
        }
        completion(url && [NSWorkspace.sharedWorkspace openURL:url] ? nil : L(@"Could not open the selected item"));
    }
    return YES;
}
