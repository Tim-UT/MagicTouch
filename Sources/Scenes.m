#import "Localization.h"
#import "Scenes.h"

NSString *SceneName(GestureScene scene) {
    return @[L(@"Default"), L(@"Selected Text"), L(@"App Window"), L(@"Finder Files")][scene];
}

NSString *SceneKey(GestureScene scene) {
    return @[@"default", @"text", @"window", @"finder"][scene];
}

NSDictionary *LoadScenes(NSUserDefaults *defaults) {
    return [defaults dictionaryForKey:@"sceneBindings"] ?: @{@"default": LoadBindings(defaults)};
}

NSDictionary<NSString *, NSString *> *LoadApplicationScenes(NSUserDefaults *defaults) {
    return [defaults dictionaryForKey:@"applicationScenes"] ?: @{};
}

NSString *ApplicationSceneKey(NSString *bundleID) {
    return [@"app:" stringByAppendingString:bundleID];
}

NSString *WheelSceneKey(NSString *scene, BOOL alternate) {
    return alternate ? [@"option:" stringByAppendingString:scene] : scene;
}

NSDictionary *BindingsForScene(NSDictionary *scenes, NSString *scene, BOOL alternate) {
    NSString *defaults = WheelSceneKey(SceneKey(SceneDefault), alternate);
    NSString *current = WheelSceneKey(scene, alternate);
    NSMutableDictionary *bindings = [scenes[defaults] mutableCopy] ?: [NSMutableDictionary dictionary];
    if (![current isEqualToString:defaults]) [bindings addEntriesFromDictionary:scenes[current] ?: @{}];
    return bindings;
}

void PopulateScenePicker(NSPopUpButton *picker, NSDictionary<NSString *, NSString *> *applications) {
    NSString *selected = picker.selectedItem.representedObject;
    [picker removeAllItems];
    for (GestureScene scene = SceneDefault; scene <= SceneFinder; ++scene) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:SceneName(scene) action:nil keyEquivalent:@""];
        item.representedObject = SceneKey(scene);
        [picker.menu addItem:item];
    }
    if (applications.count) [picker.menu addItem:NSMenuItem.separatorItem];
    NSArray *sorted = [applications.allKeys sortedArrayUsingComparator:^NSComparisonResult(NSString *first, NSString *second) {
        NSComparisonResult order = [applications[first] localizedStandardCompare:applications[second]];
        return order == NSOrderedSame ? [first compare:second] : order;
    }];
    for (NSString *identifier in sorted) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:applications[identifier] action:nil keyEquivalent:@""];
        item.toolTip = identifier;
        item.representedObject = ApplicationSceneKey(identifier);
        [picker.menu addItem:item];
    }
    NSInteger index = [picker indexOfItemWithRepresentedObject:selected ?: SceneKey(SceneDefault)];
    [picker selectItemAtIndex:index < 0 ? 0 : index];
}

static id valueOf(AXUIElementRef element, CFStringRef attribute) {
    CFTypeRef result = NULL;
    if (!element || AXUIElementCopyAttributeValue(element, attribute, &result) != kAXErrorSuccess) return nil;
    return CFBridgingRelease(result);
}

static NSString *selectedText(pid_t pid, BOOL readRange) {
    AXUIElementRef app = AXUIElementCreateApplication(pid);
    AXUIElementSetMessagingTimeout(app, 0.12);
    id focused = valueOf(app, kAXFocusedUIElementAttribute);
    CFRelease(app);
    if (!focused || CFGetTypeID((__bridge CFTypeRef)focused) != AXUIElementGetTypeID()) return nil;
    AXUIElementRef element = (__bridge AXUIElementRef)focused;
    id text = valueOf(element, kAXSelectedTextAttribute);
    if ([text isKindOfClass:NSString.class] && [text length]) return text;
    if (!readRange) return nil;
    id range = valueOf(element, kAXSelectedTextRangeAttribute);
    CFRange selection;
    if (!range || CFGetTypeID((__bridge CFTypeRef)range) != AXValueGetTypeID() ||
        !AXValueGetValue((__bridge AXValueRef)range, kAXValueCFRangeType, &selection) || selection.length <= 0)
        return nil;
    CFTypeRef result = NULL;
    if (AXUIElementCopyParameterizedAttributeValue(element, kAXStringForRangeParameterizedAttribute,
        (__bridge CFTypeRef)range, &result) != kAXErrorSuccess) return nil;
    text = CFBridgingRelease(result);
    return [text isKindOfClass:NSString.class] ? text : nil;
}

@implementation GestureContext {
    NSString *_selectedText;
}

+ (instancetype)captureText:(BOOL)checkText rememberSelection:(BOOL)rememberSelection {
    GestureContext *context = [self new];
    NSRunningApplication *app = NSWorkspace.sharedWorkspace.frontmostApplication;
    context.pid = app.processIdentifier;
    context.applicationID = app.bundleIdentifier;
    if ([app.bundleIdentifier isEqualToString:@"com.apple.finder"]) {
        context.scene = SceneFinder;
        return context;
    }
    if (!app || app.processIdentifier == NSProcessInfo.processInfo.processIdentifier) return context;

    context.scene = SceneWindow;
    if ((checkText || rememberSelection) && AXIsProcessTrusted()) {
        NSString *selection = selectedText(context.pid, rememberSelection);
        if (checkText && selection.length) context.scene = SceneText;
        if (rememberSelection && selection.length) context->_selectedText = [selection copy];
    }
    return context;
}

- (NSString *)selectedTextForTranslation {
    if (!self.pid || self.pid != NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier ||
        !AXIsProcessTrusted()) return nil;
    return _selectedText ?: selectedText(self.pid, YES);
}

- (void)captureFinderSelection {
    if (self.scene != SceneFinder) return;
    NSDictionary *error;
    NSAppleScript *script = [[NSAppleScript alloc] initWithSource:
        @"tell application id \"com.apple.finder\"\n"
        @"set chosenPaths to {}\n"
        @"repeat with chosenItem in (get selection)\n"
        @"try\nset end of chosenPaths to POSIX path of (chosenItem as alias)\nend try\n"
        @"end repeat\nreturn chosenPaths\nend tell"];
    NSAppleEventDescriptor *result = [script executeAndReturnError:&error];
    if (!result) {
        self.selectionError = [error[@"NSAppleScriptErrorNumber"] integerValue] == -1743
            ? L(@"Allow MagicTouch to control Finder under Privacy & Security → Automation")
            : (error[@"NSAppleScriptErrorMessage"] ?: L(@"Could not read the Finder selection"));
        return;
    }
    NSMutableArray *urls = [NSMutableArray array];
    for (NSInteger i = 1; i <= result.numberOfItems; i++) {
        NSString *path = [result descriptorAtIndex:i].stringValue;
        if (path.isAbsolutePath) [urls addObject:[NSURL fileURLWithPath:path]];
    }
    self.finderFiles = urls;
    self.selectionError = urls.count ? nil : L(@"Select the files you want to share in Finder");
}

- (NSString *)placeWindow:(WindowPlacement)placement {
    if (!AXIsProcessTrusted()) return L(@"Arranging windows requires Accessibility");
    if (!self.pid) return L(@"There is no foreground app window");
    AXUIElementRef app = AXUIElementCreateApplication(self.pid);
    AXUIElementSetMessagingTimeout(app, 0.12);
    id windowObject = valueOf(app, kAXFocusedWindowAttribute);
    CFRelease(app);
    if (!windowObject) return L(@"The current app has no focused window");
    AXUIElementRef window = (__bridge AXUIElementRef)windowObject;
    id position = valueOf(window, kAXPositionAttribute);
    id size = valueOf(window, kAXSizeAttribute);
    CGPoint origin;
    CGSize currentSize;
    if (!position || !size || !AXValueGetValue((__bridge AXValueRef)position, kAXValueCGPointType, &origin) ||
        !AXValueGetValue((__bridge AXValueRef)size, kAXValueCGSizeType, &currentSize)) return L(@"The app does not expose its window position");
    NSScreen *primary = NSScreen.screens.firstObject;
    if (!primary) return L(@"No display is available");
    CGFloat screenTop = NSMaxY(primary.frame);
    NSRect current = NSMakeRect(origin.x, screenTop - origin.y - currentSize.height, currentSize.width, currentSize.height);
    NSScreen *target = primary;
    CGFloat largest = 0;
    for (NSScreen *screen in NSScreen.screens) {
        NSRect intersection = NSIntersectionRect(current, screen.frame);
        CGFloat area = intersection.size.width * intersection.size.height;
        if (area > largest) { largest = area; target = screen; }
    }
    NSRect visible = target.visibleFrame;
    CGPoint topLeft = CGPointMake(NSMinX(visible), screenTop - NSMaxY(visible));
    if (placement != WindowFill) {
        NSRect left, right;
        NSDivideRect(visible, &left, &right, floor(NSWidth(visible) / 2), NSMinXEdge);
        visible = placement == WindowLeftHalf ? left : right;
    }
    CGPoint newOrigin = CGPointMake(NSMinX(visible), screenTop - NSMaxY(visible));
    CGSize newSize = visible.size;
    AXValueRef move = AXValueCreate(kAXValueCGPointType, &topLeft);
    AXValueRef resize = AXValueCreate(kAXValueCGSizeType, &newSize);
    BOOL allowed = false;
    Boolean positionSettable = false, sizeSettable = false;
    if (move && resize && AXUIElementIsAttributeSettable(window, kAXPositionAttribute, &positionSettable) == kAXErrorSuccess &&
        AXUIElementIsAttributeSettable(window, kAXSizeAttribute, &sizeSettable) == kAXErrorSuccess &&
        positionSettable && sizeSettable) {
        if (AXUIElementSetAttributeValue(window, kAXPositionAttribute, move) == kAXErrorSuccess) {
            // Resize at the usable area's top-left to avoid clamping at the old position.
            allowed = AXUIElementSetAttributeValue(window, kAXSizeAttribute, resize) == kAXErrorSuccess;
            if (allowed && placement == WindowRightHalf) {
                AXValueRef right = AXValueCreate(kAXValueCGPointType, &newOrigin);
                allowed = right && AXUIElementSetAttributeValue(window, kAXPositionAttribute, right) == kAXErrorSuccess;
                if (right) CFRelease(right);
            }
            if (allowed && placement != WindowFill) {
                id placedSize = valueOf(window, kAXSizeAttribute);
                id placedPosition = valueOf(window, kAXPositionAttribute);
                CGSize actualSize;
                CGPoint actualOrigin;
                allowed = placedSize && placedPosition &&
                    AXValueGetValue((__bridge AXValueRef)placedSize, kAXValueCGSizeType, &actualSize) &&
                    AXValueGetValue((__bridge AXValueRef)placedPosition, kAXValueCGPointType, &actualOrigin) &&
                    fabs(actualOrigin.x - newOrigin.x) <= 2 && fabs(actualOrigin.y - newOrigin.y) <= 2 &&
                    fabs(actualSize.width - newSize.width) <= 2 && fabs(actualSize.height - newSize.height) <= 2;
            }
            if (!allowed) {
                if (placement != WindowFill) AXUIElementSetAttributeValue(window, kAXSizeAttribute, (__bridge CFTypeRef)size);
                AXUIElementSetAttributeValue(window, kAXPositionAttribute, (__bridge CFTypeRef)position);
            }
        }
    }
    if (move) CFRelease(move);
    if (resize) CFRelease(resize);
    return allowed ? nil : L(@"This window refused to move or resize");
}
@end
