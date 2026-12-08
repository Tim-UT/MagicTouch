#import "Localization.h"
#import "MenuActions.h"
#import "Actions.h"
#import <Carbon/Carbon.h>

static NSString *const FinderIdentifier = @"com.apple.finder";

static id AXGet(id element, NSString *attribute) {
    CFTypeRef value = NULL;
    if (!element || AXUIElementCopyAttributeValue((__bridge AXUIElementRef)element,
        (__bridge CFStringRef)attribute, &value) != kAXErrorSuccess) return nil;
    return CFBridgingRelease(value);
}

static AXError AXPerform(id element, CFStringRef action) {
    return AXUIElementPerformAction((__bridge AXUIElementRef)element, action);
}

static BOOL AXCanPerform(id element, NSString *action) {
    CFArrayRef names = NULL;
    AXUIElementCopyActionNames((__bridge AXUIElementRef)element, &names);
    return [CFBridgingRelease(names) containsObject:action];
}

static id AXApp(pid_t pid) {
    AXUIElementRef app = AXUIElementCreateApplication(pid);
    AXUIElementSetMessagingTimeout(app, 0.20);
    return CFBridgingRelease(app);
}

static id ChildWithRole(id element, NSString *role) {
    for (id child in AXGet(element, @"AXChildren"))
        if ([AXGet(child, @"AXRole") isEqualToString:role]) return child;
    return nil;
}

static id FindContextMenu(id element, NSUInteger depth) {
    if (!element) return nil;
    id menu = ChildWithRole(element, @"AXMenu");
    if (menu || !depth) return menu;
    for (id child in AXGet(element, @"AXChildren")) {
        NSString *role = AXGet(child, @"AXRole");
        if (![@[@"AXSplitGroup", @"AXScrollArea", @"AXGroup", @"AXList", @"AXOutline",
                @"AXTable", @"AXBrowser", @"AXColumn", @"AXLayoutArea"] containsObject:role]) continue;
        menu = FindContextMenu(child, depth - 1);
        if (menu) return menu;
    }
    return nil;
}

static id FindSelection(id element, NSUInteger depth) {
    if (!element || !depth) return nil;
    NSString *role = AXGet(element, @"AXRole");
    if ([role isEqualToString:@"AXOutline"] || [role isEqualToString:@"AXTable"] ||
        [role isEqualToString:@"AXList"] || [role isEqualToString:@"AXBrowser"]) {
        // The sidebar also has a selection. The window's content views have their own identifiers.
        if (![[AXGet(element, @"AXDescription") lowercaseString] containsString:@"sidebar"]) {
            id selected = [AXGet(element, @"AXSelectedChildren") firstObject] ?:
                [AXGet(element, @"AXSelectedRows") firstObject];
            if (selected) return selected;
        }
    }
    for (id child in AXGet(element, @"AXChildren")) {
        NSString *childRole = AXGet(child, @"AXRole");
        if (![@[@"AXSplitGroup", @"AXScrollArea", @"AXGroup", @"AXList", @"AXOutline",
                @"AXTable", @"AXBrowser", @"AXColumn", @"AXLayoutArea"] containsObject:childRole]) continue;
        id result = FindSelection(child, depth - 1);
        if (result) return result;
    }
    return nil;
}

static id ContextTarget(id selection) {
    if (AXCanPerform(selection, @"AXShowMenu")) return selection;
    for (id child in AXGet(selection, @"AXChildren")) {
        if (AXCanPerform(child, @"AXShowMenu")) return child;
    }
    return nil;
}

static BOOL RightClickSelection(id selection, pid_t pid) {
    id position = AXGet(selection, @"AXPosition");
    id size = AXGet(selection, @"AXSize");
    CGPoint point;
    CGSize dimensions;
    if (!position || !size || !AXValueGetValue((__bridge AXValueRef)position, kAXValueCGPointType, &point) ||
        !AXValueGetValue((__bridge AXValueRef)size, kAXValueCGSizeType, &dimensions) ||
        dimensions.width <= 0 || dimensions.height <= 0) return NO;
    // A Finder list row may fill the window. Click near its name column.
    point.x += MIN(dimensions.width / 2, 40);
    point.y += dimensions.height / 2;
    AXUIElementRef system = AXUIElementCreateSystemWide();
    AXUIElementRef hit = NULL;
    AXUIElementSetMessagingTimeout(system, 0.20);
    AXUIElementCopyElementAtPosition(system, point.x, point.y, &hit);
    CFRelease(system);
    pid_t hitPID = 0;
    BOOL valid = hit && AXUIElementGetPid(hit, &hitPID) == kAXErrorSuccess && hitPID == pid;
    if (hit) CFRelease(hit);
    if (!valid) return NO;
    CGEventRef down = CGEventCreateMouseEvent(NULL, kCGEventRightMouseDown, point, kCGMouseButtonRight);
    CGEventRef up = CGEventCreateMouseEvent(NULL, kCGEventRightMouseUp, point, kCGMouseButtonRight);
    if (down && up) {
        CGEventSetFlags(down, 0);
        CGEventSetFlags(up, 0);
        CGEventPostToPid(pid, down);
        CGEventPostToPid(pid, up);
    }
    BOOL posted = down && up;
    if (down) CFRelease(down);
    if (up) CFRelease(up);
    return posted;
}

static id WaitForMenu(id focused, id window) {
    for (NSUInteger attempt = 0; attempt < 6; ++attempt) {
        id menu = ChildWithRole(focused, @"AXMenu") ?: FindContextMenu(window, 6);
        if (menu) return menu;
        [NSThread sleepForTimeInterval:0.025];
    }
    return nil;
}

static id OpenFinderContextMenu(pid_t pid, NSString **error) {
    if (!AXIsProcessTrusted()) {
        *error = L(@"Reading Finder menus requires Accessibility");
        return nil;
    }
    NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
    if (front.processIdentifier != pid || ![front.bundleIdentifier isEqualToString:FinderIdentifier]) {
        *error = L(@"Select a file or folder in the frontmost Finder window");
        return nil;
    }
    id app = AXApp(pid);
    id focused = AXGet(app, @"AXFocusedUIElement");
    id window = AXGet(app, @"AXFocusedWindow") ?: AXGet(app, @"AXMainWindow");
    if (!window) {
        for (id candidate in AXGet(app, @"AXWindows")) {
            if ([AXGet(candidate, @"AXSubrole") isEqualToString:@"AXStandardWindow"]) {
                window = candidate;
                break;
            }
        }
    }
    id menu = ChildWithRole(focused, @"AXMenu") ?: FindContextMenu(window, 5);
    if (menu) return menu;
    id selection = FindSelection(focused, 2) ?: FindSelection(window, 7);
    if (!selection) {
        *error = L(@"Select a file or folder in Finder");
        return nil;
    }
    id target = ContextTarget(selection);
    if (target) {
        AXPerform(target, kAXShowMenuAction);
        menu = WaitForMenu(focused, window);
    }
    if (!menu && RightClickSelection(selection, pid)) menu = WaitForMenu(focused, window);
    if (!menu) *error = L(@"Finder did not open a context menu for the selection");
    return menu;
}

static NSString *MenuItemTitle(id item) {
    NSString *title = AXGet(item, @"AXTitle");
    if (title.length) return title;
    return AXGet(item, @"AXDescription");
}

static NSString *TagName(id item) {
    NSString *description = AXGet(item, @"AXDescription");
    NSRange start = [description rangeOfString:@"“"];
    NSRange end = [description rangeOfString:@"”" options:NSBackwardsSearch];
    if (description && start.location != NSNotFound && end.location != NSNotFound && end.location > start.location)
        return [description substringWithRange:NSMakeRange(NSMaxRange(start), end.location - NSMaxRange(start))];
    return nil;
}

static NSDictionary *MenuStep(id item) {
    NSString *identifier = AXGet(item, @"AXIdentifier") ?: @"";
    if ([identifier hasPrefix:@"_NS:"]) identifier = @"";
    NSString *role = AXGet(item, @"AXRole") ?: @"";
    if ([role isEqualToString:@"AXRadioButton"]) {
        NSString *tag = TagName(item);
        if (tag) return @{@"role": role, @"tags": @[tag]};
    }
    return @{@"role": role, @"id": identifier, @"name": MenuItemTitle(item) ?: @""};
}

static NSDictionary *FinderAction(NSString *title, NSArray *path) {
    return @{@"type": @"finderMenu", @"title": title, @"menuPath": path};
}

NSArray<NSDictionary *> *FinderMenuPresets(void) {
    NSArray<NSArray *> *items = @[
        @[L(@"Open"), @"cmdOpen:", @"Open"], @[L(@"Open With"), @"cmdOpenWith:", @"Open With"],
        @[L(@"Move to Trash"), @"cmdMoveToTrash:", @"Move to Trash"], @[L(@"Get Info"), @"cmdShowStaticInfo:", @"Get Info"],
        @[L(@"Rename"), @"cmdRename:", @"Rename"], @[L(@"Compress"), @"cmdArchive:", @"Compress"],
        @[L(@"Duplicate"), @"cmdDuplicate:", @"Duplicate"], @[L(@"Make Alias"), @"cmdMakeAlias:", @"Make Alias"],
        @[L(@"Quick Look"), @"cmdQuickLook:", @"Quick Look"], @[L(@"Copy Item"), @"copy:", @"Copy"],
        @[L(@"Share…"), @"cmdShare:", @"Share…"], @[L(@"Quick Actions"), @"", @"Quick Actions"],
        @[L(@"Move to Sync Space"), @"executePlugInCommand:", @"移动至同步空间"],
        @[L(@"Services"), @"", @"Services"]
    ];
    NSMutableArray *actions = [NSMutableArray array];
    for (NSArray *item in items) {
        [actions addObject:FinderAction(item[0], @[@{@"role": @"AXMenuItem", @"id": item[1],
            @"name": item[2]}])];
    }
    NSArray *tagsRow = @[@{@"role": @"AXMenuItem", @"id": @"cmdSetLabel:", @"name": @"label"}];
    [actions addObject:FinderAction(L(@"Tags…"), [tagsRow arrayByAddingObject:@{@"role": @"AXButton",
        @"name": @"Tags…"}])];
    NSArray *colors = @[@[@"红色", @"紅色", @"Red"], @[@"橙色", @"Orange"], @[@"黄色", @"黃色", @"Yellow"],
        @[@"绿色", @"綠色", @"Green"], @[@"蓝色", @"藍色", @"Blue"], @[@"紫色", @"Purple"], @[@"灰色", @"Gray", @"Grey"]];
    for (NSArray *color in colors) {
        NSArray *path = [tagsRow arrayByAddingObjectsFromArray:@[@{@"role": @"AXRadioGroup", @"id": @"Tags View"},
            @{@"role": @"AXRadioButton", @"tags": color}]];
        [actions addObject:FinderAction([NSString stringWithFormat:L(@"Tag · %@"), LocalizedStoredTitle(color.firstObject)], path)];
    }
    [actions addObject:@{@"type": @"airdrop"}];
    [actions addObject:@{@"type": @"finderMenu", @"title": L(@"Show Finder Context Menu"), @"menuPath": @[]}];
    return actions;
}

static void CollectFinderActions(id menu, NSArray *path, NSArray *titles, NSMutableArray *out, NSUInteger depth) {
    if (!depth || out.count >= 350) return;
    for (id item in AXGet(menu, @"AXChildren")) {
        if ([AXGet(item, @"AXHidden") boolValue]) continue;
        NSString *role = AXGet(item, @"AXRole");
        if ([role isEqualToString:@"AXMenu"] || [role isEqualToString:@"AXRadioGroup"]) {
            NSArray *containerPath = [role isEqualToString:@"AXMenu"] ? path : [path arrayByAddingObject:MenuStep(item)];
            CollectFinderActions(item, containerPath, titles, out, depth - 1);
            continue;
        }
        NSString *title = MenuItemTitle(item);
        if (!title.length || ![AXGet(item, @"AXEnabled") boolValue]) continue;
        NSArray *nextPath = [path arrayByAddingObject:MenuStep(item)];
        NSArray *nextTitles = [titles arrayByAddingObject:title];
        id submenu = ChildWithRole(item, @"AXMenu");
        [out addObject:FinderAction([nextTitles componentsJoinedByString:@" › "], nextPath)];
        if (submenu) CollectFinderActions(submenu, nextPath, nextTitles, out, depth - 1);
        else if ([AXGet(item, @"AXIdentifier") isEqualToString:@"cmdSetLabel:"])
            CollectFinderActions(item, nextPath, @[L(@"Tags")], out, depth - 1);
    }
}

static BOOL MenuMatches(id item, NSDictionary *step) {
    if (![AXGet(item, @"AXRole") isEqualToString:step[@"role"]]) return NO;
    if (step[@"tags"]) return [step[@"tags"] containsObject:TagName(item) ?: NSNull.null];
    NSString *identifier = step[@"id"];
    NSString *name = step[@"name"];
    NSString *itemTitle = MenuItemTitle(item);
    if ([identifier isEqualToString:@"executePlugInCommand:"] || [identifier isEqualToString:@"invoke"] ||
        [identifier isEqualToString:@"_processRequest:"] || [identifier isEqualToString:@"action:"])
        return [itemTitle isEqualToString:name] && [AXGet(item, @"AXIdentifier") isEqualToString:identifier];
    if (identifier.length) return [AXGet(item, @"AXIdentifier") isEqualToString:identifier];
    if ([itemTitle isEqualToString:name]) return YES;
    NSDictionary *translations = @{@"Quick Actions": @[@"快速操作"], @"Services": @[@"服务", @"服務"],
        @"Tags…": @[@"标签…", @"标记…", @"標籤⋯", @"標籤…"]};
    return name && [translations[name] containsObject:itemTitle ?: @""];
}

static id FindMenuPath(id container, NSArray *path) {
    for (NSUInteger depth = 0; depth < path.count; ++depth) {
        NSDictionary *step = path[depth];
        id match = nil;
        for (id item in AXGet(container, @"AXChildren")) {
            if (MenuMatches(item, step)) {
                match = item;
                break;
            }
        }
        if (!match) return nil;
        if (depth + 1 == path.count) return match;
        container = ChildWithRole(match, @"AXMenu") ?: match;
    }
    return nil;
}

static dispatch_queue_t MenuWork(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("local.trackpad.menuActions", DISPATCH_QUEUE_SERIAL); });
    return queue;
}

void ReadFinderMenu(void (^completion)(NSArray<NSDictionary *> *, NSString *)) {
    NSRunningApplication *finder = [NSRunningApplication runningApplicationsWithBundleIdentifier:FinderIdentifier].firstObject;
    pid_t pid = finder.processIdentifier;
    dispatch_async(MenuWork(), ^{
        NSString *error = nil;
        id menu = OpenFinderContextMenu(pid, &error);
        NSMutableArray *actions = [NSMutableArray array];
        if (menu) {
            CollectFinderActions(menu, @[], @[], actions, 6);
            AXPerform(menu, kAXCancelAction);
        }
        dispatch_async(dispatch_get_main_queue(), ^{ completion(actions, error); });
    });
}

void RunFinderMenu(NSDictionary *action, pid_t pid, void (^completion)(NSString *)) {
    dispatch_async(MenuWork(), ^{
        NSString *error = nil;
        id menu = OpenFinderContextMenu(pid, &error);
        NSArray *path = action[@"menuPath"];
        if (menu && path.count) {
            id item = FindMenuPath(menu, path);
            if (!item || ![AXGet(item, @"AXEnabled") boolValue]) {
                error = L(@"This Finder menu action is unavailable for the selection");
            } else {
                AXError result = AXPerform(item, kAXPressAction);
                if (result != kAXErrorSuccess && result != kAXErrorCannotComplete)
                    error = L(@"Finder did not perform the menu action");
            }
            if (error) AXPerform(menu, kAXCancelAction);
        }
        dispatch_async(dispatch_get_main_queue(), ^{ completion(error); });
    });
}

static void CollectAppShortcuts(id container, NSArray *titles, NSString *bundleID, NSMutableArray *out, NSUInteger depth) {
    if (!depth || out.count >= 650) return;
    for (id item in AXGet(container, @"AXChildren")) {
        NSString *role = AXGet(item, @"AXRole");
        if ([role isEqualToString:@"AXMenu"]) {
            CollectAppShortcuts(item, titles, bundleID, out, depth - 1);
            continue;
        }
        if (![@[@"AXMenuItem", @"AXMenuBarItem"] containsObject:role]) continue;
        NSString *title = MenuItemTitle(item);
        if (!title.length) continue;
        NSArray *nextTitles = [titles arrayByAddingObject:title];
        NSNumber *code = AXGet(item, @"AXMenuItemCmdVirtualKey");
        NSString *characters = AXGet(item, @"AXMenuItemCmdChar");
        NSString *character = characters.length ? characters : @"";
        NSNumber *menuFlags = AXGet(item, @"AXMenuItemCmdModifiers");
        if (!code) {
            NSDictionary *glyphCodes = @{@(kMenuEscapeGlyph): @(kVK_Escape), @(kMenuLeftArrowGlyph): @(kVK_LeftArrow),
                @(kMenuRightArrowGlyph): @(kVK_RightArrow), @(kMenuUpArrowGlyph): @(kVK_UpArrow),
                @(kMenuDownArrowGlyph): @(kVK_DownArrow), @(kMenuDeleteLeftGlyph): @(kVK_Delete),
                @(kMenuTabRightGlyph): @(kVK_Tab), @(kMenuTabLeftGlyph): @(kVK_Tab),
                @(kMenuReturnGlyph): @(kVK_Return), @(kMenuSpaceGlyph): @(kVK_Space),
                @(kMenuPageUpGlyph): @(kVK_PageUp), @(kMenuPageDownGlyph): @(kVK_PageDown),
                @(kMenuNorthwestArrowGlyph): @(kVK_Home), @(kMenuSoutheastArrowGlyph): @(kVK_End)};
            NSNumber *glyph = AXGet(item, @"AXMenuItemCmdGlyph");
            code = glyphCodes[glyph ?: @0];
            if (!code && glyph.integerValue >= kMenuF1Glyph && glyph.integerValue <= kMenuF12Glyph) {
                character = [NSString stringWithFormat:@"F%ld", glyph.integerValue - kMenuF1Glyph + 1];
                code = ShortcutKeyCode(character);
            }
            if (!code && character.length) code = ShortcutKeyCode(character);
        }
        if (code && menuFlags && code.unsignedIntegerValue < 128) {
            NSUInteger modifiers = menuFlags.unsignedIntegerValue;
            NSEventModifierFlags flags = (modifiers & kAXMenuItemModifierNoCommand ? 0 : NSEventModifierFlagCommand) |
                (modifiers & kAXMenuItemModifierShift ? NSEventModifierFlagShift : 0) |
                (modifiers & kAXMenuItemModifierOption ? NSEventModifierFlagOption : 0) |
                (modifiers & kAXMenuItemModifierControl ? NSEventModifierFlagControl : 0);
            NSDictionary *chord = ShortcutChord(code.unsignedShortValue, flags, character);
            [out addObject:@{@"type": @"keys", @"title": [nextTitles componentsJoinedByString:@" › "],
                @"chords": @[chord], @"targetBundle": bundleID}];
        }
        if ([role isEqualToString:@"AXMenuBarItem"] || ChildWithRole(item, @"AXMenu"))
            CollectAppShortcuts(item, nextTitles, bundleID, out, depth - 1);
    }
}

void ReadApplicationShortcuts(pid_t pid, void (^completion)(NSArray<NSDictionary *> *, NSString *)) {
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    NSString *bundleID = app.bundleIdentifier;
    dispatch_async(MenuWork(), ^{
        NSMutableArray *actions = [NSMutableArray array];
        NSString *error = nil;
        if (!AXIsProcessTrusted()) error = L(@"Reading app menus requires Accessibility");
        else if (!bundleID) error = L(@"The app has quit");
        else {
            id menuBar = AXGet(AXApp(pid), @"AXMenuBar");
            if (menuBar) CollectAppShortcuts(menuBar, @[], bundleID, actions, 8);
            if (!actions.count) error = L(@"The app did not report any menu shortcuts");
        }
        dispatch_async(dispatch_get_main_queue(), ^{ completion(actions, error); });
    });
}

void RunDictation(pid_t pid, void (^completion)(NSString *)) {
    dispatch_async(MenuWork(), ^{
        NSString *error = L(@"Start Dictation is unavailable. Enable Dictation and focus a text field.");
        if (pid > 0) {
            id menuBar = AXGet(AXApp(pid), @"AXMenuBar");
            for (id top in AXGet(menuBar, @"AXChildren")) {
                if (![@[@"Edit", @"编辑", @"編輯"] containsObject:AXGet(top, @"AXTitle") ?: @""]) continue;
                for (id item in AXGet(ChildWithRole(top, @"AXMenu"), @"AXChildren")) {
                    NSString *name = [AXGet(item, @"AXTitle")
                        stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@".…"]];
                    if (![@[@"Start Dictation", @"开始听写", @"開始聽寫"] containsObject:name ?: @""]) continue;
                    if ([AXGet(item, @"AXEnabled") boolValue] && AXPerform(item, kAXPressAction) == kAXErrorSuccess)
                        error = nil;
                    break;
                }
                break;
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{ completion(error); });
    });
}
